import AVFoundation
import CoreVideo
import Foundation
import ImageIO
import IOSurface
import Metal
import MetalKit
import QuartzCore
import ScreenCaptureKit
import UniformTypeIdentifiers

final class SceneRenderEngine {
    private struct Parameters {
        var scene: SceneConfiguration
        var systemReduceMotionEnabled: Bool
        var blurMasks: [SIMD4<Float>]
        var alwaysBlurMasks: [SIMD4<Float>]
        var privacyMasks: [SIMD4<Float>]
        var shaderBackground: SIMD4<Float>
        var shaderBackgroundSecondary: SIMD4<Float>
        var shaderGradient: SIMD4<Float>
        var shaderBorderColor: SIMD4<Float>
        var shaderCursorColor: SIMD4<Float>
        var shaderClickColor: SIMD4<Float>
        var foregroundWindowRect: NormalizedBlurMask?
        var activeWindowRect: NormalizedBlurMask?
        var privacyProtectionAvailable: Bool
        var emergencyPrivacyShieldActive: Bool
        var privacyCovers: Set<PrivacyCoverTarget> = []
        var outputStopped = false
        var cursorState: CursorRenderState
        var backgroundTexture: MTLTexture?
        var cursorImageTexture: MTLTexture?
        var revision: UInt64
    }

    private let sourceFrames: CapturedFrameBuffer
    private let outputFrames: CapturedFrameBuffer
    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let textureCache: CVMetalTextureCache?
    private let sdrPipeline: MTLRenderPipelineState?
    private let hdrPipeline: MTLRenderPipelineState?
    private let blurDownsamplePipeline: MTLRenderPipelineState?
    private let blurHorizontalPipeline: MTLRenderPipelineState?
    private let blurVerticalPipeline: MTLRenderPipelineState?
    private let syphonToneMapPipeline: MTLRenderPipelineState?
    private let syphonP3ConversionPipeline: MTLRenderPipelineState?
    private let liveOverlaySDRPipeline: MTLRenderPipelineState?
    private let liveOverlayHDRPipeline: MTLRenderPipelineState?
    private let liveOverlayTextureLoader: MTKTextureLoader?
    private var liveOverlaySources: LiveOverlaySources?
    private var cachedWebTextures: [UUID: (image: CGImage, texture: MTLTexture)] = [:]
    // Updated only on renderQueue, alongside the other live overlay state.
    private var smoothedWebcamRect: CGRect?
    private var lastWebcamLayoutTime: CFTimeInterval = 0
    private var cameraLayerAspects: [UUID: CGFloat] = [:]
    private var primaryCameraAspect: CGFloat?
    private struct SourceGeometry {
        let mode: SceneMode
        let selectedWindowID: UInt32?
        let webcamOnly: Bool
        let aspect: CGFloat
        let pose: CameraPose
        let foreground: NormalizedBlurMask?
    }
    private var lastSourceGeometry: SourceGeometry?
    private var cameraLayerPositions: [UUID: (rect: CGRect, time: CFTimeInterval)] = [:]
    private let syphonOutput: SyphonOutput?
    private let fallbackBackgroundTexture: MTLTexture?
    private let fallbackCursorTexture: MTLTexture?
    private let cameraDirector = CameraDirector()
    private let renderQueue = DispatchQueue(label: "com.screenmotionlab.render", qos: .userInteractive)
    private let backgroundLoadQueue = DispatchQueue(label: "com.screenmotionlab.background-image", qos: .userInitiated)
    private let inFlightFrames = DispatchSemaphore(value: 1)
    private let lock = NSLock()
    private var parameters: Parameters
    private var backgroundLoadGeneration: UInt64 = 0
    private var backgroundMedia: BackgroundMedia?
    private var sourceFallbackMedia: BackgroundMedia?
    private var sourceFallbackGeneration: UInt64 = 0
    private var privacyCoverMedia: [PrivacyCoverTarget: BackgroundMedia] = [:]
    private var cursorImageLoadGeneration: UInt64 = 0
    private var frozenSource: CVPixelBuffer?
    private var frozenMetadata: CapturedFrameMetadata?
    private var frozenCameraPose: CameraPose?
    private var frozenCursorState: CursorRenderState?
    private var sourceObserverID: UUID?
    private var renderScheduled = false
    private var overlayRevision: UInt64 = 0
    private var animationTickScheduled = false
    private var lastRenderedSourceGeneration: UInt64?
    private var lastRenderedSourceEpoch: UInt64?
    private var droppedFrameAccountingBaseline: UInt64?
    private var droppedSourceFrameCount: UInt64 = 0
    private var pool: CVPixelBufferPool?
    // Accessed only on renderQueue; inFlightFrames serializes GPU use of this intermediate texture.
    private var syphonConvertedTexture: MTLTexture?
    // Blur targets are half-resolution or smaller and are reused on the render queue.
    private var sourceBlurTargets: BlurTextureSet?
    private var cameraBlurTargets: [UUID?: BlurTextureSet] = [:]
    private var outputPoolFreeBufferObserver: NSObjectProtocol?
    private var poolSize = CGSize.zero
    private var captureIsActive = false
    var onOutputRenderFailure: ((String) -> Void)?
    private var poolPixelFormat: OSType = 0
    private var outputBufferAllocationAttributes: CFDictionary = [
        kCVPixelBufferPoolAllocationThresholdKey as String: 6
    ] as CFDictionary

    var initializationError: String? {
        guard device != nil else { return "Metal is unavailable on this Mac." }
        guard commandQueue != nil else { return "Metal could not create a GPU command queue." }
        guard textureCache != nil else { return "Metal could not create a Core Video texture cache." }
        guard sdrPipeline != nil else { return "Metal could not create the SDR rendering pipeline." }
        return nil
    }

    func renderingError(for scene: SceneConfiguration) -> String? {
        if let initializationError { return initializationError }
        if scene.activeOutputColorSpace.isHDR, hdrPipeline == nil {
            return "Metal could not create the HDR rendering pipeline. Select an SDR output color space or update macOS and restart Screen Motion Lab."
        }
        let needsSourceBlur = scene.blurRadius > 0 && (
            scene.blurMode == .entireFrame
                || scene.blurMode == .selectedWindows
                || (scene.sceneMode == .screen && scene.blurMode == .background)
        )
        if needsSourceBlur,
           (blurDownsamplePipeline == nil || blurHorizontalPipeline == nil || blurVerticalPipeline == nil) {
            return "Metal could not create the reduced-resolution blur pipelines. Disable source blur or update macOS and restart Screen Motion Lab."
        }
        return nil
    }

    func syphonRenderingError(for scene: SceneConfiguration) -> String? {
        if let renderingError = renderingError(for: scene) { return renderingError }
        switch scene.activeOutputColorSpace {
        case .sRGB:
            return nil
        case .displayP3 where syphonP3ConversionPipeline == nil:
            return "Metal could not create the Display P3 to sRGB conversion pipeline required by Syphon."
        case .hdrDisplayP3PQ where syphonToneMapPipeline == nil:
            return "Metal could not create the HDR tone mapping pipeline required by Syphon."
        default:
            return nil
        }
    }

    init(sourceFrames: CapturedFrameBuffer, outputFrames: CapturedFrameBuffer) {
        self.sourceFrames = sourceFrames
        self.outputFrames = outputFrames
        let initialScene = SceneConfiguration.standard
        let initialColorSpace = initialScene.activeOutputColorSpace
        parameters = Parameters(
            scene: initialScene,
            systemReduceMotionEnabled: false,
            blurMasks: [],
            alwaysBlurMasks: [],
            privacyMasks: [],
            shaderBackground: Self.shaderColor(initialScene.backgroundColor, colorSpace: initialColorSpace),
            shaderBackgroundSecondary: Self.shaderColor(initialScene.backgroundGradient?.endColor ?? initialScene.backgroundColor, colorSpace: initialColorSpace),
            shaderGradient: Self.gradientParameters(initialScene.backgroundGradient),
            shaderBorderColor: Self.shaderColor(initialScene.windowBorderColor, colorSpace: initialColorSpace),
            shaderCursorColor: Self.shaderColor(initialScene.cursor.color, colorSpace: initialColorSpace),
            shaderClickColor: Self.shaderColor(initialScene.cursor.clickColor, colorSpace: initialColorSpace),
            foregroundWindowRect: nil,
            activeWindowRect: nil,
            privacyProtectionAvailable: true,
            emergencyPrivacyShieldActive: false,
            cursorState: .hidden,
            backgroundTexture: nil,
            cursorImageTexture: nil,
            revision: 0
        )

        device = MTLCreateSystemDefaultDevice()
        commandQueue = device?.makeCommandQueue()
        liveOverlayTextureLoader = device.map { MTKTextureLoader(device: $0) }
        syphonOutput = device.map { SyphonOutput(device: $0) }
        fallbackBackgroundTexture = device.flatMap { Self.makeFallbackBackgroundTexture(device: $0) }
        fallbackCursorTexture = device.flatMap { Self.makeFallbackCursorTexture(device: $0) }

        var cache: CVMetalTextureCache?
        if let device {
            _ = CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        }
        textureCache = cache

        var sdrPipelineState: MTLRenderPipelineState?
        var hdrPipelineState: MTLRenderPipelineState?
        var blurDownsamplePipelineState: MTLRenderPipelineState?
        var blurHorizontalPipelineState: MTLRenderPipelineState?
        var blurVerticalPipelineState: MTLRenderPipelineState?
        var toneMapPipelineState: MTLRenderPipelineState?
        var p3ConversionPipelineState: MTLRenderPipelineState?
        var liveOverlaySDRState: MTLRenderPipelineState?
        var liveOverlayHDRState: MTLRenderPipelineState?
        if let device,
           let library = device.makeDefaultLibrary(),
           let vertex = library.makeFunction(name: "previewVertex"),
           let fragment = library.makeFunction(name: "previewFragment") {
            for pixelFormat in [MTLPixelFormat.bgra8Unorm, .rgba16Float] {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = vertex
                descriptor.fragmentFunction = fragment
                descriptor.colorAttachments[0].pixelFormat = pixelFormat
                if let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) {
                    if pixelFormat == .rgba16Float { hdrPipelineState = pipeline }
                    else { sdrPipelineState = pipeline }
                }
            }
            for (name, destination) in [
                ("blurDownsampleFragment", 0),
                ("blurHorizontalFragment", 1),
                ("blurVerticalFragment", 2)
            ] {
                guard let fragment = library.makeFunction(name: name) else { continue }
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = vertex
                descriptor.fragmentFunction = fragment
                descriptor.colorAttachments[0].pixelFormat = .rgba16Float
                guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { continue }
                switch destination {
                case 0: blurDownsamplePipelineState = pipeline
                case 1: blurHorizontalPipelineState = pipeline
                default: blurVerticalPipelineState = pipeline
                }
            }
            if let toneMapFragment = library.makeFunction(name: "toneMapFragment") {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = vertex
                descriptor.fragmentFunction = toneMapFragment
                descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                toneMapPipelineState = try? device.makeRenderPipelineState(descriptor: descriptor)
            }
            if let p3ConversionFragment = library.makeFunction(name: "p3ToSRGBFragment") {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.vertexFunction = vertex
                descriptor.fragmentFunction = p3ConversionFragment
                descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
                p3ConversionPipelineState = try? device.makeRenderPipelineState(descriptor: descriptor)
            }
            if let overlayFragment = library.makeFunction(name: "liveOverlayFragment") {
                for format in [MTLPixelFormat.bgra8Unorm, .rgba16Float] {
                    let descriptor = MTLRenderPipelineDescriptor()
                    descriptor.vertexFunction = vertex
                    descriptor.fragmentFunction = overlayFragment
                    descriptor.colorAttachments[0].pixelFormat = format
                    descriptor.colorAttachments[0].isBlendingEnabled = true
                    descriptor.colorAttachments[0].rgbBlendOperation = .add
                    descriptor.colorAttachments[0].alphaBlendOperation = .add
                    descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                    descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                    descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
                    descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                    let state = try? device.makeRenderPipelineState(descriptor: descriptor)
                    if format == .rgba16Float { liveOverlayHDRState = state }
                    else { liveOverlaySDRState = state }
                }
            }
        }
        sdrPipeline = sdrPipelineState
        hdrPipeline = hdrPipelineState
        blurDownsamplePipeline = blurDownsamplePipelineState
        blurHorizontalPipeline = blurHorizontalPipelineState
        blurVerticalPipeline = blurVerticalPipelineState
        syphonToneMapPipeline = toneMapPipelineState
        syphonP3ConversionPipeline = p3ConversionPipelineState
        liveOverlaySDRPipeline = liveOverlaySDRState
        liveOverlayHDRPipeline = liveOverlayHDRState

        sourceObserverID = sourceFrames.addFrameObserver { [weak self] snapshot in
            guard let self else { return }
            if snapshot.pixelBuffer == nil {
                self.lock.lock()
                self.frozenSource = nil
                self.frozenMetadata = nil
                self.frozenCameraPose = nil
                self.frozenCursorState = nil
                self.parameters.revision &+= 1
                let outputStopped = self.parameters.outputStopped
                self.lock.unlock()
                if !outputStopped && (!snapshot.sourceUnavailable || !self.outputFrames.latest.isSourcePlaceholder) {
                    self.outputFrames.clear()
                }
                if snapshot.sourceUnavailable || outputStopped {
                    self.scheduleRender()
                } else {
                    self.releaseInactiveResources(afterEpoch: snapshot.epoch)
                }
            } else {
                self.lock.lock()
                let isFrozen = self.frozenSource != nil
                self.lock.unlock()
                if !isFrozen { self.scheduleRender() }
            }
        }
    }

    deinit {
        if let sourceObserverID { sourceFrames.removeFrameObserver(sourceObserverID) }
        if let outputPoolFreeBufferObserver {
            NotificationCenter.default.removeObserver(outputPoolFreeBufferObserver)
        }
    }

    func setLiveOverlaySources(_ sources: LiveOverlaySources) {
        lock.lock()
        liveOverlaySources = sources
        lock.unlock()
    }

    func requestLiveOverlayRender() {
        lock.withLock { overlayRevision &+= 1 }
        scheduleRender(onlyWhileCaptureActive: true)
    }

    func update(
        scene: SceneConfiguration,
        blurMasks: [NormalizedBlurMask],
        alwaysBlurMasks: [NormalizedBlurMask],
        privacyMasks: [NormalizedBlurMask],
        foregroundWindowRect: NormalizedBlurMask?,
        privacyProtectionAvailable: Bool
    ) {
        let nextBlurMasks = blurMasks.prefix(32).map(\.metalValue)
        let nextAlwaysBlurMasks = alwaysBlurMasks.prefix(32).map(\.metalValue)
        let nextPrivacyMasks = privacyMasks.prefix(32).map(\.metalValue)
        lock.lock()
        guard parameters.scene != scene || parameters.blurMasks != nextBlurMasks
                || parameters.alwaysBlurMasks != nextAlwaysBlurMasks || parameters.privacyMasks != nextPrivacyMasks
                || parameters.foregroundWindowRect != foregroundWindowRect
                || parameters.privacyProtectionAvailable != privacyProtectionAvailable else {
            lock.unlock()
            return
        }
        let outputColorSpace = scene.activeOutputColorSpace
        let shaderBackground = Self.shaderColor(scene.backgroundColor, colorSpace: outputColorSpace)
        let shaderBackgroundSecondary = Self.shaderColor(scene.backgroundGradient?.endColor ?? scene.backgroundColor, colorSpace: outputColorSpace)
        let shaderGradient = Self.gradientParameters(scene.backgroundGradient)
        let shaderBorderColor = Self.shaderColor(scene.windowBorderColor, colorSpace: outputColorSpace)
        let shaderCursorColor = Self.shaderColor(scene.cursor.color, colorSpace: outputColorSpace)
        let shaderClickColor = Self.shaderColor(scene.cursor.clickColor, colorSpace: outputColorSpace)
        let privacyMasksChanged = parameters.privacyMasks != nextPrivacyMasks
        let blurActivated = (parameters.scene.blurMode != .entireFrame && scene.blurMode == .entireFrame)
            || (!parameters.scene.webcam.isBlurred && scene.webcam.isBlurred)
        let backgroundImageChanged = parameters.scene.backgroundImageBookmark != scene.backgroundImageBookmark
        let fallbackChanged = parameters.scene.sourceFallbackBookmark != scene.sourceFallbackBookmark
        if fallbackChanged {
            sourceFallbackGeneration &+= 1
            sourceFallbackMedia = nil
        }
        let fallbackGeneration = sourceFallbackGeneration
        let changedCovers = PrivacyCoverTarget.allCases.filter {
            parameters.scene.privacyCoverBookmarks?[$0] != scene.privacyCoverBookmarks?[$0]
        }
        for target in changedCovers { privacyCoverMedia.removeValue(forKey: target) }
        let cursorSettings = scene.cursor
        let cursorImageChanged = parameters.scene.cursor.imageBookmark != cursorSettings.imageBookmark
        if backgroundImageChanged {
            backgroundLoadGeneration &+= 1
            backgroundMedia = nil
        }
        if cursorImageChanged { cursorImageLoadGeneration &+= 1 }
        let backgroundLoadGeneration = self.backgroundLoadGeneration
        let cursorImageLoadGeneration = self.cursorImageLoadGeneration
        parameters = Parameters(
            scene: scene,
            systemReduceMotionEnabled: parameters.systemReduceMotionEnabled,
            blurMasks: nextBlurMasks,
            alwaysBlurMasks: nextAlwaysBlurMasks,
            privacyMasks: nextPrivacyMasks,
            shaderBackground: shaderBackground,
            shaderBackgroundSecondary: shaderBackgroundSecondary,
            shaderGradient: shaderGradient,
            shaderBorderColor: shaderBorderColor,
            shaderCursorColor: shaderCursorColor,
            shaderClickColor: shaderClickColor,
            foregroundWindowRect: foregroundWindowRect,
            activeWindowRect: parameters.activeWindowRect,
            privacyProtectionAvailable: privacyProtectionAvailable,
            emergencyPrivacyShieldActive: parameters.emergencyPrivacyShieldActive,
            privacyCovers: parameters.privacyCovers,
            outputStopped: parameters.outputStopped,
            cursorState: parameters.cursorState,
            backgroundTexture: backgroundImageChanged ? nil : parameters.backgroundTexture,
            cursorImageTexture: cursorImageChanged ? nil : parameters.cursorImageTexture,
            revision: parameters.revision &+ 1
        )
        lock.unlock()
        if backgroundImageChanged, let bookmark = scene.backgroundImageBookmark {
            backgroundLoadQueue.async { [weak self] in
                self?.loadBackgroundTexture(bookmark, generation: backgroundLoadGeneration)
            }
        }
        if fallbackChanged, let bookmark = scene.sourceFallbackBookmark {
            backgroundLoadQueue.async { [weak self] in
                self?.loadSourceFallback(bookmark, generation: fallbackGeneration)
            }
        }
        if cursorImageChanged, let bookmark = cursorSettings.imageBookmark {
            backgroundLoadQueue.async { [weak self] in
                self?.loadCursorImageTexture(bookmark, generation: cursorImageLoadGeneration)
            }
        }
        for target in changedCovers {
            guard let bookmark = scene.privacyCoverBookmarks?[target] else { continue }
            backgroundLoadQueue.async { [weak self] in
                self?.loadPrivacyCover(bookmark, target: target)
            }
        }
        if (privacyMasksChanged || blurActivated || !privacyProtectionAvailable
            || (scene.sceneMode == .selectedWindowOnBackground && foregroundWindowRect == nil))
            && !outputFrames.latest.isSourcePlaceholder {
            outputFrames.clear()
        }
        scheduleRender()
    }

    func updateActiveWindowRect(_ rect: NormalizedBlurMask?) {
        lock.lock()
        guard parameters.activeWindowRect != rect else {
            lock.unlock()
            return
        }
        parameters.activeWindowRect = rect
        parameters.revision &+= 1
        lock.unlock()
        scheduleRender()
    }

    func setEmergencyPrivacyShield(_ active: Bool) {
        lock.lock()
        guard parameters.emergencyPrivacyShieldActive != active else {
            lock.unlock()
            return
        }
        parameters.emergencyPrivacyShieldActive = active
        parameters.revision &+= 1
        lock.unlock()
        if active { outputFrames.clear() }
        scheduleRender()
    }

    func setPrivacyCovers(_ covers: Set<PrivacyCoverTarget>) {
        let changed = lock.withLock {
            guard parameters.privacyCovers != covers else { return false }
            parameters.privacyCovers = covers
            parameters.revision &+= 1
            return true
        }
        if changed {
            outputFrames.clear()
            scheduleRender()
        }
    }

    func setOutputStopped(_ stopped: Bool) {
        let changed = lock.withLock {
            guard parameters.outputStopped != stopped else { return false }
            parameters.outputStopped = stopped
            parameters.revision &+= 1
            return true
        }
        if changed {
            outputFrames.clear()
            scheduleRender()
        }
    }

    func setFrozen(_ frozen: Bool) {
        let sourceSnapshot = frozen ? sourceFrames.latest : nil
        let source = sourceSnapshot?.pixelBuffer
        let cameraPose = frozen ? cameraDirector.currentPose() : nil
        lock.lock()
        frozenSource = source
        frozenMetadata = sourceSnapshot?.metadata
        frozenCameraPose = cameraPose
        frozenCursorState = frozen ? parameters.cursorState : nil
        if !frozen { droppedFrameAccountingBaseline = sourceFrames.latest.generation }
        parameters.revision &+= 1
        lock.unlock()
        scheduleRender()
    }

    func setSyphonEnabled(_ enabled: Bool) throws {
        guard let syphonOutput else { throw SyphonOutputError.serverUnavailable }
        lock.lock()
        defer { lock.unlock() }
        try syphonOutput.setEnabled(enabled)
    }

    func requestRender() {
        scheduleRender()
    }

    func setCaptureActive(_ active: Bool) {
        lock.lock()
        guard captureIsActive != active else {
            lock.unlock()
            return
        }
        captureIsActive = active
        lock.unlock()
        if !active {
            releaseInactiveResources(afterEpoch: sourceFrames.latest.epoch)
        }
    }

    func handleMemoryPressure(isCritical: Bool) {
        renderQueue.async { [weak self] in
            guard let self else { return }
            // Wait until the current command buffer has finished using reusable
            // textures before dropping their last strong references.
            self.inFlightFrames.wait()
            if let textureCache = self.textureCache {
                CVMetalTextureCacheFlush(textureCache, 0)
            }
            if let pool = self.pool {
                CVPixelBufferPoolFlush(pool, .excessBuffers)
            }
            self.syphonConvertedTexture = nil
            self.sourceBlurTargets = nil
            self.cameraBlurTargets.removeAll()
            self.inFlightFrames.signal()
            NSLog(
                "Screen Motion Lab released reusable GPU resources after %@ memory pressure.",
                isCritical ? "critical" : "warning"
            )
            // Recreate any resources required by the current scene on demand.
            self.scheduleRender()
        }
    }

    private func releaseInactiveResources(afterEpoch epoch: UInt64) {
        renderQueue.async { [weak self] in
            guard let self else { return }
            let initialSnapshot = self.sourceFrames.latest
            self.lock.lock()
            let captureIsActive = self.captureIsActive
            self.lock.unlock()
            guard !captureIsActive, !initialSnapshot.sourceUnavailable, initialSnapshot.epoch == epoch else { return }
            self.inFlightFrames.wait()
            let latestSnapshot = self.sourceFrames.latest
            self.lock.lock()
            let captureIsActiveAfterWait = self.captureIsActive
            self.lock.unlock()
            guard !captureIsActiveAfterWait, latestSnapshot.epoch == epoch else {
                self.inFlightFrames.signal()
                return
            }
            if let textureCache = self.textureCache {
                CVMetalTextureCacheFlush(textureCache, 0)
            }
            if let pool = self.pool {
                CVPixelBufferPoolFlush(pool, .excessBuffers)
            }
            if let outputPoolFreeBufferObserver {
                NotificationCenter.default.removeObserver(outputPoolFreeBufferObserver)
                self.outputPoolFreeBufferObserver = nil
            }
            self.pool = nil
            self.poolSize = .zero
            self.poolPixelFormat = 0
            self.syphonConvertedTexture = nil
            self.sourceBlurTargets = nil
            self.cameraBlurTargets.removeAll()
            self.inFlightFrames.signal()
        }
    }

    var syphonHasClients: Bool { syphonOutput?.hasClients ?? false }

    var droppedFrames: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return droppedSourceFrameCount
    }

    func updateCameraTarget(_ pose: CameraPose) {
        lock.lock()
        let cameraConfiguration = Self.effectiveCameraConfiguration(
            parameters.scene.camera,
            systemReduceMotionEnabled: parameters.systemReduceMotionEnabled
        )
        lock.unlock()
        if cameraDirector.setTarget(pose, configuration: cameraConfiguration) {
            scheduleRender()
        }
    }

    func targetCameraPose() -> CameraPose { cameraDirector.targetPose() }

    func setSystemReduceMotionEnabled(_ enabled: Bool) {
        lock.lock()
        guard parameters.systemReduceMotionEnabled != enabled else {
            lock.unlock()
            return
        }
        parameters.systemReduceMotionEnabled = enabled
        parameters.revision &+= 1
        let cameraConfiguration = Self.effectiveCameraConfiguration(
            parameters.scene.camera,
            systemReduceMotionEnabled: enabled
        )
        lock.unlock()
        _ = cameraDirector.setTarget(cameraDirector.targetPose(), configuration: cameraConfiguration)
        scheduleRender()
    }

    func currentCameraPose() -> CameraPose {
        cameraDirector.currentPose()
    }

    func updateCursorState(_ cursorState: CursorRenderState) {
        lock.lock()
        let changed = parameters.cursorState != cursorState
        parameters.cursorState = cursorState
        lock.unlock()
        if changed { scheduleRender() }
    }

    private func scheduleRender(onlyWhileCaptureActive: Bool = false) {
        lock.lock()
        guard !onlyWhileCaptureActive || captureIsActive || sourceFrames.latest.sourceUnavailable else {
            lock.unlock()
            return
        }
        guard !renderScheduled else {
            lock.unlock()
            return
        }
        renderScheduled = true
        lock.unlock()

        renderQueue.async { [weak self] in
            guard let self else { return }
            self.inFlightFrames.wait()
            let snapshot = self.sourceFrames.latest
            self.lock.lock()
            let currentParameters = self.parameters
            let currentOverlayRevision = self.overlayRevision
            let activeCapture = self.captureIsActive
            let frozenSource = self.frozenSource
            let frozenCameraPose = self.frozenCameraPose
            let frozenCursorState = self.frozenCursorState
            if frozenSource == nil, snapshot.pixelBuffer != nil,
               self.lastRenderedSourceEpoch == snapshot.epoch,
               let previousGeneration = self.droppedFrameAccountingBaseline ?? self.lastRenderedSourceGeneration {
                if snapshot.generation > previousGeneration {
                    let sourceFramesSincePreviousRender = snapshot.generation - previousGeneration
                    if sourceFramesSincePreviousRender > 1 {
                        self.droppedSourceFrameCount &+= sourceFramesSincePreviousRender - 1
                    }
                }
            }
            self.droppedFrameAccountingBaseline = nil
            self.lock.unlock()

            let cameraIsAnimating = self.cameraDirector.isAnimating(configuration: Self.effectiveCameraConfiguration(
                currentParameters.scene.camera,
                systemReduceMotionEnabled: currentParameters.systemReduceMotionEnabled
            ))
            let sourceHasAdvanced = self.lastRenderedSourceGeneration != snapshot.generation
            self.lastRenderedSourceGeneration = snapshot.generation
            self.lastRenderedSourceEpoch = snapshot.epoch
            let renderTime = sourceHasAdvanced && !cameraIsAnimating
                ? snapshot.presentationTime
                : CMClockGetTime(CMClockGetHostTimeClock())

            let source = frozenSource ?? snapshot.pixelBuffer
            let covers = currentParameters.privacyCovers
            let mainCover = currentParameters.scene.webcamOnly ? PrivacyCoverTarget.cameras : .screen
            if currentParameters.outputStopped || source != nil || snapshot.sourceUnavailable
                || (activeCapture && (covers.contains(.output) || covers.contains(mainCover))) {
                if !self.render(
                    source: source,
                    metadata: frozenSource == nil ? snapshot.metadata : frozenMetadata,
                    presentationTime: renderTime.isValid ? renderTime : CMClockGetTime(CMClockGetHostTimeClock()),
                    sourceEpoch: snapshot.epoch,
                    sourceGeneration: frozenSource == nil ? snapshot.generation : nil,
                    parameters: currentParameters,
                    cameraPoseOverride: frozenCameraPose,
                    cursorStateOverride: frozenCursorState
                ) {
                    if frozenSource == nil, snapshot.pixelBuffer != nil {
                        self.lock.lock()
                        self.droppedSourceFrameCount &+= 1
                        self.lock.unlock()
                    }
                    // Keep the last valid frame through transient GPU allocation
                    // failures and superseded renders. Explicit source/privacy
                    // transitions clear output elsewhere.
                    self.inFlightFrames.signal()
                }
            } else {
                let (fallback, covers) = self.lock.withLock { (self.sourceFallbackMedia, self.privacyCoverMedia) }
                fallback?.setPlaying(false)
                for media in covers.values { media.setPlaying(false) }
                self.inFlightFrames.signal()
                self.outputFrames.clear()
            }

            self.lock.lock()
            self.renderScheduled = false
            let sourceChanged = self.frozenSource == nil && self.sourceFrames.latest.generation != snapshot.generation
            let overlayChanged = (self.captureIsActive || snapshot.sourceUnavailable) && self.overlayRevision != currentOverlayRevision
            let shouldRenderAgain = sourceChanged || overlayChanged || self.parameters.revision != currentParameters.revision
            self.lock.unlock()
            if shouldRenderAgain { self.scheduleRender() }
        }
    }

    private func scheduleAnimationTick(frameRate: Int) {
        lock.lock()
        guard (captureIsActive || sourceFrames.latest.sourceUnavailable), !animationTickScheduled else {
            lock.unlock()
            return
        }
        animationTickScheduled = true
        lock.unlock()
        renderQueue.asyncAfter(deadline: .now() + .nanoseconds(1_000_000_000 / max(frameRate, 1))) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.animationTickScheduled = false
            let active = self.captureIsActive || self.sourceFrames.latest.sourceUnavailable
            self.lock.unlock()
            if active { self.scheduleRender(onlyWhileCaptureActive: true) }
        }
    }

    private func render(
        source: CVPixelBuffer?,
        metadata: CapturedFrameMetadata?,
        presentationTime: CMTime,
        sourceEpoch: UInt64,
        sourceGeneration: UInt64?,
        parameters: Parameters,
        cameraPoseOverride: CameraPose?,
        cursorStateOverride: CursorRenderState?
    ) -> Bool {
        guard let commandQueue, let textureCache else { return false }
        guard parameters.outputStopped || renderingError(for: parameters.scene) == nil else { return false }
        let outputEpoch = outputFrames.latest.epoch
        let overlaySnapshot = parameters.outputStopped ? nil : liveOverlaySources?.snapshot()
        let scene = parameters.scene
        var compositionScene = scene
        if scene.webcamOnly {
            compositionScene.sceneMode = .screen
            compositionScene.camera.mode = .fullScreen
            compositionScene.blurMode = scene.webcam.isBlurred ? .entireFrame : .off
            compositionScene.blurRadius = Float(min(scene.outputWidth, scene.outputHeight)) * scene.webcamBlurStrength
        }
        let coverWholeOutput = parameters.outputStopped || parameters.privacyCovers.contains(.output)
        let coverBase = coverWholeOutput || parameters.privacyCovers.contains(scene.webcamOnly ? .cameras : .screen)
        let coverCameras = parameters.privacyCovers.contains(.cameras)
        let showsOverlays = parameters.privacyProtectionAvailable && !parameters.emergencyPrivacyShieldActive && !coverWholeOutput
        let baseCoverTarget: PrivacyCoverTarget = coverWholeOutput ? .output : (scene.webcamOnly ? .cameras : .screen)
        let (backgroundMedia, fallbackMedia, covers) = lock.withLock {
            (self.backgroundMedia, self.sourceFallbackMedia, self.privacyCoverMedia)
        }
        var visibleCoverTargets = Set<PrivacyCoverTarget>()
        if !parameters.outputStopped && !parameters.emergencyPrivacyShieldActive {
            if coverBase { visibleCoverTargets.insert(baseCoverTarget) }
            if coverCameras && showsOverlays && ((scene.webcam.enabled && !scene.webcamOnly)
                || scene.additionalCameras.contains(where: { $0.layout.enabled })) {
                visibleCoverTargets.insert(.cameras)
            }
        }
        var coverFrames: [PrivacyCoverTarget: BackgroundMedia.Frame] = [:]
        for (target, media) in covers {
            let visible = visibleCoverTargets.contains(target)
            media.setPlaying(visible)
            if visible { coverFrames[target] = media.currentFrame(textureCache: textureCache) ?? media.staticFrame }
        }
        let baseCoverTexture = coverBase ? coverFrames[baseCoverTarget]?.texture : nil
        let animatedCover = visibleCoverTargets.contains { covers[$0]?.isAnimated == true }
        let lastGeometry = lastSourceGeometry.flatMap { geometry in
            geometry.mode == scene.sceneMode && geometry.webcamOnly == scene.webcamOnly
                && (scene.sceneMode == .screen || geometry.selectedWindowID == scene.selectedWindowID)
                ? geometry : nil
        }
        let windowMissing = compositionScene.sceneMode == .selectedWindowOnBackground
            && scene.selectedWindowID != nil && parameters.foregroundWindowRect == nil && lastGeometry != nil
        let activeSource = scene.webcamOnly ? overlaySnapshot?.camera : source
        let mainMissing = activeSource == nil || windowMissing
        let source = mainMissing ? nil : activeSource
        let missingDisplays = Array((metadata?.unavailableDisplays ?? []).prefix(32))
        let missingOverlays = (!coverCameras && (
            (scene.webcam.enabled && !scene.webcamOnly && overlaySnapshot?.camera == nil)
            || scene.additionalCameras.contains { $0.layout.enabled && overlaySnapshot?.cameraFrames[$0.source] == nil }))
            || scene.webOverlays.contains { $0.enabled && $0.sourceURL != nil && overlaySnapshot?.webImages[$0.id] == nil }
        let animatesPlaceholder = !parameters.emergencyPrivacyShieldActive
            && ((!coverBase && (mainMissing || !missingDisplays.isEmpty)) || (showsOverlays && missingOverlays))
        fallbackMedia?.setPlaying(animatesPlaceholder)
        let fallbackFrame = animatesPlaceholder ? fallbackMedia?.currentFrame(textureCache: textureCache) : nil
        let placeholderPhase = parameters.systemReduceMotionEnabled ? Float(0)
            : Float(CACurrentMediaTime().truncatingRemainder(dividingBy: 1.25) / 1.25)
        let foreground = scene.webcamOnly ? nil : mainMissing
            ? lastGeometry?.foreground ?? (scene.sceneMode == .selectedWindowOnBackground
                ? NormalizedBlurMask(x: 0, y: 0, width: 1, height: 1) : nil)
            : parameters.foregroundWindowRect
        let mediaFrame = coverBase ? nil : backgroundMedia?.currentFrame(textureCache: textureCache)
        let backgroundTexture = mediaFrame?.texture ?? parameters.backgroundTexture

        let width = parameters.scene.outputWidth
        let height = parameters.scene.outputHeight
        let outputColorSpace = parameters.scene.activeOutputColorSpace
        let isHDR = outputColorSpace.isHDR
        guard width > 0,
              height > 0,
              let pipeline = isHDR ? hdrPipeline : sdrPipeline,
              let destination = makeOutputBuffer(width: width, height: height, colorSpace: outputColorSpace) else { return false }
        let outputMetalFormat: MTLPixelFormat = isHDR ? .rgba16Float : .bgra8Unorm
        var sourceTextureReference: CVMetalTexture?
        if let source, !coverBase {
            let format: MTLPixelFormat = CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_64RGBAHalf
                ? .rgba16Float : .bgra8Unorm
            let result = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, textureCache, source, nil, format,
                CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source), 0, &sourceTextureReference
            )
            guard result == kCVReturnSuccess, sourceTextureReference != nil else { return false }
        }

        let outputTextureAttributes = [
            kCVMetalTextureUsage as String: NSNumber(value: MTLTextureUsage.renderTarget.union(.shaderRead).rawValue)
        ] as CFDictionary
        var outputTextureReference: CVMetalTexture?
        let outputResult = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            destination,
            outputTextureAttributes,
            outputMetalFormat,
            width,
            height,
            0,
            &outputTextureReference
        )

        guard outputResult == kCVReturnSuccess,
              let outputTextureReference,
              let sourceTexture = sourceTextureReference.flatMap(CVMetalTextureGetTexture) ?? fallbackBackgroundTexture,
              let outputTexture = CVMetalTextureGetTexture(outputTextureReference) else { return false }

        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return false }

        let thermalState = ProcessInfo.processInfo.thermalState
        let shouldThrottle = parameters.scene.adaptsQualityToThermalState
            && (thermalState == .serious || thermalState == .critical)
        let sourceAspect = source.map { CGFloat(CVPixelBufferGetWidth($0)) / CGFloat(max(CVPixelBufferGetHeight($0), 1)) }
            ?? lastGeometry?.aspect ?? CGFloat(width) / CGFloat(height)
        let cameraPose: CameraPose
        if mainMissing, let lastGeometry {
            cameraPose = lastGeometry.pose
        } else if parameters.scene.webcamOnly {
            cameraPose = CameraPose(centerX: 0.5, centerY: 0.5, zoom: 1)
        } else if parameters.scene.sceneMode == .selectedWindowOnBackground
            && !parameters.scene.cursorFollowOverlayEnabled {
            let foreground = parameters.foregroundWindowRect?.metalValue ?? SIMD4<Float>(0, 0, 1, 1)
            let windowAspect = sourceAspect * CGFloat(foreground.z / max(foreground.w, 0.001))
            let outputAspect = CGFloat(width) / CGFloat(height)
            let fitWidth = min(1, windowAspect / outputAspect)
            let fitHeight = min(1, outputAspect / windowAspect)
            // Preserve the window's size when a webcam appears. Leave only a
            // narrow edge margin; older profiles may have a larger saved margin.
            let zoom = min(0.96, max(0.25, parameters.scene.windowCompositionScale
                * (1 - 2 * min(parameters.scene.windowCompositionPadding, 0.025))))
            let baseCenterX = 0.5 + CGFloat(zoom) * (CGFloat(parameters.scene.windowCompositionPositionX) - 0.5)
            let baseCenterY = 0.5 + CGFloat(zoom) * (CGFloat(parameters.scene.windowCompositionPositionY) - 0.5)
            var shift = CGSize.zero
            if parameters.scene.webcam.enabled {
                let webcamWidth = Self.webcamPresentationWidth(scene: parameters.scene, contentAspect: windowAspect)
                let webcamSize = Self.webcamPresentationSize(scene: parameters.scene, width: webcamWidth, camera: overlaySnapshot?.camera, lastAspect: primaryCameraAspect)
                shift = Self.windowDisplacement(
                    webcamPosition: parameters.scene.webcam.position,
                    webcamSize: webcamSize,
                    windowCenter: CGPoint(x: baseCenterX, y: baseCenterY),
                    windowSize: CGSize(width: fitWidth * CGFloat(zoom), height: fitHeight * CGFloat(zoom))
                )
            }
            cameraPose = CameraPose(
                centerX: 1 - parameters.scene.windowCompositionPositionX - Float(shift.width) / zoom,
                centerY: 1 - parameters.scene.windowCompositionPositionY - Float(shift.height) / zoom,
                zoom: zoom
            )
        } else {
            var pose = cameraPoseOverride ?? cameraDirector.pose(
                at: presentationTime,
                configuration: Self.effectiveCameraConfiguration(
                    parameters.scene.camera,
                    systemReduceMotionEnabled: parameters.systemReduceMotionEnabled
                )
            )
            if parameters.scene.sceneMode == .screen,
               parameters.scene.camera.mode == .smart,
               parameters.scene.webcam.enabled,
               let active = parameters.activeWindowRect?.metalValue,
               active.z > 0, active.w > 0 {
                let webcamWidth = Self.webcamPresentationWidth(scene: parameters.scene, contentAspect: sourceAspect,
                    activeWindowWidth: CGFloat(active.z) * min(1, sourceAspect / (CGFloat(width) / CGFloat(height))) * CGFloat(pose.zoom))
                let webcamSize = Self.webcamPresentationSize(scene: parameters.scene, width: webcamWidth, camera: overlaySnapshot?.camera, lastAspect: primaryCameraAspect)
                let outputAspect = CGFloat(width) / CGFloat(height)
                let fitWidth = min(1, sourceAspect / outputAspect)
                let fitHeight = min(1, outputAspect / sourceAspect)
                let center = CGPoint(
                    x: 0.5 + CGFloat(pose.zoom) * ((1 - fitWidth) / 2 + CGFloat(active.x + active.z / 2) * fitWidth - CGFloat(pose.centerX)),
                    y: 0.5 + CGFloat(pose.zoom) * ((1 - fitHeight) / 2 + CGFloat(active.y + active.w / 2) * fitHeight - CGFloat(pose.centerY))
                )
                let size = CGSize(width: CGFloat(active.z) * fitWidth * CGFloat(pose.zoom),
                                  height: CGFloat(active.w) * fitHeight * CGFloat(pose.zoom))
                let shift = Self.windowDisplacement(webcamPosition: parameters.scene.webcam.position,
                                                    webcamSize: webcamSize,
                                                    windowCenter: center, windowSize: size)
                pose.centerX -= Float(shift.width) / max(pose.zoom, 0.5)
                pose.centerY -= Float(shift.height) / max(pose.zoom, 0.5)
            }
            cameraPose = pose
        }
        // SCStreamConfiguration already sizes the delivered pixel buffer to the
        // chosen display or window. SCFrameInfo.contentRect describes the
        // captured content in its own coordinate system, not a second crop of
        // that buffer. Applying it here cuts off window edges and changes the
        // aspect ratio when a window is moved or resized.
        let sourceContentRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        let cursorState = cursorStateOverride ?? parameters.cursorState
        let cursorSettings = parameters.scene.cursor
        var uniforms = SceneRenderUniforms(
            aspects: SIMD2<Float>(Float(width) / Float(height), Float(sourceAspect)),
            background: parameters.shaderBackground,
            backgroundSecondary: parameters.shaderBackgroundSecondary,
            backgroundGradient: SIMD4<Float>(
                parameters.shaderGradient.x,
                parameters.shaderGradient.y,
                parameters.shaderGradient.z,
                parameters.shaderGradient.w > 0.5
                    && parameters.scene.backgroundGradient?.animationEnabled == true
                    ? 1 + Float(ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 1000))
                    : parameters.shaderGradient.w
            ),
            camera: SIMD4<Float>(
                cameraPose.zoom,
                cameraPose.centerX,
                cameraPose.centerY,
                Float(height)
            ),
            appearance: SIMD4<Float>(
                compositionScene.blurRadius,
                parameters.scene.windowCornerRadius,
                parameters.scene.windowBorderWidth,
                parameters.scene.windowShadowRadius
            ),
            windowStyle: SIMD4<Float>(
                parameters.scene.windowOpacity,
                parameters.scene.highlightsActiveWindow ? 1 : 0,
                parameters.scene.frameCornerRadius / Float(height),
                Float(width) / Float(height)
            ),
            modes: SIMD4<UInt32>(
                compositionScene.blurMode.shaderValue,
                compositionScene.sceneMode.shaderValue,
                (compositionScene.camera.mode == .fullScreen && compositionScene.sceneMode == .screen)
                    || compositionScene.sceneMode == .selectedWindowOnBackground
                    ? FitMode.fit.shaderValue
                    : compositionScene.fitMode.shaderValue,
                scene.webcamOnly ? 0 : UInt32(parameters.blurMasks.count)
            ),
            maskCounts: SIMD4<UInt32>(
                scene.webcamOnly ? 0 : UInt32(parameters.privacyMasks.count),
                foreground == nil ? 0 : 1,
                parameters.scene.performanceProfile.shaderValue,
                shouldThrottle ? 1 : 0
            ),
            foreground: foreground?.metalValue ?? SIMD4<Float>(0, 0, 1, 1),
            sourceContent: SIMD4<Float>(
                Float(sourceContentRect.minX),
                Float(sourceContentRect.minY),
                Float(sourceContentRect.width),
                Float(sourceContentRect.height)
            ),
            focusRect: parameters.activeWindowRect?.metalValue ?? .zero,
            borderColor: parameters.shaderBorderColor,
            safety: SIMD4<UInt32>(
                (parameters.privacyProtectionAvailable || mainMissing) && !parameters.emergencyPrivacyShieldActive ? 1 : 0,
                backgroundTexture == nil ? 0 : 1,
                parameters.emergencyPrivacyShieldActive ? 1 : 0,
                parameters.cursorImageTexture == nil ? 0 : 1
            ),
            cursor: SIMD4<Float>(
                cursorState.pointerX,
                cursorState.pointerY,
                cursorSettings.size,
                cursorSettings.mode.shaderValue
            ),
            cursorColor: parameters.shaderCursorColor,
            click: SIMD4<Float>(
                cursorState.clickAge,
                cursorState.clickKind,
                cursorSettings.clickDuration,
                cursorSettings.clickRadius
            ),
            clickColor: parameters.shaderClickColor,
            cursorOptions: SIMD4<Float>(
                cursorSettings.shadowEnabled ? 1 : 0,
                cursorSettings.highlightEnabled ? 1 : 0,
                cursorSettings.style.shaderValue,
                cursorState.pointerVisible && !scene.webcamOnly ? 1 : 0
            ),
            clickOptions: SIMD4<Float>(
                cursorSettings.clickRingEnabled ? 1 : 0,
                cursorSettings.rippleEnabled ? 1 : 0,
                cursorSettings.scaleOnClickEnabled ? 1 : 0,
                cursorSettings.clickHighlightEnabled ? 1 : 0
            ),
            clickPosition: SIMD4<Float>(
                cursorState.clickX,
                cursorState.clickY,
                cursorSettings.doubleClickEnabled ? 1 : 0,
                cursorSettings.rightClickEnabled ? 1 : 0
            ),
            placement: SIMD4<Float>(
                parameters.scene.placementScale,
                parameters.scene.placementPositionX,
                parameters.scene.placementPositionY,
                0
            ),
            colorSpace: SIMD4<Float>(isHDR ? 1 : 0, outputColorSpace.requiresWideGamut ? 1 : 0, scene.webcamOnly ? 1 : 0, 0),
            alwaysBlur: SIMD4<UInt32>(scene.webcamOnly ? 0 : UInt32(parameters.alwaysBlurMasks.count), 0, 0, 0),
            placeholder: SIMD4(mainMissing ? 1 : 0, placeholderPhase, fallbackFrame == nil ? 0 : 1,
                               scene.webcamOnly ? 0 : Float(missingDisplays.count)),
            cover: SIMD2<UInt32>(parameters.outputStopped ? 2 : (coverBase ? 1 : 0), baseCoverTexture == nil ? 0 : 1)
        )

        let needsSourceBlur = !coverBase && !mainMissing && parameters.privacyProtectionAvailable
            && !parameters.emergencyPrivacyShieldActive
            && (compositionScene.blurRadius > 0 || uniforms.alwaysBlur.x > 0) && (
            compositionScene.blurMode == .entireFrame
                || (compositionScene.blurMode == .selectedWindows && uniforms.modes.w > 0)
                || (compositionScene.blurMode == .background && compositionScene.sceneMode == .screen)
                || uniforms.alwaysBlur.x > 0
        )
        var blurredSourceTexture: MTLTexture?
        if needsSourceBlur {
            let radius = sourceBlurRadius(
                scene: compositionScene,
                cameraPose: cameraPose,
                sourceAspect: sourceAspect,
                foreground: foreground?.metalValue ?? SIMD4<Float>(0, 0, 1, 1),
                outputSize: CGSize(width: width, height: height),
                minimumRadius: uniforms.alwaysBlur.x == 0 ? 0 : 40
            )
            guard let targets = makeBlurTextures(for: sourceTexture, crop: sourceContentRect, radius: radius,
                                                 maximumEdge: min(1600, max(width, height)), reusing: sourceBlurTargets),
                  encodeGaussianBlur(source: sourceTexture, targets: targets, crop: sourceContentRect,
                                     radius: radius, colorMode: isHDR ? (scene.webcamOnly ? 3 : 2) : (outputColorSpace.requiresWideGamut ? 1 : 0),
                                     commandBuffer: commandBuffer) else {
                onOutputRenderFailure?("Metal could not encode the reduced-resolution blur passes.")
                return false
            }
            sourceBlurTargets = targets
            blurredSourceTexture = targets.vertical
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = outputTexture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return false }

        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(sourceTexture, index: 0)
        encoder.setFragmentTexture(blurredSourceTexture ?? sourceTexture, index: 1)
        encoder.setFragmentTexture(backgroundTexture ?? fallbackBackgroundTexture, index: 3)
        encoder.setFragmentTexture(parameters.cursorImageTexture ?? fallbackCursorTexture, index: 4)
        encoder.setFragmentTexture(fallbackFrame?.texture ?? fallbackBackgroundTexture, index: 5)
        encoder.setFragmentTexture(baseCoverTexture ?? fallbackBackgroundTexture, index: 6)
        // This buffer is always bound even when the current frame has no missing displays.
        var emptyDisplay = SIMD4<Float>.zero
        if missingDisplays.isEmpty {
            encoder.setFragmentBytes(&emptyDisplay, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
        } else {
            missingDisplays.withUnsafeBufferPointer { values in
                if let baseAddress = values.baseAddress {
                    encoder.setFragmentBytes(baseAddress, length: values.count * MemoryLayout<SIMD4<Float>>.stride, index: 4)
                }
            }
        }
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SceneRenderUniforms>.stride, index: 0)
        if !parameters.blurMasks.isEmpty {
            parameters.blurMasks.withUnsafeBufferPointer { values in
                if let baseAddress = values.baseAddress {
                    encoder.setFragmentBytes(baseAddress, length: MemoryLayout<SIMD4<Float>>.stride * values.count, index: 1)
                }
            }
        }
        if !parameters.privacyMasks.isEmpty {
            parameters.privacyMasks.withUnsafeBufferPointer { values in
                if let baseAddress = values.baseAddress {
                    encoder.setFragmentBytes(baseAddress, length: MemoryLayout<SIMD4<Float>>.stride * values.count, index: 2)
                }
            }
        }
        if !parameters.alwaysBlurMasks.isEmpty {
            parameters.alwaysBlurMasks.withUnsafeBufferPointer { values in
                if let baseAddress = values.baseAddress {
                    encoder.setFragmentBytes(baseAddress, length: MemoryLayout<SIMD4<Float>>.stride * values.count, index: 3)
                }
            }
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        let liveOverlayLifetimes = showsOverlays
            ? encodeLiveOverlays(
                on: commandBuffer,
                destination: outputTexture,
                scene: parameters.scene,
                snapshot: overlaySnapshot,
                textureCache: textureCache,
                fallbackTexture: fallbackFrame?.texture,
                coverCameras: coverCameras,
                cameraCoverTexture: coverFrames[.cameras]?.texture,
                placeholderPhase: placeholderPhase,
                contentAspect: sourceAspect * CGFloat((parameters.foregroundWindowRect?.metalValue.z ?? 1) / max(parameters.foregroundWindowRect?.metalValue.w ?? 1, 0.001)),
                activeWindowWidth: parameters.activeWindowRect.map { CGFloat($0.width) * min(1, sourceAspect / (CGFloat(width) / CGFloat(height))) * CGFloat(cameraPose.zoom) }
            )
            : []
        let syphonConversionRequired = outputColorSpace.requiresWideGamut && syphonOutput?.hasClients == true
        let toneMappedSyphonTexture: MTLTexture?
        if syphonConversionRequired {
            let pipeline = isHDR ? syphonToneMapPipeline : syphonP3ConversionPipeline
            toneMappedSyphonTexture = pipeline.flatMap {
                makeConvertedSyphonTexture(from: outputTexture, commandBuffer: commandBuffer, pipeline: $0)
            }
        } else {
            toneMappedSyphonTexture = nil
        }

        let outputFrameStore = self.outputFrames
        let sourceFrameStore = self.sourceFrames
        let parameterLock = self.lock
        let parameterRevision = parameters.revision
        let sourceTextureLifetime = sourceTextureReference
        let outputTextureLifetime = outputTextureReference
        let toneMappedTextureLifetime = toneMappedSyphonTexture
        let backgroundTextureLifetime = mediaFrame?.lifetime
        let backgroundPixelBufferLifetime = mediaFrame?.pixelBuffer
        let retainedCoverFrames = coverFrames

        // Serialize submission with scene updates and discard source frames
        // that were already superseded while this render was being prepared.
        lock.lock()
        let latestSource = sourceFrameStore.latest
        let sourceIsCurrent = parameters.outputStopped || (latestSource.epoch == sourceEpoch
            && sourceGeneration.map { $0 == latestSource.generation } != false)
        guard self.parameters.revision == parameterRevision, sourceIsCurrent else {
            lock.unlock()
            return false
        }
        if !parameters.outputStopped && !mainMissing && parameters.privacyProtectionAvailable {
            lastSourceGeometry = SourceGeometry(mode: scene.sceneMode, selectedWindowID: scene.selectedWindowID,
                                                webcamOnly: scene.webcamOnly, aspect: sourceAspect,
                                                pose: cameraPose, foreground: foreground)
        }
        commandBuffer.addCompletedHandler { buffer in
            parameterLock.lock()
            let configurationIsCurrent = self.parameters.revision == parameterRevision
            let captureIsActive = self.captureIsActive || sourceFrameStore.latest.sourceUnavailable
            let isFrozen = self.frozenSource != nil
            parameterLock.unlock()
            // GPU work is single-flight. A newer frame from the same source
            // doesn't invalidate this completed frame. A source reset still does.
            let sourceIsCurrent = parameters.outputStopped || sourceFrameStore.latest.epoch == sourceEpoch
            if buffer.status == .completed,
               configurationIsCurrent,
               sourceIsCurrent {
                outputFrameStore.publish(destination, presentationTime: presentationTime, ifEpoch: outputEpoch,
                                         isSourcePlaceholder: mainMissing && !coverBase && !parameters.emergencyPrivacyShieldActive)
                if syphonConversionRequired,
                   toneMappedTextureLifetime == nil,
                   self.syphonOutput?.hasClients == true {
                    try? self.syphonOutput?.setEnabled(false)
                    self.onOutputRenderFailure?("Syphon could not allocate its color-converted output texture.")
                }
                let animatedBackground = !coverBase && (parameters.scene.backgroundGradient?.animationEnabled == true
                    || backgroundMedia?.isAnimated == true)
                let animatedPlaceholder = animatesPlaceholder
                    && (!parameters.systemReduceMotionEnabled || fallbackMedia?.isAnimated == true)
                if !parameters.outputStopped && captureIsActive && (!isFrozen || animatedPlaceholder || animatedCover) && (animatedBackground || animatedPlaceholder || animatedCover || self.cameraDirector.isAnimating(configuration: Self.effectiveCameraConfiguration(
                    parameters.scene.camera,
                    systemReduceMotionEnabled: parameters.systemReduceMotionEnabled
                ))) {
                    let maximumRate = animatedBackground || animatedCover ? 30 : animatedPlaceholder ? 20 : 120
                    let frameRate = min(max(parameters.scene.outputFramesPerSecond, 1), maximumRate)
                    self.scheduleAnimationTick(frameRate: frameRate)
                }
            } else if buffer.status != .completed {
                if configurationIsCurrent && sourceIsCurrent {
                    try? self.syphonOutput?.setEnabled(false)
                    self.onOutputRenderFailure?(buffer.error?.localizedDescription ?? "The Metal command buffer failed.")
                }
            }
            _ = sourceTextureLifetime
            _ = outputTextureLifetime
            _ = toneMappedTextureLifetime
            _ = backgroundTextureLifetime
            _ = backgroundPixelBufferLifetime
            _ = fallbackFrame
            _ = retainedCoverFrames
            _ = liveOverlayLifetimes
            self.inFlightFrames.signal()
        }
        if let syphonOutput {
            if outputColorSpace.requiresWideGamut {
                if let toneMappedSyphonTexture {
                    syphonOutput.publish(texture: toneMappedSyphonTexture, on: commandBuffer, width: width, height: height)
                }
            } else {
                syphonOutput.publish(texture: outputTexture, on: commandBuffer, width: width, height: height)
            }
        }
        commandBuffer.commit()
        lock.unlock()
        return true
    }

    private struct LiveOverlayUniforms {
        var rect: SIMD4<Float>
        var crop: SIMD4<Float>
        var shape: UInt32
        var outputMode: UInt32
        var cornerRadius: Float
        var frameCornerRadius: Float
        var outputAspect: Float
        var placeholder: SIMD4<Float>
    }

    private enum OverlayFill: Float {
        case live = 0, missing = 1, cover = 2
    }

    private func encodeLiveOverlays(
        on commandBuffer: MTLCommandBuffer,
        destination: MTLTexture,
        scene: SceneConfiguration,
        snapshot: LiveOverlaySources.Snapshot?,
        textureCache: CVMetalTextureCache,
        fallbackTexture: MTLTexture?,
        coverCameras: Bool,
        cameraCoverTexture: MTLTexture?,
        placeholderPhase: Float,
        contentAspect: CGFloat,
        activeWindowWidth: CGFloat?
    ) -> [CVMetalTexture] {
        guard let snapshot, let placeholderTexture = fallbackTexture ?? fallbackBackgroundTexture,
              let pipeline = scene.activeOutputColorSpace.isHDR ? liveOverlayHDRPipeline : liveOverlaySDRPipeline else { return [] }
        let fullCrop = SIMD4<Float>(0, 0, 1, 1)
        var layers: [(MTLTexture, CGRect, SIMD4<Float>, UInt32, OverlayFill)] = []
        var lifetimes: [CVMetalTexture] = []
        var blurredLayers = Set<UUID?>()

        // Regions of the same window share one CVMetalTexture for this composition.
        var textures: [ObjectIdentifier: MTLTexture] = [:]
        let outputAspect = CGFloat(scene.outputWidth) / CGFloat(scene.outputHeight)
        let sceneBlurredWindows = scene.blurMode == .selectedWindows
            ? Set(scene.trackedWindows.filter(\.shouldBlur).map(\.id)) : []
        let privateWindows = Set(scene.trackedWindows.filter(\.isPrivate).map(\.id))

        func appendCamera(_ webcam: WebcamConfiguration, frame: CVPixelBuffer?, layerID: UUID?, forceBlur: Bool = false) {
            let texture: MTLTexture?
            if let frame, !coverCameras {
                let sourceID = ObjectIdentifier(frame)
                if let existing = textures[sourceID] {
                    texture = existing
                } else {
                    var reference: CVMetalTexture?
                    let result = CVMetalTextureCacheCreateTextureFromImage(
                        kCFAllocatorDefault, textureCache, frame, nil, .bgra8Unorm,
                        CVPixelBufferGetWidth(frame), CVPixelBufferGetHeight(frame), 0, &reference
                    )
                    if result == kCVReturnSuccess, let reference, let created = CVMetalTextureGetTexture(reference) {
                        textures[sourceID] = created
                        lifetimes.append(reference)
                        texture = created
                    } else {
                        texture = nil
                    }
                }
            } else {
                texture = nil
            }
            let previousAspect = layerID.flatMap { cameraLayerAspects[$0] } ?? (layerID == nil ? primaryCameraAspect : nil)
            let cameraAspect = frame.map { CGFloat(CVPixelBufferGetWidth($0)) / CGFloat(max(CVPixelBufferGetHeight($0), 1)) }
                ?? previousAspect ?? (16.0 / 9.0)
            if frame != nil {
                if let layerID { cameraLayerAspects[layerID] = cameraAspect }
                else { primaryCameraAspect = cameraAspect }
            }
            let width = Self.cameraPresentationWidth(webcam, scene: scene, contentAspect: contentAspect,
                                                     activeWindowWidth: activeWindowWidth)
            let size = webcam.presentationSize(width: width, outputAspect: outputAspect, sourceAspect: cameraAspect)
            let target = webcam.placementRect(size: size)
            let previousRect = layerID.flatMap { cameraLayerPositions[$0]?.rect } ?? (layerID == nil ? smoothedWebcamRect : nil)
            let rect = frame == nil
                ? previousRect ?? smoothWebcamRect(toward: target, layerID: layerID)
                : smoothWebcamRect(toward: target, layerID: layerID)
            if coverCameras {
                layers.append((cameraCoverTexture ?? placeholderTexture, rect, fullCrop, webcam.shape.shaderValue, .cover))
                return
            }
            let sourceCrop = webcam.sourceCrop(cameraAspect: cameraAspect)
            let crop = SIMD4(Float(sourceCrop.minX), Float(sourceCrop.minY), Float(sourceCrop.width), Float(sourceCrop.height))
            guard let texture else {
                layers.append((placeholderTexture, rect, fullCrop, webcam.shape.shaderValue, .missing))
                return
            }
            if webcam.isBlurred || forceBlur {
                let strength = CGFloat(forceBlur ? max(0.1, scene.webcamBlurStrength) : scene.webcamBlurStrength)
                let cropAspect = cameraAspect * sourceCrop.width / max(sourceCrop.height, 0.0001)
                let radius = SIMD2(Float(strength * min(1, 1 / cropAspect)), Float(strength * min(1, cropAspect)))
                if let targets = makeBlurTextures(for: texture, crop: sourceCrop, radius: radius, maximumEdge: 384,
                                                  reusing: cameraBlurTargets[layerID]),
                   encodeGaussianBlur(source: texture, targets: targets, crop: sourceCrop, radius: radius,
                                      colorMode: 0, commandBuffer: commandBuffer) {
                    cameraBlurTargets[layerID] = targets
                    blurredLayers.insert(layerID)
                    layers.append((targets.vertical, rect, fullCrop, webcam.shape.shaderValue, .live))
                } else {
                    layers.append((placeholderTexture, rect, fullCrop, webcam.shape.shaderValue, .cover))
                }
            } else {
                layers.append((texture, rect, crop, webcam.shape.shaderValue, .live))
            }
        }

        if scene.webcam.enabled && !scene.webcamOnly {
            appendCamera(scene.webcam, frame: snapshot.camera, layerID: nil)
        } else {
            smoothedWebcamRect = nil
            lastWebcamLayoutTime = 0
        }
        var liveLayerIDs = Set<UUID>()
        for layer in scene.additionalCameras where layer.layout.enabled {
            let frame = snapshot.cameraFrames[layer.source]
            var forceBlur = false
            if case .window(let window) = layer.source {
                guard !privateWindows.contains(window.windowID) else { continue }
                forceBlur = sceneBlurredWindows.contains(window.windowID)
            }
            liveLayerIDs.insert(layer.id)
            appendCamera(layer.layout, frame: frame, layerID: layer.id, forceBlur: forceBlur)
        }
        cameraLayerPositions = cameraLayerPositions.filter { liveLayerIDs.contains($0.key) }
        cameraLayerAspects = cameraLayerAspects.filter { liveLayerIDs.contains($0.key) }
        cameraBlurTargets = cameraBlurTargets.filter { blurredLayers.contains($0.key) }

        for overlay in scene.webOverlays where overlay.enabled {
            let rect = overlay.frameRect
            guard let image = snapshot.webImages[overlay.id], let loader = liveOverlayTextureLoader else {
                cachedWebTextures[overlay.id] = nil
                if overlay.sourceURL != nil {
                    layers.append((placeholderTexture, rect, fullCrop, 0, .missing))
                }
                continue
            }
            let texture: MTLTexture
            if let cached = cachedWebTextures[overlay.id], cached.image === image {
                texture = cached.texture
            } else if let loaded = try? loader.newTexture(cgImage: image, options: [.SRGB: false]) {
                texture = loaded
                cachedWebTextures[overlay.id] = (image, loaded)
            } else { continue }
            layers.append((texture, rect, fullCrop, 0, .live))
        }
        cachedWebTextures = cachedWebTextures.filter { key, _ in
            scene.webOverlays.contains(where: { $0.id == key && $0.enabled })
        }
        guard !layers.isEmpty else { return lifetimes }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = destination
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return lifetimes }
        encoder.setRenderPipelineState(pipeline)
        let outputWidth = CGFloat(destination.width)
        let outputHeight = CGFloat(destination.height)
        for (texture, rect, crop, shape, fill) in layers {
            guard rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { continue }
            let left = Int(max(0, min(1, rect.minX)) * outputWidth)
            let top = Int(max(0, min(1, rect.minY)) * outputHeight)
            let right = Int(ceil(max(0, min(1, rect.maxX)) * outputWidth))
            let bottom = Int(ceil(max(0, min(1, rect.maxY)) * outputHeight))
            guard left < right, top < bottom else { continue }
            encoder.setScissorRect(MTLScissorRect(x: left, y: top, width: right - left, height: bottom - top))
            var uniforms = LiveOverlayUniforms(
                rect: SIMD4<Float>(Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height)),
                crop: crop,
                shape: shape,
                outputMode: scene.activeOutputColorSpace.isHDR ? 2 : (scene.activeOutputColorSpace.requiresWideGamut ? 1 : 0),
                cornerRadius: 0.16,
                frameCornerRadius: scene.frameCornerRadius / Float(max(scene.outputHeight, 1)),
                outputAspect: Float(scene.outputWidth) / Float(max(scene.outputHeight, 1)),
                placeholder: SIMD4(fill.rawValue, placeholderPhase, fallbackTexture == nil ? 0 : 1,
                                   fill == .cover && cameraCoverTexture === texture ? 1 : 0)
            )
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LiveOverlayUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        encoder.endEncoding()
        return lifetimes
    }

    private func smoothWebcamRect(toward target: CGRect, layerID: UUID?) -> CGRect {
        let now = CACurrentMediaTime()
        let previous: (rect: CGRect, time: CFTimeInterval)?
        if let layerID {
            previous = cameraLayerPositions[layerID]
        } else {
            previous = smoothedWebcamRect.map { ($0, lastWebcamLayoutTime) }
        }
        let next: CGRect
        if let previous {
            let elapsed = min(max(now - previous.time, 1.0 / 120.0), 0.1)
            let fraction = CGFloat(1 - exp(-elapsed / 0.23))
            next = CGRect(x: previous.rect.minX + (target.minX - previous.rect.minX) * fraction,
                          y: previous.rect.minY + (target.minY - previous.rect.minY) * fraction,
                          width: previous.rect.width + (target.width - previous.rect.width) * fraction,
                          height: previous.rect.height + (target.height - previous.rect.height) * fraction)
        } else {
            next = target
        }
        if let layerID { cameraLayerPositions[layerID] = (next, now) }
        else {
            smoothedWebcamRect = next
            lastWebcamLayoutTime = now
        }
        return next
    }

    private static func webcamPresentationSize(scene: SceneConfiguration, width: CGFloat, camera: CVPixelBuffer?, lastAspect: CGFloat?) -> CGSize {
        let outputAspect = CGFloat(scene.outputWidth) / CGFloat(scene.outputHeight)
        let cameraAspect = camera.map { CGFloat(CVPixelBufferGetWidth($0)) / CGFloat(max(CVPixelBufferGetHeight($0), 1)) } ?? lastAspect ?? (16.0 / 9.0)
        return scene.webcam.presentationSize(width: width, outputAspect: outputAspect, sourceAspect: cameraAspect)
    }

    private static func windowDisplacement(
        webcamPosition: CGPoint,
        webcamSize: CGSize,
        windowCenter: CGPoint,
        windowSize: CGSize
    ) -> CGSize {
        let margin: CGFloat = 0.025
        let horizontal = abs(webcamPosition.x - 0.5) >= abs(webcamPosition.y - 0.5)
        if horizontal {
            let direction: CGFloat = webcamPosition.x <= 0.5 ? 1 : -1
            let desired = min(0.2, webcamSize.width * 0.58)
            let room = direction > 0
                ? 1 - margin - windowSize.width / 2 - windowCenter.x
                : windowCenter.x - windowSize.width / 2 - margin
            return CGSize(width: direction * max(0, min(desired, room)), height: 0)
        }
        let direction: CGFloat = webcamPosition.y <= 0.5 ? 1 : -1
        let desired = min(0.18, webcamSize.height * 0.58)
        let room = direction > 0
            ? 1 - margin - windowSize.height / 2 - windowCenter.y
            : windowCenter.y - windowSize.height / 2 - margin
        return CGSize(width: 0, height: direction * max(0, min(desired, room)))
    }

    private static func webcamPresentationWidth(scene: SceneConfiguration, contentAspect: CGFloat, activeWindowWidth: CGFloat? = nil) -> CGFloat {
        cameraPresentationWidth(scene.webcam, scene: scene, contentAspect: contentAspect, activeWindowWidth: activeWindowWidth)
    }

    private static func cameraPresentationWidth(_ webcam: WebcamConfiguration, scene: SceneConfiguration,
                                                contentAspect: CGFloat, activeWindowWidth: CGFloat?) -> CGFloat {
        let outputAspect = CGFloat(scene.outputWidth) / CGFloat(max(scene.outputHeight, 1))
        let maximum = CGFloat(webcam.maximumWidth)
        let minimum = min(max(CGFloat(webcam.minimumWidth), 0.05), maximum)
        guard webcam.adaptsSize else { return maximum }
        let occupiedWidth = scene.sceneMode == .selectedWindowOnBackground
            ? min(1, contentAspect / outputAspect) * min(0.96, max(0.25, CGFloat(scene.windowCompositionScale)))
            : activeWindowWidth ?? 0
        guard occupiedWidth > 0 else { return maximum }
        return min(maximum, max(minimum, 1 - occupiedWidth - 0.06))
    }

    private struct BlurTextureSet {
        let reduced: MTLTexture
        let horizontal: MTLTexture
        let vertical: MTLTexture
        let size: CGSize
    }

    private static func effectiveCameraConfiguration(
        _ configuration: CameraConfiguration,
        systemReduceMotionEnabled: Bool
    ) -> CameraConfiguration {
        var effective = configuration
        effective.reducesMotion = configuration.reducesMotion || systemReduceMotionEnabled
        return effective
    }

    private func makeBlurTextures(for source: MTLTexture, crop: CGRect, radius: SIMD2<Float>,
                                  maximumEdge: Int, reusing cached: BlurTextureSet?) -> BlurTextureSet? {
        guard let device, crop.width > 0, crop.height > 0 else { return nil }
        let contentWidth = max(1, CGFloat(source.width) * crop.width)
        let contentHeight = max(1, CGFloat(source.height) * crop.height)
        let sourceRadius = max(CGFloat(radius.x) * contentWidth, CGFloat(radius.y) * contentHeight, 1)
        // Limit the distance between Gaussian samples at high strengths.
        let scale = min(0.4, CGFloat(maximumEdge) / max(contentWidth, contentHeight), 18 / sourceRadius)
        let width = max(1, Int((contentWidth * scale).rounded()))
        let height = max(1, Int((contentHeight * scale).rounded()))
        let size = CGSize(width: width, height: height)
        if let cached, cached.size == size { return cached }

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let reduced = device.makeTexture(descriptor: descriptor),
              let horizontal = device.makeTexture(descriptor: descriptor),
              let vertical = device.makeTexture(descriptor: descriptor) else { return nil }
        return BlurTextureSet(reduced: reduced, horizontal: horizontal, vertical: vertical, size: size)
    }

    private func sourceBlurRadius(
        scene: SceneConfiguration,
        cameraPose: CameraPose,
        sourceAspect: CGFloat,
        foreground: SIMD4<Float>,
        outputSize: CGSize,
        minimumRadius: Float
    ) -> SIMD2<Float> {
        let foregroundAspect = sourceAspect * CGFloat(foreground.z) / max(CGFloat(foreground.w), 0.0001)
        let outputAspect = outputSize.width / max(outputSize.height, 1)
        var fitSize = CGSize(width: 1, height: 1)
        if foregroundAspect > outputAspect {
            fitSize.height = outputAspect / foregroundAspect
        } else {
            fitSize.width = foregroundAspect / outputAspect
        }
        var contentSize = fitSize
        let effectiveFitMode: FitMode = (scene.camera.mode == .fullScreen && scene.sceneMode == .screen)
            || scene.sceneMode == .selectedWindowOnBackground ? .fit : scene.fitMode
        switch effectiveFitMode {
        case .fit:
            break
        case .fill:
            contentSize = foregroundAspect > outputAspect
                ? CGSize(width: foregroundAspect / outputAspect, height: 1)
                : CGSize(width: 1, height: outputAspect / foregroundAspect)
        case .smart:
            let cropFraction = foregroundAspect > outputAspect
                ? 1 - outputAspect / foregroundAspect
                : 1 - foregroundAspect / outputAspect
            if cropFraction <= 0.12 {
                contentSize = foregroundAspect > outputAspect
                    ? CGSize(width: foregroundAspect / outputAspect, height: 1)
                    : CGSize(width: 1, height: outputAspect / foregroundAspect)
            }
        case .custom:
            contentSize = CGSize(
                width: fitSize.width * CGFloat(scene.placementScale),
                height: fitSize.height * CGFloat(scene.placementScale)
            )
        }
        let zoom = max(CGFloat(cameraPose.zoom), 0.5)
        let outputWidth = max(outputSize.width, 1)
        let outputHeight = max(outputSize.height, 1)
        let radius = CGFloat(max(scene.blurRadius, minimumRadius))
        return SIMD2(
            Float(radius * CGFloat(foreground.z) / (outputWidth * max(contentSize.width, 0.0001) * zoom)),
            Float(radius * CGFloat(foreground.w) / (outputHeight * max(contentSize.height, 0.0001) * zoom))
        )
    }

    private struct BlurPassUniforms {
        var crop: SIMD4<Float>
        var radiusAndSampleStep: SIMD4<Float>
        var colorMode: UInt32
    }

    private func encodeGaussianBlur(source: MTLTexture, targets: BlurTextureSet, crop: CGRect, radius: SIMD2<Float>,
                                    colorMode: UInt32, commandBuffer: MTLCommandBuffer) -> Bool {
        guard let blurDownsamplePipeline, let blurHorizontalPipeline, let blurVerticalPipeline else { return false }
        let width = Float(targets.size.width)
        let height = Float(targets.size.height)
        var uniforms = BlurPassUniforms(
            crop: SIMD4(Float(crop.minX), Float(crop.minY), Float(crop.width), Float(crop.height)),
            radiusAndSampleStep: SIMD4(max(radius.x * width, 0.5), max(radius.y * height, 0.5),
                                       Float(crop.width) / width, Float(crop.height) / height),
            colorMode: colorMode
        )
        return encodeBlurPass(source: source, destination: targets.reduced, pipeline: blurDownsamplePipeline,
                              commandBuffer: commandBuffer, uniforms: &uniforms)
            && encodeBlurPass(source: targets.reduced, destination: targets.horizontal, pipeline: blurHorizontalPipeline,
                              commandBuffer: commandBuffer, uniforms: &uniforms)
            && encodeBlurPass(source: targets.horizontal, destination: targets.vertical, pipeline: blurVerticalPipeline,
                              commandBuffer: commandBuffer, uniforms: &uniforms)
    }

    private func encodeBlurPass(
        source: MTLTexture,
        destination: MTLTexture,
        pipeline: MTLRenderPipelineState,
        commandBuffer: MTLCommandBuffer,
        uniforms: inout BlurPassUniforms
    ) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = destination
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<BlurPassUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    private func makeConvertedSyphonTexture(
        from source: MTLTexture,
        commandBuffer: MTLCommandBuffer,
        pipeline: MTLRenderPipelineState
    ) -> MTLTexture? {
        guard let device else { return nil }
        let destination: MTLTexture
        if let cached = syphonConvertedTexture,
           cached.width == source.width,
           cached.height == source.height {
            destination = cached
        } else {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: source.width,
                height: source.height,
                mipmapped: false
            )
            descriptor.storageMode = .private
            descriptor.usage = [.renderTarget, .shaderRead]
            guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
            syphonConvertedTexture = texture
            destination = texture
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = destination
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return destination
    }

    private func makeOutputBuffer(width: Int, height: Int, colorSpace: OutputColorSpace) -> CVPixelBuffer? {
        let isHDR = colorSpace.isHDR
        let requestedSize = CGSize(width: CGFloat(width), height: CGFloat(height))
        let pixelFormat = isHDR ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA
        if pool == nil || poolSize != requestedSize || poolPixelFormat != pixelFormat {
            let ioSurfaceProperties: [String: Any] = isHDR
                ? [kIOSurfaceContentHeadroom as String: 49.26]
                : [:]
            let pixelBufferAttributes: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: ioSurfaceProperties
            ]
            let poolAttributes = [kCVPixelBufferPoolMinimumBufferCountKey as String: 3]
            var newPool: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(
                kCFAllocatorDefault,
                poolAttributes as CFDictionary,
                pixelBufferAttributes as CFDictionary,
                &newPool
            )
            guard status == kCVReturnSuccess, let newPool else { return nil }
            if let outputPoolFreeBufferObserver {
                NotificationCenter.default.removeObserver(outputPoolFreeBufferObserver)
            }
            pool = newPool
            poolSize = requestedSize
            poolPixelFormat = pixelFormat
            outputBufferAllocationAttributes = [
                kCVPixelBufferPoolAllocationThresholdKey as String: Self.outputPoolAllocationLimit(
                    width: width,
                    height: height,
                    isHDR: isHDR
                )
            ] as CFDictionary
            outputPoolFreeBufferObserver = NotificationCenter.default.addObserver(
                forName: Notification.Name(kCVPixelBufferPoolFreeBufferNotification as String),
                object: newPool,
                queue: nil
            ) { [weak self] _ in
                guard let self else { return }
                self.renderQueue.async { [weak self] in self?.scheduleRender() }
            }
        }

        guard let pool else { return nil }
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
            kCFAllocatorDefault,
            pool,
            outputBufferAllocationAttributes,
            &pixelBuffer
        ) == kCVReturnSuccess else { return nil }
        if colorSpace.requiresWideGamut, let pixelBuffer {
            CVBufferSetAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_P3_D65, .shouldPropagate)
            CVBufferSetAttachment(
                pixelBuffer,
                kCVImageBufferTransferFunctionKey,
                isHDR ? kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ : kCVImageBufferTransferFunction_sRGB,
                .shouldPropagate
            )
            CVBufferSetAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        }
        return pixelBuffer
    }

    private static func outputPoolAllocationLimit(width: Int, height: Int, isHDR: Bool) -> Int {
        let bytesPerPixel = isHDR ? 8 : 4
        let bytesPerFrame = max(width * height * bytesPerPixel, 1)
        let targetPoolBudget = 384 * 1_048_576
        let budgetLimitedCount = targetPoolBudget / bytesPerFrame
        return min(6, max(3, budgetLimitedCount))
    }

    private static func shaderColor(_ color: RGBAColor, colorSpace: OutputColorSpace) -> SIMD4<Float> {
        guard colorSpace.requiresWideGamut else { return SIMD4(color.red, color.green, color.blue, color.alpha) }
        func linear(_ value: Float) -> Float {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let r = linear(color.red)
        let g = linear(color.green)
        let b = linear(color.blue)
        let scale: Float = colorSpace.isHDR ? 0.0203 : 1
        let p3r = (0.82259287 * r + 0.17753395 * g) * scale
        let p3g = (0.03319951 * r + 0.96678350 * g) * scale
        let p3b = (0.01708535 * r + 0.07239572 * g + 0.91030148 * b) * scale
        return SIMD4(p3r, p3g, p3b, color.alpha)
    }

    private static func gradientParameters(_ gradient: BackgroundGradientConfiguration?) -> SIMD4<Float> {
        guard let gradient else { return .zero }
        let angle = Double(gradient.angleDegrees) * .pi / 180
        let x = Float(cos(angle))
        let y = Float(sin(angle))
        return SIMD4(x, y, 0.5 * (abs(x) + abs(y)), 1)
    }

    private func loadBackgroundTexture(_ bookmark: Data, generation: UInt64) {
        guard let device, let media = BackgroundMedia(bookmark: bookmark, device: device) else { return }
        lock.lock()
        guard generation == backgroundLoadGeneration else {
            lock.unlock()
            return
        }
        backgroundMedia = media
        parameters.backgroundTexture = media.staticTexture
        parameters.revision &+= 1
        lock.unlock()
        scheduleRender()
    }

    private func loadSourceFallback(_ bookmark: Data, generation: UInt64) {
        guard let device, let media = BackgroundMedia(bookmark: bookmark, device: device, playsImmediately: false) else { return }
        let applied = lock.withLock {
            guard generation == sourceFallbackGeneration else { return false }
            sourceFallbackMedia = media
            parameters.revision &+= 1
            return true
        }
        if applied { scheduleRender() }
    }

    private func loadPrivacyCover(_ bookmark: Data, target: PrivacyCoverTarget) {
        guard lock.withLock({ parameters.scene.privacyCoverBookmarks?[target] == bookmark }),
              let device, let media = BackgroundMedia(bookmark: bookmark, device: device, playsImmediately: false) else { return }
        let applied = lock.withLock {
            guard parameters.scene.privacyCoverBookmarks?[target] == bookmark else { return false }
            privacyCoverMedia[target] = media
            parameters.revision &+= 1
            return true
        }
        if applied { scheduleRender() }
    }

    private func loadCursorImageTexture(_ bookmark: Data, generation: UInt64) {
        guard let device, let texture = Self.makeImageTexture(bookmark: bookmark, device: device) else { return }
        lock.lock()
        guard generation == cursorImageLoadGeneration else {
            lock.unlock()
            return
        }
        parameters.cursorImageTexture = texture
        parameters.revision &+= 1
        lock.unlock()
        scheduleRender()
    }

    private static func makeFallbackBackgroundTexture(device: MTLDevice) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 1,
            height: 1,
            mipmapped: false
        )
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let pixel: [UInt8] = [0, 0, 0, 255]
        pixel.withUnsafeBytes { bytes in
            texture.replace(
                region: MTLRegionMake2D(0, 0, 1, 1),
                mipmapLevel: 0,
                withBytes: bytes.baseAddress!,
                bytesPerRow: 4
            )
        }
        return texture
    }

    private static func makeFallbackCursorTexture(device: MTLDevice) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: 1,
            height: 1,
            mipmapped: false
        )
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let pixel: [UInt8] = [0, 0, 0, 0]
        pixel.withUnsafeBytes { bytes in
            texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: bytes.baseAddress!, bytesPerRow: 4)
        }
        return texture
    }

    private static func makeImageTexture(bookmark: Data, device: MTLDevice) -> MTLTexture? {
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ),
        let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return try? MTKTextureLoader(device: device).newTexture(cgImage: image, options: [.SRGB: false])
    }
}

// Keeps the user's security-scoped file open while its frames are used. Frame
// selection runs on the render queue, so animated media never blocks capture.
private final class BackgroundMedia {
    struct Frame {
        let texture: MTLTexture
        let lifetime: CVMetalTexture?
        let pixelBuffer: CVPixelBuffer?
    }

    let staticTexture: MTLTexture?
    private let url: URL
    private let hasSecurityScope: Bool
    private let device: MTLDevice
    private let gifSource: CGImageSource?
    private let gifFrameEnds: [TimeInterval]
    private let gifDuration: TimeInterval
    private let videoOutput: AVPlayerItemVideoOutput?
    private let player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var isPlaying = false
    private var lastGIFIndex = 0
    private var lastTexture: MTLTexture?
    private var gifTextures: [Int: MTLTexture] = [:]
    private var gifTextureOrder: [Int] = []
    private var lastVideoTexture: CVMetalTexture?
    private var lastVideoBuffer: CVPixelBuffer?
    private let startedAt = ProcessInfo.processInfo.systemUptime

    var isAnimated: Bool { videoOutput != nil || gifFrameEnds.count > 1 }
    var staticFrame: Frame? { staticTexture.map { Frame(texture: $0, lifetime: nil, pixelBuffer: nil) } }

    init?(bookmark: Data, device: MTLDevice, playsImmediately: Bool = true) {
        var isStale = false
        guard let resolvedURL = try? URL(resolvingBookmarkData: bookmark, options: [],
                                         relativeTo: nil, bookmarkDataIsStale: &isStale) else { return nil }
        url = resolvedURL
        hasSecurityScope = resolvedURL.startAccessingSecurityScopedResource()
        self.device = device

        if UTType(filenameExtension: resolvedURL.pathExtension)?.conforms(to: .movie) == true {
            let item = AVPlayerItem(url: resolvedURL)
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            item.add(output)
            videoOutput = output
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.actionAtItemEnd = .none
            self.player = player
            gifSource = nil
            gifFrameEnds = []
            gifDuration = 0
            staticTexture = nil
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: nil
            ) { [weak player] _ in
                player?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                player?.play()
            }
            if playsImmediately { player.play() }
            isPlaying = playsImmediately
            return
        }

        guard let source = CGImageSourceCreateWithURL(resolvedURL as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard let first = Self.makeTexture(source: source, index: 0, device: device,
                                           maxDimension: count > 1 ? 1920 : 4096) else { return nil }
        staticTexture = first
        lastTexture = first
        gifTextures[0] = first
        gifTextureOrder = [0]
        videoOutput = nil
        player = nil
        if count > 1 {
            gifSource = source
            var frameEnds: [TimeInterval] = []
            var elapsed: TimeInterval = 0
            for index in 0..<count {
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
                let gif = properties?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
                let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? NSNumber)?.doubleValue
                    ?? (gif?[kCGImagePropertyGIFDelayTime as String] as? NSNumber)?.doubleValue
                    ?? 0.1
                elapsed += max(delay, 0.02)
                frameEnds.append(elapsed)
            }
            gifFrameEnds = frameEnds
            gifDuration = elapsed
        } else {
            gifSource = nil
            gifFrameEnds = []
            gifDuration = 0
        }
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        player?.pause()
        if hasSecurityScope { url.stopAccessingSecurityScopedResource() }
    }

    func setPlaying(_ enabled: Bool) {
        guard let player, isPlaying != enabled else { return }
        isPlaying = enabled
        if enabled { player.play() }
        else { player.pause() }
    }

    func currentFrame(textureCache: CVMetalTextureCache) -> Frame? {
        if let output = videoOutput {
            let time = output.itemTime(forHostTime: CACurrentMediaTime())
            if let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
                var textureReference: CVMetalTexture?
                let result = CVMetalTextureCacheCreateTextureFromImage(
                    kCFAllocatorDefault, textureCache, buffer, nil, .bgra8Unorm,
                    CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer), 0,
                    &textureReference
                )
                if result == kCVReturnSuccess, let textureReference,
                   let texture = CVMetalTextureGetTexture(textureReference) {
                    lastVideoBuffer = buffer
                    lastVideoTexture = textureReference
                    return Frame(texture: texture, lifetime: textureReference, pixelBuffer: buffer)
                }
            }
            if let reference = lastVideoTexture, let texture = CVMetalTextureGetTexture(reference) {
                return Frame(texture: texture, lifetime: reference, pixelBuffer: lastVideoBuffer)
            }
            return nil
        }
        guard let source = gifSource, gifDuration > 0 else { return nil }
        let elapsed = (ProcessInfo.processInfo.systemUptime - startedAt)
            .truncatingRemainder(dividingBy: gifDuration)
        let index = gifFrameEnds.firstIndex(where: { elapsed < $0 }) ?? 0
        if index != lastGIFIndex {
            if let texture = gifTextures[index]
                ?? Self.makeTexture(source: source, index: index, device: device, maxDimension: 1920) {
                lastTexture = texture
                lastGIFIndex = index
                gifTextures[index] = texture
                gifTextureOrder.removeAll(where: { $0 == index })
                gifTextureOrder.append(index)
                while gifTextureOrder.count > 8 {
                    gifTextures.removeValue(forKey: gifTextureOrder.removeFirst())
                }
            }
        }
        return lastTexture.map { Frame(texture: $0, lifetime: nil, pixelBuffer: nil) }
    }

    private static func makeTexture(source: CGImageSource, index: Int, device: MTLDevice,
                                    maxDimension: Int) -> MTLTexture? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = image.width
        let height = image.height
        // ImageIO thumbnails can have different byte orders and alpha layouts.
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: data, bytesPerRow: context.bytesPerRow)
        return texture
    }
}

private struct SceneRenderUniforms {
    var aspects: SIMD2<Float>
    var background: SIMD4<Float>
    var backgroundSecondary: SIMD4<Float>
    var backgroundGradient: SIMD4<Float>
    var camera: SIMD4<Float>
    var appearance: SIMD4<Float>
    var windowStyle: SIMD4<Float>
    var modes: SIMD4<UInt32>
    var maskCounts: SIMD4<UInt32>
    var foreground: SIMD4<Float>
    var sourceContent: SIMD4<Float>
    var focusRect: SIMD4<Float>
    var borderColor: SIMD4<Float>
    var safety: SIMD4<UInt32>
    var cursor: SIMD4<Float>
    var cursorColor: SIMD4<Float>
    var click: SIMD4<Float>
    var clickColor: SIMD4<Float>
    var cursorOptions: SIMD4<Float>
    var clickOptions: SIMD4<Float>
    var clickPosition: SIMD4<Float>
    var placement: SIMD4<Float>
    var colorSpace: SIMD4<Float>
    var alwaysBlur: SIMD4<UInt32>
    var placeholder: SIMD4<Float>
    var cover: SIMD2<UInt32>
}

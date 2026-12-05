import CoreMedia
import CoreGraphics
import CoreVideo
import AVFoundation
import Foundation
import QuartzCore
import ScreenCaptureKit
import CoreImage

final class ScreenCaptureController: NSObject, SCStreamOutput, SCStreamDelegate {
    enum State {
        case running(String)
        case stopped
        case failed(String, domain: String, code: Int)
    }

    private let frameBuffer: CapturedFrameBuffer
    private let outputQueue = DispatchQueue(label: "com.screenmotionlab.capture.frames", qos: .userInteractive)
    private let screenFrameQueueDepth = 3
    private let streamLock = NSLock()
    private var activeStreamIdentifier: ObjectIdentifier?
    private var streamGeneration: UInt64 = 0
    private var screenFramesSuppressed = false
    private var staleScreenFramesToDiscard = 0
    private var storedStream: SCStream?
    private var stream: SCStream? {
        get {
            streamLock.lock()
            defer { streamLock.unlock() }
            return storedStream
        }
        set {
            streamLock.lock()
            storedStream = newValue
            streamLock.unlock()
        }
    }
    private var selectedFilter: SCContentFilter?
    private var baseFilter: SCContentFilter?
    private var sourceDisplay: SCDisplay?
    private var activeWindowID: UInt32?
    private var metricWindowStart = CACurrentMediaTime()
    private var metricFrameCount = 0
    private var lastReportedSize = CGSize.zero
    private var captureWidth = 1920
    private var captureHeight = 1080
    private var maximumCaptureDimension = 6144
    private var framesPerSecond = 60
    private var capturesSystemAudio = false
    private var capturesMicrophone = false
    private var microphoneDeviceID: String?
    private var showsCursor = true
    private var outputColorSpace: OutputColorSpace = .sRGB
    private struct CompositeDisplay {
        let frame: CGRect
        var pixelBuffer: CVPixelBuffer?
        var unavailable = false
    }
    private var additionalDisplayStreams: [SCStream] = []
    private var activeAdditionalStreamIdentifiers: Set<ObjectIdentifier> = []
    // Composite state is accessed only on outputQueue.
    private var compositeDisplays: [ObjectIdentifier: CompositeDisplay] = [:]
    private var compositeFrame = CGRect.zero
    private var compositePool: CVPixelBufferPool?
    private let compositeAllocationAttributes = [kCVPixelBufferPoolAllocationThresholdKey as String: 6] as CFDictionary
    private var compositeSize = CGSize.zero
    private var lastCompositePublication: CFTimeInterval = 0
    private lazy var compositeContext = CIContext(options: [
        .cacheIntermediates: false,
        .workingColorSpace: NSNull(),
        .outputColorSpace: NSNull()
    ])

    var onStateChange: ((State, UInt64) -> Void)?
    var onFrame: ((Int, Int, Int) -> Void)?
    var onAudioSample: ((SCStreamOutputType, CMSampleBuffer) -> Void)?

    init(frameBuffer: CapturedFrameBuffer) {
        self.frameBuffer = frameBuffer
        super.init()
    }

    func start(
        filter: SCContentFilter,
        excludeOwnApplication: Bool = true,
        maximumCaptureDimension: Int = 6144,
        framesPerSecond: Int = 60,
        capturesSystemAudio: Bool = false,
        capturesMicrophone: Bool = false,
        microphoneDeviceID: String? = nil,
        showsCursor: Bool = true,
        outputColorSpace: OutputColorSpace = .sRGB,
        capturesAllDisplays: Bool = false,
        preservesSourcePlaceholder: Bool = false
    ) async throws -> SCShareableContent {
        if let stream {
            self.stream = nil
            deactivateStream(stream)
            outputQueue.sync {}
            try? await stream.stopCapture()
        }
        await stopAdditionalDisplayStreams()

        selectedFilter = nil
        baseFilter = nil
        sourceDisplay = nil
        activeWindowID = nil
        let shareableContent = try await WindowCatalogRequest.load(
            timeoutNanoseconds: 5_000_000_000,
            onScreenWindowsOnly: false
        )
        sourceDisplay = matchingDisplay(for: filter.contentRect, in: shareableContent)
        self.framesPerSecond = framesPerSecond
        self.maximumCaptureDimension = Self.clampedCaptureDimension(maximumCaptureDimension)
        self.capturesSystemAudio = capturesSystemAudio
        self.capturesMicrophone = capturesMicrophone
        self.microphoneDeviceID = microphoneDeviceID
        self.showsCursor = showsCursor
        self.outputColorSpace = outputColorSpace
        let safeFilter: SCContentFilter
        do {
            safeFilter = try await excludingApplicationInterface(
                from: filter,
                enabled: excludeOwnApplication,
                content: shareableContent
            )
        } catch {
            sourceDisplay = nil
            throw error
        }
        baseFilter = filter
        selectedFilter = safeFilter
        let sourceSize = captureDimensions(for: safeFilter, maximumDimension: self.maximumCaptureDimension)
        captureWidth = sourceSize.width
        captureHeight = sourceSize.height
        let configuration = makeStreamConfiguration(
            width: captureWidth,
            height: captureHeight,
            framesPerSecond: framesPerSecond,
            capturesSystemAudio: capturesSystemAudio,
            capturesMicrophone: capturesMicrophone,
            microphoneDeviceID: microphoneDeviceID,
            showsCursor: showsCursor
        )

        let newStream = SCStream(filter: safeFilter, configuration: configuration, delegate: self)
        do {
            try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
            try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: outputQueue)
            try newStream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: outputQueue)
            if capturesAllDisplays, filter.style == .display, let primaryDisplay = sourceDisplay,
               shareableContent.displays.count > 1 {
                try prepareAdditionalDisplayStreams(
                    primary: newStream,
                    primaryDisplay: primaryDisplay,
                    content: shareableContent,
                    excludeOwnApplication: excludeOwnApplication
                )
            }
            stream = newStream
            activateStream(newStream)
            frameBuffer.clear(preserveUnavailable: preservesSourcePlaceholder)
            metricWindowStart = CACurrentMediaTime()
            metricFrameCount = 0
            lastReportedSize = .zero
            try await newStream.startCapture()
            for additionalStream in additionalDisplayStreams {
                try await additionalStream.startCapture()
            }
        } catch {
            deactivateStream(newStream)
            if self.stream === newStream { self.stream = nil }
            await stopAdditionalDisplayStreams()
            selectedFilter = nil
            baseFilter = nil
            sourceDisplay = nil
            activeWindowID = nil
            outputQueue.sync {}
            frameBuffer.clear(preserveUnavailable: preservesSourcePlaceholder)
            try? await newStream.stopCapture()
            throw error
        }
        if isCurrentStream(newStream) {
            onStateChange?(
                .running(additionalDisplayStreams.isEmpty
                    ? sourceDescription(for: safeFilter, shareableContent: shareableContent)
                    : "All \(shareableContent.displays.count) monitors"),
                currentStreamGeneration
            )
        }
        return shareableContent
    }

    func stop(hideOutput: Bool = true, preservesSourcePlaceholder: Bool = false) async throws {
        guard let stream else {
            outputQueue.sync {}
            await stopAdditionalDisplayStreams()
            if hideOutput { frameBuffer.clear(preserveUnavailable: preservesSourcePlaceholder) }
            return
        }
        self.stream = nil
        deactivateStream(stream)
        selectedFilter = nil
        baseFilter = nil
        sourceDisplay = nil
        activeWindowID = nil
        outputQueue.sync {}
        await stopAdditionalDisplayStreams()
        if hideOutput { frameBuffer.clear(preserveUnavailable: preservesSourcePlaceholder) }
        try await stream.stopCapture()
        onStateChange?(.stopped, currentStreamGeneration)
    }

    private func prepareAdditionalDisplayStreams(
        primary: SCStream,
        primaryDisplay: SCDisplay,
        content: SCShareableContent,
        excludeOwnApplication: Bool
    ) throws {
        let ownApplication = excludeOwnApplication
            ? content.applications.first(where: { $0.bundleIdentifier == Bundle.main.bundleIdentifier })
            : nil
        var streams: [SCStream] = []
        var displays: [ObjectIdentifier: CompositeDisplay] = [
            ObjectIdentifier(primary): CompositeDisplay(frame: primaryDisplay.frame, pixelBuffer: nil)
        ]
        for display in content.displays where display.displayID != primaryDisplay.displayID {
            let filter = ownApplication.map {
                SCContentFilter(display: display, excludingApplications: [$0], exceptingWindows: [])
            } ?? SCContentFilter(display: display, excludingWindows: [])
            let size = captureDimensions(for: filter)
            let configuration = makeStreamConfiguration(
                width: size.width,
                height: size.height,
                framesPerSecond: framesPerSecond,
                capturesSystemAudio: false,
                capturesMicrophone: false,
                microphoneDeviceID: nil,
                showsCursor: showsCursor
            )
            let additionalStream = SCStream(filter: filter, configuration: configuration, delegate: self)
            try additionalStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: outputQueue)
            streams.append(additionalStream)
            displays[ObjectIdentifier(additionalStream)] = CompositeDisplay(frame: display.frame, pixelBuffer: nil)
        }
        let canvas = content.displays.reduce(CGRect.null) { $0.union($1.frame) }
        guard !canvas.isNull, canvas.width > 0, canvas.height > 0 else { return }
        additionalDisplayStreams = streams
        streamLock.lock()
        activeAdditionalStreamIdentifiers = Set(streams.map(ObjectIdentifier.init))
        streamLock.unlock()
        outputQueue.sync {
            compositeDisplays = displays
            compositeFrame = canvas
            compositePool = nil
            compositeSize = .zero
            lastCompositePublication = 0
        }
    }

    private func stopAdditionalDisplayStreams() async {
        let streams = additionalDisplayStreams
        additionalDisplayStreams = []
        streamLock.withLock {
            activeAdditionalStreamIdentifiers.removeAll()
        }
        outputQueue.sync {
            compositeDisplays.removeAll()
            compositeFrame = .zero
            compositePool = nil
            compositeSize = .zero
            lastCompositePublication = 0
        }
        for stream in streams { try? await stream.stopCapture() }
    }

    func updateOutput(
        framesPerSecond: Int,
        maximumCaptureDimension: Int = 6144,
        capturesSystemAudio: Bool,
        capturesMicrophone: Bool,
        microphoneDeviceID: String?,
        showsCursor: Bool,
        outputColorSpace: OutputColorSpace
    ) async throws {
        guard let stream else { return }
        let nextMaximumDimension = Self.clampedCaptureDimension(maximumCaptureDimension)
        let nextSize = selectedFilter.map { captureDimensions(for: $0, maximumDimension: nextMaximumDimension) }
        let nextWidth = nextSize?.width ?? captureWidth
        let nextHeight = nextSize?.height ?? captureHeight
        try await stream.updateConfiguration(makeStreamConfiguration(
            width: nextWidth,
            height: nextHeight,
            framesPerSecond: framesPerSecond,
            capturesSystemAudio: capturesSystemAudio,
            capturesMicrophone: capturesMicrophone,
            microphoneDeviceID: microphoneDeviceID,
            showsCursor: showsCursor
        ))
        self.maximumCaptureDimension = nextMaximumDimension
        self.captureWidth = nextWidth
        self.captureHeight = nextHeight
        self.framesPerSecond = framesPerSecond
        self.capturesSystemAudio = capturesSystemAudio
        self.capturesMicrophone = capturesMicrophone
        self.microphoneDeviceID = microphoneDeviceID
        self.showsCursor = showsCursor
        self.outputColorSpace = outputColorSpace
    }

    func updateOwnApplicationExclusion(isEnabled: Bool) async throws {
        guard let stream, let baseFilter else { return }
        let filter = try await excludingApplicationInterface(
            from: baseFilter,
            enabled: isEnabled && activeWindowID == nil
        )
        guard beginScreenSourceTransition(for: stream) else { throw CancellationError() }
        do {
            try await stream.updateContentFilter(filter)
            self.selectedFilter = filter
            finishScreenSourceTransition(for: stream)
        } catch {
            finishScreenSourceTransition(for: stream)
            throw error
        }
    }

    func updateSceneCapture(
        windowID: UInt32?,
        excludeOwnApplication: Bool,
        content existingContent: SCShareableContent? = nil
    ) async throws {
        guard let stream, let baseFilter else { return }
        var filter = baseFilter
        if let windowID {
            let content: SCShareableContent
            if let existingContent {
                content = existingContent
            } else {
                content = try await WindowCatalogRequest.load(timeoutNanoseconds: 3_000_000_000)
            }
            guard let window = content.windows.first(where: { $0.windowID == windowID && $0.isOnScreen }) else {
                throw ScreenCaptureError.selectedWindowUnavailable
            }
            filter = SCContentFilter(desktopIndependentWindow: window)
        }
        let safeFilter = try await excludingApplicationInterface(
            from: filter,
            enabled: excludeOwnApplication && windowID == nil
        )
        let previousSize = (captureWidth, captureHeight)
        let nextSize = captureDimensions(for: safeFilter)
        guard beginScreenSourceTransition(for: stream) else { throw CancellationError() }
        do {
            if previousSize.0 != nextSize.width || previousSize.1 != nextSize.height {
                try await stream.updateConfiguration(makeStreamConfiguration(
                    width: nextSize.width,
                    height: nextSize.height,
                    framesPerSecond: framesPerSecond,
                    capturesSystemAudio: capturesSystemAudio,
                    capturesMicrophone: capturesMicrophone,
                    microphoneDeviceID: microphoneDeviceID,
                    showsCursor: showsCursor
                ))
            }
            try await stream.updateContentFilter(safeFilter)
            captureWidth = nextSize.width
            captureHeight = nextSize.height
            selectedFilter = safeFilter
            activeWindowID = windowID
            finishScreenSourceTransition(for: stream)
        } catch {
            if previousSize.0 != nextSize.width || previousSize.1 != nextSize.height {
                try? await stream.updateConfiguration(makeStreamConfiguration(
                    width: previousSize.0,
                    height: previousSize.1,
                    framesPerSecond: framesPerSecond,
                    capturesSystemAudio: capturesSystemAudio,
                    capturesMicrophone: capturesMicrophone,
                    microphoneDeviceID: microphoneDeviceID,
                    showsCursor: showsCursor
                ))
            }
            finishScreenSourceTransition(for: stream)
            throw error
        }
    }

    func switchDisplayCapture(
        to displayID: CGDirectDisplayID,
        excludeOwnApplication: Bool
    ) async throws -> (frame: CGRect, filter: SCContentFilter, shareableContent: SCShareableContent) {
        guard let stream, baseFilter?.style == .display else {
            throw ScreenCaptureError.displaySwitchUnavailable
        }
        let content = try await WindowCatalogRequest.load(
            timeoutNanoseconds: 5_000_000_000,
            onScreenWindowsOnly: false
        )
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureError.displayUnavailable
        }

        let previousDisplay = sourceDisplay
        sourceDisplay = display
        let base = SCContentFilter(display: display, excludingWindows: [])
        let safeFilter: SCContentFilter
        do {
            safeFilter = try await excludingApplicationInterface(
                from: base,
                enabled: excludeOwnApplication,
                content: content
            )
        } catch {
            sourceDisplay = previousDisplay
            throw error
        }

        let previousSize = (captureWidth, captureHeight)
        let nextSize = captureDimensions(for: safeFilter)
        guard beginScreenSourceTransition(for: stream) else {
            sourceDisplay = previousDisplay
            throw CancellationError()
        }
        do {
            if previousSize.0 != nextSize.width || previousSize.1 != nextSize.height {
                try await stream.updateConfiguration(makeStreamConfiguration(
                    width: nextSize.width,
                    height: nextSize.height,
                    framesPerSecond: framesPerSecond,
                    capturesSystemAudio: capturesSystemAudio,
                    capturesMicrophone: capturesMicrophone,
                    microphoneDeviceID: microphoneDeviceID,
                    showsCursor: showsCursor
                ))
            }
            try await stream.updateContentFilter(safeFilter)
            baseFilter = base
            selectedFilter = safeFilter
            activeWindowID = nil
            captureWidth = nextSize.width
            captureHeight = nextSize.height
            finishScreenSourceTransition(for: stream)
            return (display.frame, base, content)
        } catch {
            sourceDisplay = previousDisplay
            if previousSize.0 != nextSize.width || previousSize.1 != nextSize.height {
                try? await stream.updateConfiguration(makeStreamConfiguration(
                    width: previousSize.0,
                    height: previousSize.1,
                    framesPerSecond: framesPerSecond,
                    capturesSystemAudio: capturesSystemAudio,
                    capturesMicrophone: capturesMicrophone,
                    microphoneDeviceID: microphoneDeviceID,
                    showsCursor: showsCursor
                ))
            }
            finishScreenSourceTransition(for: stream)
            throw error
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        let isPrimary = isCurrentStream(stream)
        guard (isPrimary || isActiveAdditionalStream(stream)), sampleBuffer.isValid else { return }
        if outputType == .audio || outputType == .microphone {
            if isPrimary { onAudioSample?(outputType, sampleBuffer) }
            return
        }
        guard outputType == .screen else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]],
           let rawStatus = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: rawStatus),
           status == .blank || status == .suspended || status == .stopped {
            guard let primaryStream = self.stream, canPublishScreenFrames(from: primaryStream) else { return }
            if var display = compositeDisplays[ObjectIdentifier(stream)] {
                if !display.unavailable {
                    display.pixelBuffer = nil
                    display.unavailable = true
                    compositeDisplays[ObjectIdentifier(stream)] = display
                    publishCompositeFrame(presentationTime: CMClockGetTime(CMClockGetHostTimeClock()), force: true)
                }
            } else if isPrimary {
                frameBuffer.clear(sourceUnavailable: true)
            }
            return
        }
        guard let pixelBuffer = sampleBuffer.imageBuffer,
              let metadata = frameMetadata(for: sampleBuffer) else { return }

        if var compositeDisplay = compositeDisplays[ObjectIdentifier(stream)] {
            compositeDisplay.pixelBuffer = pixelBuffer
            compositeDisplay.unavailable = false
            compositeDisplays[ObjectIdentifier(stream)] = compositeDisplay
            guard let primaryStream = self.stream,
                  canPublishScreenFrames(from: primaryStream) else { return }
            publishCompositeFrame(presentationTime: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            return
        }
        guard isPrimary, canPublishScreenFrames(from: stream) else { return }

        frameBuffer.publish(
            pixelBuffer,
            presentationTime: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
            metadata: metadata
        )
        reportFrameSizeAndRate(pixelBuffer)
    }

    private func reportFrameSizeAndRate(_ pixelBuffer: CVPixelBuffer) {
        metricFrameCount += 1
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let now = CACurrentMediaTime()
        let sizeChanged = lastReportedSize != CGSize(width: width, height: height)
        let elapsed = now - metricWindowStart
        if sizeChanged {
            onFrame?(width, height, 0)
            metricFrameCount = 0
            metricWindowStart = now
            lastReportedSize = CGSize(width: width, height: height)
        } else if elapsed >= 1 {
            let measuredRate = Int((Double(metricFrameCount) / elapsed).rounded())
            onFrame?(width, height, measuredRate)
            metricFrameCount = 0
            metricWindowStart = now
        }
    }

    private func publishCompositeFrame(presentationTime: CMTime, force: Bool = false) {
        guard !compositeDisplays.isEmpty,
              !compositeFrame.isNull,
              compositeDisplays.values.allSatisfy({ $0.pixelBuffer != nil || $0.unavailable }) else { return }
        let now = CACurrentMediaTime()
        guard force || now - lastCompositePublication >= 1.0 / Double(max(framesPerSecond, 1)) else { return }
        lastCompositePublication = now

        let canvasScale = min(
            CGFloat(maximumCaptureDimension) / max(compositeFrame.width, compositeFrame.height),
            2
        )
        let width = max(2, Int((compositeFrame.width * canvasScale).rounded(.down)) & ~1)
        let height = max(2, Int((compositeFrame.height * canvasScale).rounded(.down)) & ~1)
        let targetSize = CGSize(width: width, height: height)
        if compositePool == nil || compositeSize != targetSize {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: outputColorSpace.isHDR
                    ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
            ]
            var pool: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess,
                  let pool else { return }
            compositePool = pool
            compositeSize = targetSize
        }
        guard let compositePool else { return }
        var outputBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
            kCFAllocatorDefault, compositePool, compositeAllocationAttributes, &outputBuffer
        ) == kCVReturnSuccess,
              let outputBuffer else { return }

        let canvasBounds = CGRect(origin: .zero, size: targetSize)
        var canvas = CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0))
            .cropped(to: canvasBounds)
        var unavailableDisplays: [SIMD4<Float>] = []
        for display in compositeDisplays.values.sorted(by: { $0.frame.minX < $1.frame.minX }) {
            let destination = CGRect(
                x: (display.frame.minX - compositeFrame.minX) * canvasScale,
                y: (compositeFrame.maxY - display.frame.maxY) * canvasScale,
                width: display.frame.width * canvasScale,
                height: display.frame.height * canvasScale
            )
            guard let source = display.pixelBuffer else {
                unavailableDisplays.append(SIMD4(
                    Float(destination.minX / targetSize.width),
                    Float(1 - destination.maxY / targetSize.height),
                    Float(destination.width / targetSize.width),
                    Float(destination.height / targetSize.height)
                ))
                continue
            }
            let image = CIImage(cvPixelBuffer: source)
                .transformed(by: CGAffineTransform(
                    scaleX: destination.width / CGFloat(CVPixelBufferGetWidth(source)),
                    y: destination.height / CGFloat(CVPixelBufferGetHeight(source))
                ))
                .transformed(by: CGAffineTransform(translationX: destination.minX, y: destination.minY))
            canvas = image.composited(over: canvas)
        }
        compositeContext.render(canvas, to: outputBuffer, bounds: canvasBounds, colorSpace: nil)
        let metadata = unavailableDisplays.isEmpty ? nil : CapturedFrameMetadata(
            contentRect: canvasBounds, contentScale: 1, scaleFactor: 1, screenRect: nil,
            unavailableDisplays: unavailableDisplays
        )
        frameBuffer.publish(outputBuffer, presentationTime: presentationTime, metadata: metadata)
        reportFrameSizeAndRate(outputBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        if isActiveAdditionalStream(stream) {
            let failedGeneration = currentStreamGeneration
            let nsError = error as NSError
            outputQueue.async { [weak self] in
                guard let self, self.isActiveAdditionalStream(stream) else { return }
                if let primary = self.stream, self.canPublishScreenFrames(from: primary),
                   var display = self.compositeDisplays[ObjectIdentifier(stream)] {
                    display.pixelBuffer = nil
                    display.unavailable = true
                    self.compositeDisplays[ObjectIdentifier(stream)] = display
                    self.publishCompositeFrame(presentationTime: CMClockGetTime(CMClockGetHostTimeClock()), force: true)
                } else {
                    self.frameBuffer.clear(sourceUnavailable: true)
                    self.onStateChange?(
                        .failed("A display stopped capturing: \(error.localizedDescription)", domain: nsError.domain, code: nsError.code),
                        failedGeneration
                    )
                }
            }
            return
        }
        guard deactivateStream(stream) else { return }
        if self.stream === stream { self.stream = nil }
        let failedGeneration = currentStreamGeneration
        let nsError = error as NSError
        outputQueue.async { [weak self] in
            guard let self, self.isInactiveStream(at: failedGeneration) else { return }
            self.frameBuffer.clear(sourceUnavailable: true)
            self.onStateChange?(
                .failed(error.localizedDescription, domain: nsError.domain, code: nsError.code),
                failedGeneration
            )
        }
    }

    private func activateStream(_ stream: SCStream) {
        streamLock.lock()
        streamGeneration &+= 1
        activeStreamIdentifier = ObjectIdentifier(stream)
        screenFramesSuppressed = false
        staleScreenFramesToDiscard = 0
        streamLock.unlock()
    }

    private func beginScreenSourceTransition(for stream: SCStream) -> Bool {
        streamLock.lock()
        guard activeStreamIdentifier == ObjectIdentifier(stream) else {
            streamLock.unlock()
            return false
        }
        screenFramesSuppressed = true
        streamLock.unlock()
        return true
    }

    private func finishScreenSourceTransition(for stream: SCStream) {
        outputQueue.sync {
            metricWindowStart = CACurrentMediaTime()
            metricFrameCount = 0
            lastReportedSize = .zero
        }
        streamLock.lock()
        if activeStreamIdentifier == ObjectIdentifier(stream) {
            staleScreenFramesToDiscard = screenFrameQueueDepth
            screenFramesSuppressed = false
        }
        streamLock.unlock()
    }

    private func canPublishScreenFrames(from stream: SCStream) -> Bool {
        streamLock.lock()
        defer { streamLock.unlock() }
        guard activeStreamIdentifier == ObjectIdentifier(stream), !screenFramesSuppressed else { return false }
        guard staleScreenFramesToDiscard > 0 else { return true }
        staleScreenFramesToDiscard -= 1
        return false
    }

    private func isCurrentStream(_ stream: SCStream) -> Bool {
        streamLock.lock()
        defer { streamLock.unlock() }
        return activeStreamIdentifier == ObjectIdentifier(stream)
    }

    private func isActiveAdditionalStream(_ stream: SCStream) -> Bool {
        streamLock.lock()
        defer { streamLock.unlock() }
        return activeAdditionalStreamIdentifiers.contains(ObjectIdentifier(stream))
    }

    @discardableResult
    private func deactivateStream(_ stream: SCStream) -> Bool {
        streamLock.lock()
        defer { streamLock.unlock() }
        guard activeStreamIdentifier == ObjectIdentifier(stream) else { return false }
        activeStreamIdentifier = nil
        screenFramesSuppressed = false
        staleScreenFramesToDiscard = 0
        streamGeneration &+= 1
        return true
    }

    var currentStreamGeneration: UInt64 {
        streamLock.lock()
        defer { streamLock.unlock() }
        return streamGeneration
    }

    private func isInactiveStream(at generation: UInt64) -> Bool {
        streamLock.lock()
        defer { streamLock.unlock() }
        return activeStreamIdentifier == nil && streamGeneration == generation
    }

    private func frameMetadata(for sampleBuffer: CMSampleBuffer) -> CapturedFrameMetadata? {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let frameAttachments = attachments.first,
              let rawStatus = frameAttachments[.status] as? Int,
              let status = SCFrameStatus(rawValue: rawStatus),
              status == .complete,
              let contentRect = frameRect(for: .contentRect, in: frameAttachments),
              let contentScale = frameAttachments[.contentScale] as? CGFloat,
              let scaleFactor = frameAttachments[.scaleFactor] as? CGFloat,
              contentRect.width.isFinite, contentRect.height.isFinite,
              contentRect.width > 0, contentRect.height > 0,
              contentScale.isFinite, contentScale > 0,
              scaleFactor.isFinite, scaleFactor > 0 else { return nil }
        let screenRect: CGRect? = {
            guard let rect = frameRect(for: .screenRect, in: frameAttachments),
                  rect.width.isFinite, rect.height.isFinite,
                  rect.width > 0, rect.height > 0 else { return nil }
            return rect
        }()
        return CapturedFrameMetadata(
            contentRect: contentRect,
            contentScale: contentScale,
            scaleFactor: scaleFactor,
            screenRect: screenRect
        )
    }

    private func frameRect(
        for key: SCStreamFrameInfo,
        in attachments: [SCStreamFrameInfo: Any]
    ) -> CGRect? {
        guard let dictionary = attachments[key] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: dictionary as CFDictionary)
    }

    private func makeStreamConfiguration(
        width: Int,
        height: Int,
        framesPerSecond: Int,
        capturesSystemAudio: Bool,
        capturesMicrophone: Bool,
        microphoneDeviceID: String?,
        showsCursor: Bool
    ) -> SCStreamConfiguration {
        let configuration: SCStreamConfiguration
        if outputColorSpace.isHDR {
            configuration = SCStreamConfiguration(preset: .captureHDRStreamCanonicalDisplay)
        } else {
            configuration = SCStreamConfiguration()
        }
        configuration.width = width
        configuration.height = height
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(framesPerSecond))
        configuration.queueDepth = screenFrameQueueDepth
        configuration.showsCursor = showsCursor
        configuration.capturesAudio = capturesSystemAudio
        configuration.excludesCurrentProcessAudio = true
        configuration.captureMicrophone = capturesMicrophone
        configuration.microphoneCaptureDeviceID = microphoneDeviceID
        configuration.sampleRate = 48_000
        configuration.channelCount = 2
        if outputColorSpace.isHDR {
            configuration.pixelFormat = kCVPixelFormatType_64RGBAHalf
        } else {
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
        }
        return configuration
    }

    private func captureDimensions(for filter: SCContentFilter, maximumDimension: Int? = nil) -> (width: Int, height: Int) {
        let rect = filter.contentRect
        let scale = CGFloat(max(filter.pointPixelScale, 1))
        let aspect = rect.width > 0 && rect.height > 0 ? rect.width / rect.height : 16.0 / 9.0
        var width = rect.width * scale
        var height = rect.height * scale
        if rect.width <= 0 || rect.height <= 0 {
            width = 1920
            height = 1080
        }
        let maximumCaptureDimension = CGFloat(Self.clampedCaptureDimension(maximumDimension ?? self.maximumCaptureDimension))
        let scaleToFit = min(1, maximumCaptureDimension / max(width, height))
        width *= scaleToFit
        height *= scaleToFit
        if width < 640 {
            width = 640
            height = width / aspect
        }
        if height < 360 {
            height = 360
            width = height * aspect
        }
        if width > maximumCaptureDimension {
            width = maximumCaptureDimension
            height = width / aspect
        }
        if height > maximumCaptureDimension {
            height = maximumCaptureDimension
            width = height * aspect
        }
        var pixelWidth = Int(width.rounded())
        var pixelHeight = Int(height.rounded())
        if pixelWidth % 2 != 0 { pixelWidth -= 1 }
        if pixelHeight % 2 != 0 { pixelHeight -= 1 }
        return (max(pixelWidth, 640), max(pixelHeight, 360))
    }

    private static func clampedCaptureDimension(_ value: Int) -> Int {
        min(max(value, 1920), 6144)
    }

    private func sourceDescription(for filter: SCContentFilter, shareableContent: SCShareableContent) -> String {
        switch filter.style {
        case .window:
            return shareableContent.windows.first(where: { $0.frame == filter.contentRect })?.title ?? "Selected window"
        case .application:
            let matchingWindows = shareableContent.windows.filter { $0.frame.intersects(filter.contentRect) }
            let bundleIDs = Set(matchingWindows.compactMap { $0.owningApplication?.bundleIdentifier })
            if bundleIDs.count == 1,
               let app = shareableContent.applications.first(where: { bundleIDs.contains($0.bundleIdentifier) }) {
                return app.applicationName
            }
            return "Selected application"
        case .display:
            guard let display = matchingDisplay(for: filter.contentRect, in: shareableContent) else { return "Selected display" }
            return display.displayID == CGMainDisplayID() ? "Main display" : "Selected display"
        case .none:
            return "Selected source"
        @unknown default:
            return "Selected source"
        }
    }

    private func excludingApplicationInterface(
        from filter: SCContentFilter,
        enabled: Bool,
        content existingContent: SCShareableContent? = nil
    ) async throws -> SCContentFilter {
        guard enabled, filter.style == .display,
              let display = sourceDisplay,
              let bundleIdentifier = Bundle.main.bundleIdentifier else { return filter }

        let content: SCShareableContent
        if let existingContent {
            content = existingContent
        } else {
            content = try await WindowCatalogRequest.load(
                timeoutNanoseconds: 5_000_000_000,
                onScreenWindowsOnly: false
            )
        }
        guard let ownApplication = content.applications.first(where: { $0.bundleIdentifier == bundleIdentifier }) else {
            return filter
        }
        return SCContentFilter(display: display, excludingApplications: [ownApplication], exceptingWindows: [])
    }

    private func matchingDisplay(for rect: CGRect, in content: SCShareableContent) -> SCDisplay? {
        let tolerance: CGFloat = 1
        return content.displays.first { display in
            abs(display.frame.minX - rect.minX) <= tolerance
                && abs(display.frame.minY - rect.minY) <= tolerance
                && abs(display.frame.width - rect.width) <= tolerance
                && abs(display.frame.height - rect.height) <= tolerance
        }
    }
}

enum ScreenCaptureError: LocalizedError {
    case selectedWindowUnavailable
    case displaySwitchUnavailable
    case displayUnavailable

    var errorDescription: String? {
        switch self {
        case .selectedWindowUnavailable:
            "The selected window is no longer available. Choose a visible window and try again."
        case .displaySwitchUnavailable:
            "Automatic monitor switching is available only when the capture source is a display."
        case .displayUnavailable:
            "The target display is no longer connected. Keep the current capture and choose another display."
        }
    }
}

import CoreGraphics
import CoreVideo
import Metal
import MetalKit
import QuartzCore
import SwiftUI

struct MetalPreviewView: NSViewRepresentable {
    let frameBuffer: CapturedFrameBuffer
    let colorSpace: OutputColorSpace
    let maximumFrameRate: Int
    let quality: PreviewQuality

    func makeCoordinator() -> Coordinator {
        Coordinator(frameBuffer: frameBuffer, maximumFrameRate: maximumFrameRate, quality: quality)
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = colorSpace.isHDR ? .rgba16Float : .bgra8Unorm
        view.colorspace = CGColorSpace(name: colorSpace.isHDR
            ? CGColorSpace.displayP3_PQ
            : (colorSpace.requiresWideGamut ? CGColorSpace.displayP3 : CGColorSpace.sRGB))
        view.framebufferOnly = true
        view.clearColor = MTLClearColor(red: 0.035, green: 0.043, blue: 0.059, alpha: 1)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.wantsLayer = true
        view.layer?.wantsExtendedDynamicRangeContent = colorSpace.isHDR
        view.delegate = context.coordinator
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        nsView.colorPixelFormat = colorSpace.isHDR ? .rgba16Float : .bgra8Unorm
        nsView.colorspace = CGColorSpace(name: colorSpace.isHDR
            ? CGColorSpace.displayP3_PQ
            : (colorSpace.requiresWideGamut ? CGColorSpace.displayP3 : CGColorSpace.sRGB))
        nsView.layer?.wantsExtendedDynamicRangeContent = colorSpace.isHDR
        context.coordinator.updatePreferences(maximumFrameRate: maximumFrameRate, quality: quality)
        nsView.needsDisplay = true
    }

    static func dismantleNSView(_ nsView: MTKView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        private let frameBuffer: CapturedFrameBuffer
        private var commandQueue: MTLCommandQueue?
        private var textureCache: CVMetalTextureCache?
        private var pipelines: [MTLPixelFormat: MTLRenderPipelineState]
        private weak var view: MTKView?
        private var frameObserverID: UUID?
        private let notificationLock = NSLock()
        private var notificationPending = false
        private var lastDrawScheduledTime: CFTimeInterval = 0
        private var maximumFrameRate: Int
        private var quality: PreviewQuality

        init(frameBuffer: CapturedFrameBuffer, maximumFrameRate: Int, quality: PreviewQuality) {
            self.frameBuffer = frameBuffer
            self.maximumFrameRate = maximumFrameRate
            self.quality = quality
            let device = MTLCreateSystemDefaultDevice()
            commandQueue = device?.makeCommandQueue()

            var cache: CVMetalTextureCache?
            if let device {
                _ = CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
            }
            textureCache = cache

            var pipelineStates: [MTLPixelFormat: MTLRenderPipelineState] = [:]
            if let device,
               let library = device.makeDefaultLibrary(),
               let vertex = library.makeFunction(name: "previewVertex"),
               let fragment = library.makeFunction(name: "presentFragment") {
                for pixelFormat in [MTLPixelFormat.bgra8Unorm, .rgba16Float] {
                    let descriptor = MTLRenderPipelineDescriptor()
                    descriptor.vertexFunction = vertex
                    descriptor.fragmentFunction = fragment
                    descriptor.colorAttachments[0].pixelFormat = pixelFormat
                    if let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) {
                        pipelineStates[pixelFormat] = pipeline
                    }
                }
            }
            pipelines = pipelineStates
            super.init()
        }

        func attach(to view: MTKView) {
            self.view = view
            frameObserverID = frameBuffer.addFrameObserver { [weak self] snapshot in
                self?.scheduleDraw(immediate: snapshot.pixelBuffer == nil)
            }
        }

        func updatePreferences(maximumFrameRate: Int, quality: PreviewQuality) {
            notificationLock.lock()
            self.maximumFrameRate = min(max(maximumFrameRate, 1), 120)
            self.quality = quality
            notificationLock.unlock()
        }

        func detach() {
            if let frameObserverID { frameBuffer.removeFrameObserver(frameObserverID) }
            frameObserverID = nil
            notificationLock.lock()
            view?.isPaused = true
            view?.delegate = nil
            view = nil
            commandQueue = nil
            textureCache = nil
            pipelines.removeAll(keepingCapacity: false)
            notificationLock.unlock()
        }

        private func scheduleDraw(immediate: Bool) {
            notificationLock.lock()
            let now = CACurrentMediaTime()
            let frameInterval = 1.0 / Double(max(maximumFrameRate, 1))
            guard !notificationPending,
                  immediate || now - lastDrawScheduledTime >= frameInterval else {
                notificationLock.unlock()
                return
            }
            notificationPending = true
            lastDrawScheduledTime = now
            notificationLock.unlock()

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.view?.needsDisplay = true
                self.notificationLock.lock()
                self.notificationPending = false
                self.notificationLock.unlock()
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            view.needsDisplay = true
        }

        func draw(in view: MTKView) {
            let snapshot = frameBuffer.latest
            notificationLock.lock()
            let selectedQuality = quality
            let commandQueue = self.commandQueue
            let textureCache = self.textureCache
            let pipeline = pipelines[view.colorPixelFormat]
            notificationLock.unlock()
            guard let pass = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let commandQueue,
                  let textureCache,
                  let commandBuffer = commandQueue.makeCommandBuffer() else { return }

            var cvTexture: CVMetalTexture?
            var sourceTexture: MTLTexture?
            if let pixelBuffer = snapshot.pixelBuffer,
               let pipeline {
                let width = CVPixelBufferGetWidth(pixelBuffer)
                let height = CVPixelBufferGetHeight(pixelBuffer)
                let result = CVMetalTextureCacheCreateTextureFromImage(
                    kCFAllocatorDefault,
                    textureCache,
                    pixelBuffer,
                    nil,
                    CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_64RGBAHalf ? .rgba16Float : .bgra8Unorm,
                    width,
                    height,
                    0,
                    &cvTexture
                )
                if result == kCVReturnSuccess, let cvTexture {
                    sourceTexture = CVMetalTextureGetTexture(cvTexture)
                }

                if let sourceTexture,
                   let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
                    var aspects = SIMD4<Float>(
                        Float(view.drawableSize.width / max(view.drawableSize.height, 1)),
                        Float(width) / Float(max(height, 1)),
                        selectedQuality.shaderValue,
                        0
                    )
                    encoder.setRenderPipelineState(pipeline)
                    encoder.setFragmentTexture(sourceTexture, index: 0)
                    encoder.setFragmentBytes(&aspects, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                    encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    encoder.endEncoding()
                } else {
                    clear(pass, in: commandBuffer, color: view.clearColor)
                }
            } else {
                clear(pass, in: commandBuffer, color: view.clearColor)
            }
            commandBuffer.addCompletedHandler { _ in
                _ = cvTexture
                _ = commandQueue
                _ = textureCache
                _ = pipeline
            }
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }

        private func clear(_ pass: MTLRenderPassDescriptor, in commandBuffer: MTLCommandBuffer, color: MTLClearColor) {
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = color
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.endEncoding()
        }
    }
}

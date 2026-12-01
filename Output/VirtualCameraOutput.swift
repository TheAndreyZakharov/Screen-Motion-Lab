import CoreMedia
import CoreMediaIO
import CoreVideo
import CoreImage
import Darwin
import Foundation
import Metal

private func virtualCameraQueueAltered(_ streamID: CMIOStreamID, _ token: UnsafeMutableRawPointer?, _ refCon: UnsafeMutableRawPointer?) {
    guard let token else { return }
    Unmanaged<CMSampleBuffer>.fromOpaque(token).release()
}

final class VirtualCameraOutput {
    private let lock = NSLock()
    private let publishQueue = DispatchQueue(label: "com.screenmotionlab.virtual-camera", qos: .userInteractive)
    private let outputWidth = 1920
    private let outputHeight = 1080
    private let imageContext: CIContext
    private let outputPool: CVPixelBufferPool?
    private let outputPoolAllocationAttributes: CFDictionary = [
        kCVPixelBufferPoolAllocationThresholdKey as String: 5
    ] as CFDictionary
    private let blackPixelBuffer: CVPixelBuffer?
    private let cameraFormatDescription: CMVideoFormatDescription?
    private var deviceID: CMIODeviceID = UInt32(kCMIODeviceUnknown)
    private var inputStreamID: CMIOStreamID = UInt32(kCMIOObjectUnknown)
    private var frameQueue: CMSimpleQueue?
    private var frameTimer: DispatchSourceTimer?
    private var targetFrameRate = 60
    private var isRunning = false
    private var outputGeneration: UInt64 = 0
    private var pendingSnapshot: FrameSnapshot?
    private var publishWorkerScheduled = false
    private var cachedGeneration: UInt64?
    private var cachedCameraPixelBuffer: CVPixelBuffer?

    var onRuntimeFailure: ((Error) -> Void)?

    init() {
        if let device = MTLCreateSystemDefaultDevice() {
            imageContext = CIContext(mtlDevice: device)
        } else {
            imageContext = CIContext(options: [.useSoftwareRenderer: false])
        }
        let poolAttributes: [String: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey as String: 3
        ]
        let pixelBufferAttributes: [String: Any] = [
            kCVPixelBufferWidthKey as String: outputWidth,
            kCVPixelBufferHeightKey as String: outputHeight,
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var pool: CVPixelBufferPool?
        _ = CVPixelBufferPoolCreate(kCFAllocatorDefault, poolAttributes as CFDictionary, pixelBufferAttributes as CFDictionary, &pool)
        outputPool = pool
        let blackFrame = Self.makeBlackPixelBuffer(width: outputWidth, height: outputHeight)
        blackPixelBuffer = blackFrame
        cameraFormatDescription = blackFrame.flatMap(Self.makeFormatDescription(for:))
    }

    var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isRunning
    }

    static var isDeviceAvailable: Bool {
        (try? findInputEndpoint()) != nil
    }

    func start(frameSource: CapturedFrameBuffer, framesPerSecond: Int) throws {
        lock.lock()
        if isRunning {
            lock.unlock()
            setFrameRate(framesPerSecond)
            return
        }
        lock.unlock()

        guard outputPool != nil, blackPixelBuffer != nil, cameraFormatDescription != nil else {
            throw VirtualCameraOutputError.endpointUnavailable("The virtual camera could not allocate its bounded frame pool, format description and safe frame.")
        }

        let endpoint = try Self.findInputEndpoint()
        var unmanagedQueue: Unmanaged<CMSimpleQueue>?
        let queueStatus = CMIOStreamCopyBufferQueue(endpoint.streamID, virtualCameraQueueAltered, nil, &unmanagedQueue)
        guard queueStatus == noErr, let unmanagedQueue else {
            throw VirtualCameraOutputError.endpointUnavailable("Could not create the camera frame queue (\(queueStatus)).")
        }
        let queue = unmanagedQueue.takeRetainedValue()
        let startStatus = CMIODeviceStartStream(endpoint.deviceID, endpoint.streamID)
        guard startStatus == noErr else {
            _ = CMIODeviceStopStream(endpoint.deviceID, endpoint.streamID)
            _ = CMIOStreamCopyBufferQueue(endpoint.streamID, nil, nil, nil)
            throw VirtualCameraOutputError.endpointUnavailable("Could not start the camera frame input (\(startStatus)).")
        }

        lock.lock()
        deviceID = endpoint.deviceID
        inputStreamID = endpoint.streamID
        frameQueue = queue
        targetFrameRate = min(max(framesPerSecond, 1), 60)
        isRunning = true
        outputGeneration &+= 1
        pendingSnapshot = nil
        lock.unlock()

        let timer = DispatchSource.makeTimerSource(queue: publishQueue)
        timer.schedule(
            deadline: .now(),
            repeating: .nanoseconds(1_000_000_000 / min(max(framesPerSecond, 1), 60)),
            leeway: .milliseconds(1)
        )
        timer.setEventHandler { [weak self, weak frameSource] in
            guard let self, let frameSource else { return }
            self.publish(frameSource.latest)
        }
        lock.lock()
        if isRunning {
            frameTimer = timer
            timer.resume()
            lock.unlock()
        } else {
            lock.unlock()
            timer.resume()
            timer.cancel()
        }
    }

    func setFrameRate(_ framesPerSecond: Int) {
        lock.lock()
        targetFrameRate = min(max(framesPerSecond, 1), 60)
        let timer = frameTimer
        let frameRate = targetFrameRate
        lock.unlock()
        timer?.schedule(
            deadline: .now(),
            repeating: .nanoseconds(1_000_000_000 / frameRate),
            leeway: .milliseconds(1)
        )
    }

    func stop() {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        let activeDeviceID = deviceID
        let activeStreamID = inputStreamID
        let activeQueue = frameQueue
        let activeTimer = frameTimer
        frameQueue = nil
        frameTimer = nil
        deviceID = UInt32(kCMIODeviceUnknown)
        inputStreamID = UInt32(kCMIOObjectUnknown)
        isRunning = false
        outputGeneration &+= 1
        pendingSnapshot = nil
        lock.unlock()
        clearCachedFrameAsynchronously()
        activeTimer?.cancel()
        _ = CMIODeviceStopStream(activeDeviceID, activeStreamID)
        if let activeQueue {
            while let token = CMSimpleQueueDequeue(activeQueue) {
                Unmanaged<CMSampleBuffer>.fromOpaque(UnsafeMutableRawPointer(mutating: token)).release()
            }
            _ = CMIOStreamCopyBufferQueue(activeStreamID, nil, nil, nil)
        }
    }

    private func fail(_ error: VirtualCameraOutputError) {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        let activeDeviceID = deviceID
        let activeStreamID = inputStreamID
        let activeQueue = frameQueue
        let activeTimer = frameTimer
        frameQueue = nil
        frameTimer = nil
        deviceID = UInt32(kCMIODeviceUnknown)
        inputStreamID = UInt32(kCMIOObjectUnknown)
        isRunning = false
        outputGeneration &+= 1
        pendingSnapshot = nil
        lock.unlock()

        clearCachedFrameAsynchronously()
        activeTimer?.cancel()
        _ = CMIODeviceStopStream(activeDeviceID, activeStreamID)
        if let activeQueue {
            while let token = CMSimpleQueueDequeue(activeQueue) {
                Unmanaged<CMSampleBuffer>.fromOpaque(UnsafeMutableRawPointer(mutating: token)).release()
            }
            _ = CMIOStreamCopyBufferQueue(activeStreamID, nil, nil, nil)
        }
        onRuntimeFailure?(error)
    }

    func publish(_ snapshot: FrameSnapshot) {
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return
        }
        pendingSnapshot = snapshot
        guard !publishWorkerScheduled else {
            lock.unlock()
            return
        }
        publishWorkerScheduled = true
        lock.unlock()

        publishQueue.async { [weak self] in
            self?.drainLatestFrames()
        }
    }

    func handleMemoryPressure() {
        publishQueue.async { [weak self] in
            guard let self else { return }
            self.imageContext.clearCaches()
            if let outputPool = self.outputPool {
                CVPixelBufferPoolFlush(outputPool, .excessBuffers)
            }
            self.cachedGeneration = nil
            self.cachedCameraPixelBuffer = nil
        }
    }

    private func clearCachedFrameAsynchronously() {
        publishQueue.async { [weak self] in
            self?.cachedGeneration = nil
            self?.cachedCameraPixelBuffer = nil
        }
    }

    private func drainLatestFrames() {
        while true {
            lock.lock()
            guard isRunning, let queue = frameQueue else {
                pendingSnapshot = nil
                publishWorkerScheduled = false
                cachedGeneration = nil
                cachedCameraPixelBuffer = nil
                lock.unlock()
                return
            }
            guard let snapshot = pendingSnapshot else {
                publishWorkerScheduled = false
                lock.unlock()
                return
            }
            let generation = outputGeneration
            pendingSnapshot = nil
            lock.unlock()

            guard enqueue(snapshot, to: queue, generation: generation) else { continue }
        }
    }

    private func enqueue(_ snapshot: FrameSnapshot, to queue: CMSimpleQueue, generation: UInt64) -> Bool {

        let reusedFrame = cachedGeneration == snapshot.generation
        if !reusedFrame, snapshot.pixelBuffer == nil {
            imageContext.clearCaches()
            if let outputPool {
                CVPixelBufferPoolFlush(outputPool, .excessBuffers)
            }
        }
        let pixelBuffer: CVPixelBuffer
        if reusedFrame, let cachedCameraPixelBuffer {
            pixelBuffer = cachedCameraPixelBuffer
        } else {
            if let source = snapshot.pixelBuffer {
                guard let scaled = makeCameraBuffer(from: source) else { return true }
                pixelBuffer = scaled
            } else {
                guard let blackFrame = blackPixelBuffer else {
                    fail(.frameProcessingFailed("Could not allocate the virtual camera privacy frame."))
                    return false
                }
                pixelBuffer = blackFrame
            }
            cachedGeneration = snapshot.generation
            cachedCameraPixelBuffer = pixelBuffer
        }
        guard let formatDescription = cameraFormatDescription else {
            fail(.frameProcessingFailed("Could not describe the virtual camera video frame."))
            return false
        }

        lock.lock()
        let frameRate = targetFrameRate
        lock.unlock()
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: CMTimeScale(frameRate)),
            presentationTimeStamp: !reusedFrame && snapshot.presentationTime.isValid
                ? snapshot.presentationTime
                : CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: formatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sampleBuffer else {
            fail(.frameProcessingFailed("Could not create a sample buffer for the virtual camera (\(status))."))
            return false
        }

        lock.lock()
        guard isRunning, outputGeneration == generation else {
            lock.unlock()
            return true
        }
        let limit = max(CMSimpleQueueGetCapacity(queue) - 1, 1)
        while CMSimpleQueueGetCount(queue) >= limit {
            guard let token = CMSimpleQueueDequeue(queue) else { break }
            Unmanaged<CMSampleBuffer>.fromOpaque(UnsafeMutableRawPointer(mutating: token)).release()
        }
        let retainedToken = Unmanaged.passRetained(sampleBuffer).toOpaque()
        if CMSimpleQueueEnqueue(queue, element: retainedToken) != noErr {
            Unmanaged<CMSampleBuffer>.fromOpaque(retainedToken).release()
            lock.unlock()
            fail(.frameProcessingFailed("Could not enqueue a frame for the virtual camera."))
            return false
        }
        lock.unlock()
        return true
    }

    private func makeCameraBuffer(from source: CVPixelBuffer) -> CVPixelBuffer? {
        guard let destination = makePoolBuffer() else { return nil }
        let target = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        var sourceImage = CIImage(cvPixelBuffer: source)
        if CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_64RGBAHalf,
           let toneMap = CIFilter(name: "CIToneMapHeadroom") {
            toneMap.setValue(sourceImage, forKey: kCIInputImageKey)
            toneMap.setValue(max(sourceImage.contentHeadroom, 1), forKey: "inputSourceHeadroom")
            toneMap.setValue(1, forKey: "inputTargetHeadroom")
            sourceImage = toneMap.outputImage ?? sourceImage
        }
        let scale = min(target.width / sourceImage.extent.width, target.height / sourceImage.extent.height)
        let scaledImage = sourceImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let centeredImage = scaledImage.transformed(by: CGAffineTransform(
            translationX: (target.width - scaledImage.extent.width) / 2,
            y: (target.height - scaledImage.extent.height) / 2
        ))
        let image = centeredImage
            .composited(over: CIImage(color: .black).cropped(to: target))
            .cropped(to: target)
        imageContext.render(
            image,
            to: destination,
            bounds: target,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        )
        return destination
    }

    private func makePoolBuffer() -> CVPixelBuffer? {
        guard let outputPool else { return nil }
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
            kCFAllocatorDefault,
            outputPool,
            outputPoolAllocationAttributes,
            &pixelBuffer
        ) == kCVReturnSuccess else { return nil }
        return pixelBuffer
    }

    private static func makeBlackPixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        let attributes: [String: Any] = [
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var pixelBuffer: CVPixelBuffer?
        guard CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &pixelBuffer
        ) == kCVReturnSuccess, let pixelBuffer,
              CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        memset(baseAddress, 0, CVPixelBufferGetBytesPerRow(pixelBuffer) * height)
        return pixelBuffer
    }

    private static func findInputEndpoint() throws -> (deviceID: CMIODeviceID, streamID: CMIOStreamID) {
        var devicesAddress = CMIOObjectPropertyAddress(
            mSelector: UInt32(kCMIOHardwarePropertyDevices),
            mScope: UInt32(kCMIOObjectPropertyScopeGlobal),
            mElement: UInt32(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        var status = CMIOObjectGetPropertyDataSize(UInt32(kCMIOObjectSystemObject), &devicesAddress, 0, nil, &dataSize)
        guard status == noErr else { throw VirtualCameraOutputError.endpointUnavailable("Could not enumerate camera devices (\(status)).") }
        var devices = [CMIODeviceID](repeating: 0, count: Int(dataSize) / MemoryLayout<CMIODeviceID>.size)
        status = devices.withUnsafeMutableBytes { bytes in
            CMIOObjectGetPropertyData(
                UInt32(kCMIOObjectSystemObject),
                &devicesAddress,
                0,
                nil,
                dataSize,
                &dataSize,
                bytes.baseAddress
            )
        }
        guard status == noErr else { throw VirtualCameraOutputError.endpointUnavailable("Could not read camera devices (\(status)).") }

        for deviceID in devices {
            guard objectName(for: deviceID) == "Screen Motion Lab Camera" else { continue }
            var streamsAddress = CMIOObjectPropertyAddress(
                mSelector: UInt32(kCMIODevicePropertyStreams),
                mScope: UInt32(kCMIOObjectPropertyScopeGlobal),
                mElement: UInt32(kCMIOObjectPropertyElementMain)
            )
            var streamsSize: UInt32 = 0
            status = CMIOObjectGetPropertyDataSize(deviceID, &streamsAddress, 0, nil, &streamsSize)
            guard status == noErr else { continue }
            var streams = [CMIOStreamID](repeating: 0, count: Int(streamsSize) / MemoryLayout<CMIOStreamID>.size)
            status = streams.withUnsafeMutableBytes { bytes in
                CMIOObjectGetPropertyData(deviceID, &streamsAddress, 0, nil, streamsSize, &streamsSize, bytes.baseAddress)
            }
            guard status == noErr else { continue }

            for streamID in streams where streamDirection(for: streamID) == 0 {
                return (deviceID, streamID)
            }
        }
        throw VirtualCameraOutputError.endpointUnavailable("Screen Motion Lab Camera is not installed. Install and activate the camera extension first.")
    }

    private static func objectName(for objectID: CMIOObjectID) -> String? {
        var address = CMIOObjectPropertyAddress(
            mSelector: UInt32(kCMIOObjectPropertyName),
            mScope: UInt32(kCMIOObjectPropertyScopeGlobal),
            mElement: UInt32(kCMIOObjectPropertyElementMain)
        )
        var name: Unmanaged<CFString>?
        var dataUsed: UInt32 = 0
        let status = withUnsafeMutablePointer(to: &name) { pointer in
            CMIOObjectGetPropertyData(objectID, &address, 0, nil, UInt32(MemoryLayout<Unmanaged<CFString>?>.size), &dataUsed, pointer)
        }
        guard status == noErr, let name else { return nil }
        return name.takeRetainedValue() as String
    }

    private static func streamDirection(for streamID: CMIOStreamID) -> UInt32? {
        var address = CMIOObjectPropertyAddress(
            mSelector: UInt32(kCMIOStreamPropertyDirection),
            mScope: UInt32(kCMIOObjectPropertyScopeGlobal),
            mElement: UInt32(kCMIOObjectPropertyElementMain)
        )
        var direction: UInt32 = 0
        var dataUsed: UInt32 = 0
        let status = withUnsafeMutablePointer(to: &direction) { pointer in
            CMIOObjectGetPropertyData(streamID, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &dataUsed, pointer)
        }
        return status == noErr ? direction : nil
    }

    private static func makeFormatDescription(for pixelBuffer: CVPixelBuffer) -> CMVideoFormatDescription? {
        var description: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &description
        )
        return status == noErr ? description : nil
    }
}

enum VirtualCameraOutputError: LocalizedError {
    case endpointUnavailable(String)
    case frameProcessingFailed(String)

    var errorDescription: String? {
        switch self {
        case .endpointUnavailable(let message): message
        case .frameProcessingFailed(let message): message
        }
    }
}

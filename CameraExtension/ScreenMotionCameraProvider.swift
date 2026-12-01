import CoreMedia
import CoreMediaIO
import CoreVideo
import Foundation
import IOKit.audio
import os

private let cameraWidth: Int32 = 1920
private let cameraHeight: Int32 = 1080
private let cameraFrameRate: Int32 = 60

final class ScreenMotionCameraProviderSource: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private let deviceSource: ScreenMotionCameraDeviceSource

    init(clientQueue: DispatchQueue?) throws {
        deviceSource = try ScreenMotionCameraDeviceSource(configuration: ())
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        deviceSource.provider = provider
        try provider.addDevice(deviceSource.device)
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer] }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let result = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) { result.manufacturer = "Screen Motion Lab" }
        return result
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {}
    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}
}

private final class ScreenMotionCameraDeviceSource: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    weak var provider: CMIOExtensionProvider?
    fileprivate let outputStreamSource: ScreenMotionCameraStreamSource
    private let inputStreamSource: ScreenMotionCameraStreamSource
    private let frameClockLock = NSLock()
    private var frameFormatDescription: CMVideoFormatDescription!
    private var blackFramePixelBuffer: CVPixelBuffer!
    private var lastFrameHostTime: TimeInterval = 0

    fileprivate init(configuration: Void) throws {
        let deviceID = UUID(uuidString: "5E82C03C-33F8-4C6B-AB45-9D09A88C4150")!
        let formatDescription = try ScreenMotionCameraDeviceSource.makeFormatDescription()
        let format = CMIOExtensionStreamFormat(
            formatDescription: formatDescription,
            maxFrameDuration: CMTime(value: 1, timescale: cameraFrameRate),
            minFrameDuration: CMTime(value: 1, timescale: cameraFrameRate),
            validFrameDurations: nil
        )
        outputStreamSource = ScreenMotionCameraStreamSource(
            name: "Processed Video",
            id: UUID(uuidString: "35CE6CC1-96D9-4A11-9C78-7F0EC119EF98")!,
            direction: .source,
            format: format
        )
        inputStreamSource = ScreenMotionCameraStreamSource(
            name: "Screen Motion Lab Frame Input",
            id: UUID(uuidString: "D2FC5A71-7F86-4194-9D6D-6B4AC62DC01E")!,
            direction: .sink,
            format: format
        )
        super.init()
        frameFormatDescription = formatDescription
        blackFramePixelBuffer = try ScreenMotionCameraDeviceSource.makeBlackFramePixelBuffer()

        // Create the device only after its format and safe frame are ready.
        device = CMIOExtensionDevice(
            localizedName: "Screen Motion Lab Camera",
            deviceID: deviceID,
            legacyDeviceID: "com.screenmotionlab.camera",
            source: self
        )
        outputStreamSource.deviceSource = self
        inputStreamSource.deviceSource = self
        try device.addStream(outputStreamSource.stream)
        try device.addStream(inputStreamSource.stream)
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel] }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let result = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) { result.transportType = kIOAudioDeviceTransportTypeVirtual }
        if properties.contains(.deviceModel) { result.model = "Screen Motion Lab Processed Camera" }
        return result
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

    fileprivate func noteReceivedFrame() {
        frameClockLock.lock()
        lastFrameHostTime = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        frameClockLock.unlock()
    }

    fileprivate func sendBlackFrameIfNeeded() {
        guard !outputStreamSource.stream.streamingClients.isEmpty else { return }
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        frameClockLock.lock()
        guard now.seconds - lastFrameHostTime >= 1.0 / 30.0 else {
            frameClockLock.unlock()
            return
        }
        lastFrameHostTime = now.seconds
        frameClockLock.unlock()

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: cameraFrameRate),
            presentationTimeStamp: now,
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        let status = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: blackFramePixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: frameFormatDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sampleBuffer
        )
        guard status == noErr, let sampleBuffer else { return }
        outputStreamSource.stream.send(
            sampleBuffer,
            discontinuity: [],
            hostTimeInNanoseconds: UInt64(now.seconds * Double(NSEC_PER_SEC))
        )
    }

    private static func makeFormatDescription() throws -> CMVideoFormatDescription {
        var description: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCVPixelFormatType_32BGRA,
            width: cameraWidth,
            height: cameraHeight,
            extensions: nil,
            formatDescriptionOut: &description
        )
        guard status == noErr, let description else {
            throw CameraExtensionStartupError.videoFormatUnavailable(status)
        }
        return description
    }

    private static func makeBlackFramePixelBuffer() throws -> CVPixelBuffer {
        let attributes: [String: Any] = [
            kCVPixelBufferWidthKey as String: Int(cameraWidth),
            kCVPixelBufferHeightKey as String: Int(cameraHeight),
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(cameraWidth),
            Int(cameraHeight),
            kCVPixelFormatType_32BGRA,
            attributes as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw CameraExtensionStartupError.blackFrameUnavailable(status)
        }
        let lockStatus = CVPixelBufferLockBaseAddress(pixelBuffer, [])
        guard lockStatus == kCVReturnSuccess else {
            throw CameraExtensionStartupError.blackFrameUnavailable(lockStatus)
        }
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
            throw CameraExtensionStartupError.blackFrameUnavailable(kCVReturnError)
        }
        memset(baseAddress, 0, CVPixelBufferGetBytesPerRow(pixelBuffer) * CVPixelBufferGetHeight(pixelBuffer))
        return pixelBuffer
    }
}

fileprivate final class ScreenMotionCameraStreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    weak var deviceSource: ScreenMotionCameraDeviceSource?
    private let streamFormat: CMIOExtensionStreamFormat
    private let direction: CMIOExtensionStream.Direction
    private let consumeQueue = DispatchQueue(label: "com.screenmotionlab.camera-extension.consume", qos: .userInteractive)
    private var isConsuming = false
    private var silenceTimer: DispatchSourceTimer?

    init(name: String, id: UUID, direction: CMIOExtensionStream.Direction, format: CMIOExtensionStreamFormat) {
        self.direction = direction
        streamFormat = format
        super.init()
        stream = CMIOExtensionStream(
            localizedName: name,
            streamID: id,
            direction: direction,
            clockType: .hostTime,
            source: self
        )
    }

    var formats: [CMIOExtensionStreamFormat] { [streamFormat] }
    var availableProperties: Set<CMIOExtensionProperty> {
        direction == .sink
            ? [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize, .streamSinkBuffersRequiredForStartup]
            : [.streamActiveFormatIndex, .streamFrameDuration]
    }
    var activeFormatIndex: Int = 0

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let result = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { result.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { result.frameDuration = CMTime(value: 1, timescale: cameraFrameRate) }
        if direction == .sink {
            if properties.contains(.streamSinkBufferQueueSize) { result.sinkBufferQueueSize = 3 }
            if properties.contains(.streamSinkBuffersRequiredForStartup) { result.sinkBuffersRequiredForStartup = 1 }
        }
        return result
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
        if let index = streamProperties.activeFormatIndex, index != 0 {
            throw CameraExtensionError.unsupportedFormat
        }
    }

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }

    func startStream() throws {
        guard direction == .sink else { return }
        consumeQueue.async { [weak self] in self?.beginConsuming() }
    }

    func stopStream() throws {
        guard direction == .sink else { return }
        consumeQueue.sync {
            isConsuming = false
            silenceTimer?.cancel()
            silenceTimer = nil
        }
    }

    private func beginConsuming() {
        guard !isConsuming else { return }
        isConsuming = true
        let timer = DispatchSource.makeTimerSource(queue: consumeQueue)
        timer.schedule(deadline: .now() + .milliseconds(34), repeating: .milliseconds(34))
        timer.setEventHandler { [weak self] in self?.deviceSource?.sendBlackFrameIfNeeded() }
        silenceTimer = timer
        timer.resume()
        consumeNextBuffer()
    }

    private func consumeNextBuffer() {
        guard isConsuming, let deviceSource else { return }
        let clients = stream.streamingClients
        guard let client = clients.first else {
            deviceSource.sendBlackFrameIfNeeded()
            consumeQueue.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in self?.consumeNextBuffer() }
            return
        }
        stream.consumeSampleBuffer(from: client) { [weak self] sampleBuffer, _, discontinuity, hasMore, error in
            guard let self else { return }
            self.consumeQueue.async {
                guard self.isConsuming else { return }
                if let sampleBuffer, let output = self.deviceSource?.outputStreamSource {
                    self.deviceSource?.noteReceivedFrame()
                    let hostTime = CMClockGetTime(CMClockGetHostTimeClock()).seconds * Double(NSEC_PER_SEC)
                    output.stream.send(
                        sampleBuffer,
                        discontinuity: discontinuity,
                        hostTimeInNanoseconds: UInt64(max(0, hostTime))
                    )
                } else if let error {
                    os_log(.error, "Camera frame input failed: %@", error.localizedDescription)
                    self.deviceSource?.sendBlackFrameIfNeeded()
                } else {
                    self.deviceSource?.sendBlackFrameIfNeeded()
                }
                if hasMore { self.consumeNextBuffer() }
                else { self.consumeQueue.asyncAfter(deadline: .now() + .milliseconds(8)) { self.consumeNextBuffer() } }
            }
        }
    }
}

private enum CameraExtensionError: Error {
    case unsupportedFormat
}

private enum CameraExtensionStartupError: LocalizedError {
    case blackFrameUnavailable(CVReturn)
    case videoFormatUnavailable(OSStatus)

    var errorDescription: String? {
        switch self {
        case .blackFrameUnavailable(let status):
            "Could not create the virtual camera privacy frame (Core Video error \(status))."
        case .videoFormatUnavailable(let status):
            "Could not create the virtual camera video format (Core Media error \(status))."
        }
    }
}

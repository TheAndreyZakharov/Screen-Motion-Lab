import AVFoundation
import CoreAudio

@MainActor
final class MicrophoneMonitor: ObservableObject {
    private static let outputPreference = "screenMotionLab.microphoneMonitorOutputUID"
    private static let monoPreference = "screenMotionLab.microphoneMonitorMono"

    @Published private(set) var isRunning = false
    @Published private(set) var isStarting = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var outputDevices: [AudioOutputDescriptor] = []
    @Published private(set) var selectedOutputUID = UserDefaults.standard.string(forKey: outputPreference)
    @Published private(set) var usesMono = UserDefaults.standard.bool(forKey: monoPreference)
    @Published var volume: Double = 0.25 {
        didSet {
            guard isRunning, let listener else { return }
            let level = Float(volume)
            sessionQueue.async { listener.setVolume(level) }
        }
    }

    private let sessionQueue = DispatchQueue(label: "com.screenmotionlab.microphone-monitor", qos: .userInitiated)
    private var listener: ListeningSession?
    private var sessionObservers: [NSObjectProtocol] = []
    private var generation = 0

    func refreshOutputDevices() {
        let devices = AudioOutputDescriptor.availableDevices()
        if outputDevices != devices { outputDevices = devices }

        if (isRunning || isStarting), let selectedOutputUID,
           !devices.contains(where: { $0.id == selectedOutputUID }) {
            stop()
            errorMessage = "The listening device disconnected. Reconnect it or choose another output."
        }
    }

    func selectOutput(_ uid: String?, deviceUID: String?) async {
        guard uid != selectedOutputUID, !isStarting else { return }
        selectedOutputUID = uid
        UserDefaults.standard.set(uid, forKey: Self.outputPreference)
        errorMessage = nil
        guard isRunning, let listener else { return }

        if usesMono {
            // A new renderer follows the system route until an explicit output is assigned to it.
            stop()
            await start(deviceUID: deviceUID)
        } else {
            let level = Float(volume)
            sessionQueue.async { listener.setOutput(uid, volume: level) }
        }
    }

    func setMono(_ enabled: Bool, deviceUID: String?) async {
        guard usesMono != enabled, !isStarting else { return }
        usesMono = enabled
        UserDefaults.standard.set(enabled, forKey: Self.monoPreference)
        if isRunning {
            stop()
            await start(deviceUID: deviceUID)
        }
    }

    func start(deviceUID: String?) async {
        guard !isRunning, !isStarting else { return }
        refreshOutputDevices()
        guard selectedOutputUID.map({ uid in outputDevices.contains(where: { $0.id == uid }) }) ?? !outputDevices.isEmpty else {
            errorMessage = "Choose a connected output device to listen."
            return
        }

        generation += 1
        let request = generation
        isStarting = true
        errorMessage = nil
        let authorized = await AVCaptureDevice.requestAccess(for: .audio)
        guard generation == request else { return }
        defer { if generation == request { isStarting = false } }
        guard authorized else {
            errorMessage = "Allow microphone access in System Settings to listen."
            return
        }

        let listener = ListeningSession(mono: usesMono)
        self.listener = listener
        let outputUID = selectedOutputUID
        listener.onFailure = { [weak self] message in
            Task { @MainActor [weak self] in self?.reportFailure(message, request: request) }
        }
        observe(listener.session, request: request)
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                sessionQueue.async {
                    do {
                        try listener.start(inputUID: deviceUID, outputUID: outputUID)
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
            guard generation == request else { return }
            isRunning = true
            let level = Float(volume)
            sessionQueue.async { listener.setVolume(level) }
        } catch {
            guard generation == request else { return }
            stop()
            errorMessage = error.localizedDescription
        }
    }

    func stop() {
        generation += 1
        sessionObservers.forEach { NotificationCenter.default.removeObserver($0) }
        sessionObservers.removeAll()
        if let listener {
            sessionQueue.async { listener.stop() }
        }
        listener = nil
        isRunning = false
        isStarting = false
    }

    private func reportFailure(_ message: String, request: Int) {
        guard generation == request else { return }
        stop()
        errorMessage = message
    }

    private func observe(_ session: AVCaptureSession, request: Int) {
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) { [weak self] notification in
                let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error
                let message = error?.localizedDescription ?? "Microphone monitoring was interrupted. Start listening again."
                Task { @MainActor [weak self] in self?.reportFailure(message, request: request) }
            }
            sessionObservers.append(observer)
        }
    }
}

// The session and preview output are configured only on the monitor's serial queue.
private final class ListeningSession: @unchecked Sendable {
    let session = AVCaptureSession()
    var onFailure: ((String) -> Void)?
    private let stereoPreview: AVCaptureAudioPreviewOutput?
    private let monoPreview: MonoMonitorOutput?
    private var monoCaptureOutput: AVCaptureAudioDataOutput?

    init(mono: Bool) {
        stereoPreview = mono ? nil : AVCaptureAudioPreviewOutput()
        monoPreview = mono ? MonoMonitorOutput() : nil
    }

    func start(inputUID: String?, outputUID: String?) throws {
        let microphone = if let inputUID {
            AVCaptureDevice(uniqueID: inputUID)
        } else {
            AVCaptureDevice.default(for: .audio)
        }
        guard let microphone, microphone.isConnected, microphone.hasMediaType(.audio) else {
            throw MonitorError.microphoneUnavailable
        }
        let input = try AVCaptureDeviceInput(device: microphone)
        let output: AVCaptureOutput
        if let monoPreview {
            monoPreview.onFailure = onFailure
            let capture = AVCaptureAudioDataOutput()
            capture.setSampleBufferDelegate(monoPreview, queue: monoPreview.queue)
            monoCaptureOutput = capture
            output = capture
        } else if let stereoPreview {
            output = stereoPreview
        } else {
            throw MonitorError.outputUnavailable
        }
        setOutput(outputUID, volume: 0)
        guard session.canAddInput(input) else { throw MonitorError.microphoneUnavailable }
        session.beginConfiguration()
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw MonitorError.outputUnavailable
        }
        session.addOutput(output)
        session.commitConfiguration()
        session.startRunning()
        guard session.isRunning else { throw MonitorError.outputUnavailable }
    }

    func setOutput(_ uid: String?, volume: Float) {
        if let stereoPreview {
            stereoPreview.volume = 0
            stereoPreview.outputDeviceUniqueID = uid
            stereoPreview.volume = volume
        }
        monoPreview?.setOutput(uid, volume: volume)
    }

    func setVolume(_ level: Float) {
        stereoPreview?.volume = level
        monoPreview?.setVolume(level)
    }

    func stop() {
        stereoPreview?.volume = 0
        monoPreview?.stop()
        monoCaptureOutput?.setSampleBufferDelegate(nil, queue: nil)
        session.stopRunning()
    }

    private enum MonitorError: LocalizedError {
        case microphoneUnavailable
        case outputUnavailable

        var errorDescription: String? {
            switch self {
            case .microphoneUnavailable: "The selected microphone is unavailable for monitoring."
            case .outputUnavailable: "Could not start monitoring on the selected output device."
            }
        }
    }
}

private final class MonoMonitorOutput: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "com.screenmotionlab.microphone-monitor.mono", qos: .userInitiated)
    var onFailure: ((String) -> Void)?
    private let renderer = AVSampleBufferAudioRenderer()
    private let synchronizer = AVSampleBufferRenderSynchronizer()
    private var converter = MonitorMonoConverter()
    private var isPlaying = false
    private var acceptsSamples = true
    private let latency = CMTime(value: 45, timescale: 1_000)

    override init() {
        super.init()
        synchronizer.delaysRateChangeUntilHasSufficientMediaData = false
        synchronizer.addRenderer(renderer)
    }

    func setOutput(_ uid: String?, volume: Float) {
        queue.async { [self] in
            renderer.volume = 0
            resetPlayback()
            if let uid { renderer.audioOutputDeviceUniqueID = uid }
            renderer.volume = volume
        }
    }

    func setVolume(_ level: Float) {
        queue.async { [self] in renderer.volume = level }
    }

    func stop() {
        queue.sync {
            acceptsSamples = false
            renderer.volume = 0
            resetPlayback()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard acceptsSamples, CMSampleBufferDataIsReady(sampleBuffer),
              CMSampleBufferGetNumSamples(sampleBuffer) > 0 else { return }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard timestamp.isNumeric, timestamp >= .zero else { return }
        if renderer.status == .failed {
            acceptsSamples = false
            onFailure?(renderer.error?.localizedDescription ?? "Could not play mono monitoring on this output.")
            return
        }
        if isPlaying && CMTimeSubtract(synchronizer.currentTime(), timestamp).seconds > 0.2 {
            resetPlayback()
        }
        guard renderer.isReadyForMoreMediaData else { return }
        guard let mono = converter.convert(sampleBuffer) else {
            acceptsSamples = false
            onFailure?("Could not convert audio from the selected microphone to mono.")
            return
        }
        renderer.enqueue(mono)
        if !isPlaying {
            let hostTime = CMClockGetTime(CMClockGetHostTimeClock())
            synchronizer.setRate(1, time: timestamp, atHostTime: hostTime + latency)
            isPlaying = true
        }
    }

    private func resetPlayback() {
        synchronizer.rate = 0
        renderer.flush()
        isPlaying = false
    }
}

struct MonitorMonoConverter {
    private var inputBuffer: AVAudioPCMBuffer?
    private var monoBuffer: AVAudioPCMBuffer?
    private var converter: AVAudioConverter?

    mutating func convert(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard let description = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              asbd.pointee.mFormatID == kAudioFormatLinearPCM else { return nil }
        if asbd.pointee.mChannelsPerFrame == 1 { return sample }

        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0, let count = AVAudioFrameCount(exactly: frames),
              let copyCount = Int32(exactly: frames) else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        if inputBuffer?.format != format || (inputBuffer?.frameCapacity ?? 0) < count {
            guard let monoFormat = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1),
                  let converter = AVAudioConverter(from: format, to: monoFormat),
                  let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count),
                  let mono = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: count) else { return nil }
            converter.downmix = true
            self.converter = converter
            inputBuffer = input
            monoBuffer = mono
        }
        guard let inputBuffer, let monoBuffer, let converter else { return nil }
        inputBuffer.frameLength = count
        monoBuffer.frameLength = 0
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: copyCount,
                                                          into: inputBuffer.mutableAudioBufferList) == noErr,
              (try? converter.convert(to: monoBuffer, from: inputBuffer)) != nil,
              monoBuffer.frameLength > 0 else { return nil }

        var timing = CMSampleTimingInfo()
        guard CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else { return nil }
        var result: CMSampleBuffer?
        guard CMSampleBufferCreate(
            allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: false,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: monoBuffer.format.formatDescription,
            sampleCount: Int(monoBuffer.frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &result
        ) == noErr, let result,
        CMSampleBufferSetDataBufferFromAudioBufferList(
            result, blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0, bufferList: monoBuffer.audioBufferList
        ) == noErr, CMSampleBufferSetDataReady(result) == noErr else { return nil }
        return result
    }
}

struct AudioOutputDescriptor: Identifiable, Equatable {
    let id: String
    let name: String

    static func availableDevices() -> [AudioOutputDescriptor] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &bytes) == noErr, bytes > 0 else { return [] }
        var devices = [AudioDeviceID](repeating: kAudioObjectUnknown, count: Int(bytes) / MemoryLayout<AudioDeviceID>.stride)
        let status = devices.withUnsafeMutableBytes { storage -> OSStatus in
            guard let data = storage.baseAddress else { return kAudioHardwareBadPropertySizeError }
            return AudioObjectGetPropertyData(system, &address, 0, nil, &bytes, data)
        }
        guard status == noErr else { return [] }

        return devices.prefix(Int(bytes) / MemoryLayout<AudioDeviceID>.stride).compactMap { device in
            var streams = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamBytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &streamBytes) == noErr,
                  streamBytes > 0,
                  let uid = stringProperty(kAudioDevicePropertyDeviceUID, of: device),
                  let name = stringProperty(kAudioObjectPropertyName, of: device) else { return nil }
            return AudioOutputDescriptor(id: uid, name: name)
        }.sorted {
            let comparison = $0.name.localizedCaseInsensitiveCompare($1.name)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
    }

    private static func stringProperty(_ selector: AudioObjectPropertySelector, of device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var bytes = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &bytes, &value) == noErr else { return nil }
        return value.map { $0.takeRetainedValue() as String }
    }
}

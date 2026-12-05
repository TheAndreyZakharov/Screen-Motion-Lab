import Accelerate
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
            try monoPreview.start(outputUID: outputUID)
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

    enum MonitorError: LocalizedError {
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
    static let sampleRate: Double = 48_000
    let queue = DispatchQueue(label: "com.screenmotionlab.microphone-monitor.mono", qos: .userInitiated)
    var onFailure: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private let samples = MonitorAudioRing()
    private var converter = MonitorPCMConverter(sampleRate: MonoMonitorOutput.sampleRate)
    private var channelSelector = MonitorChannelSelector()
    private var acceptsSamples = true

    func start(outputUID: String?) throws {
        // AVCaptureSession owns the microphone. This engine opens only the listening device.
        let output = engine.outputNode
        if let outputUID {
            guard let device = AudioOutputDescriptor.deviceID(for: outputUID) else {
                throw ListeningSession.MonitorError.outputUnavailable
            }
            try output.auAudioUnit.setDeviceID(device)
        }
        let outputFormat = output.outputFormat(forBus: 0)
        guard outputFormat.sampleRate > 0, outputFormat.channelCount > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 2) else {
            throw ListeningSession.MonitorError.outputUnavailable
        }

        let source = AVAudioSourceNode(format: format) { [samples] silence, _, frames, buffers in
            silence.pointee = ObjCBool(!samples.render(frameCount: Int(frames), output: buffers))
            return noErr
        }
        engine.attach(source)
        engine.mainMixerNode.outputVolume = 0
        engine.connect(source, to: engine.mainMixerNode, format: format)
        try engine.start()
    }

    func setVolume(_ level: Float) {
        engine.mainMixerNode.outputVolume = level
    }

    func stop() {
        queue.sync { acceptsSamples = false }
        engine.stop()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        receive(sampleBuffer)
    }

    func receive(_ sample: CMSampleBuffer) {
        guard acceptsSamples, CMSampleBufferDataIsReady(sample),
              CMSampleBufferGetNumSamples(sample) > 0 else { return }
        guard let pcm = converter.convert(sample), let channels = pcm.floatChannelData else {
            acceptsSamples = false
            onFailure?("Could not read audio from the selected microphone in mono mode.")
            return
        }
        guard pcm.frameLength > 0 else { return }
        let channel = channelSelector.select(in: pcm, channels: channels)
        samples.append(channels[channel], frameCount: Int(pcm.frameLength))
    }
}

struct MonitorPCMConverter {
    let sampleRate: Double
    private var inputBuffer: AVAudioPCMBuffer?
    private var floatBuffer: AVAudioPCMBuffer?
    private var converter: AVAudioConverter?

    init(sampleRate: Double) { self.sampleRate = sampleRate }

    mutating func convert(_ sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0, let count = AVAudioFrameCount(exactly: frames), let copyCount = Int32(exactly: frames),
              let description = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              asbd.pointee.mFormatID == kAudioFormatLinearPCM else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else { return nil }
        let needsConversion = format.sampleRate != sampleRate || format.commonFormat != .pcmFormatFloat32
            || format.isInterleaved
        if inputBuffer?.format != format {
            inputBuffer = nil
            floatBuffer = nil
            converter = nil
            if needsConversion {
                guard let target = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: format.channelCount),
                      let converter = AVAudioConverter(from: format, to: target) else { return nil }
                converter.primeMethod = .none
                self.converter = converter
            }
        }
        if (inputBuffer?.frameCapacity ?? 0) < count {
            inputBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)
        }
        guard let inputBuffer else { return nil }
        inputBuffer.frameLength = count
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: copyCount,
                                                          into: inputBuffer.mutableAudioBufferList) == noErr else { return nil }
        if !needsConversion { return inputBuffer }
        guard let converter, let outputCount = AVAudioFrameCount(exactly: ceil(Double(count) * sampleRate / format.sampleRate) + 32) else {
            return nil
        }
        if (floatBuffer?.frameCapacity ?? 0) < outputCount {
            floatBuffer = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: outputCount)
        }
        guard let floatBuffer else { return nil }
        floatBuffer.frameLength = 0
        var suppliedInput = false
        let status = converter.convert(to: floatBuffer, error: nil) { _, inputStatus in
            if suppliedInput {
                inputStatus.pointee = .noDataNow
                return nil
            }
            suppliedInput = true
            inputStatus.pointee = .haveData
            return inputBuffer
        }
        return status == .error ? nil : floatBuffer
    }
}

struct MonitorChannelSelector {
    private var selected = 0

    mutating func select(in buffer: AVAudioPCMBuffer, channels: UnsafePointer<UnsafeMutablePointer<Float>>) -> Int {
        let count = Int(buffer.format.channelCount)
        guard count > 1 else {
            selected = 0
            return 0
        }
        selected = min(selected, count - 1)
        var selectedPower: Float = 0
        vDSP_svesq(channels[selected], 1, &selectedPower, vDSP_Length(buffer.frameLength))
        var loudest = selected
        var loudestPower = selectedPower
        for channel in 0..<count where channel != selected {
            var power: Float = 0
            vDSP_svesq(channels[channel], 1, &power, vDSP_Length(buffer.frameLength))
            if power > loudestPower {
                loudest = channel
                loudestPower = power
            }
        }
        // Keep the current channel unless the other side is clearly stronger.
        if loudestPower > selectedPower * 4 { selected = loudest }
        return selected
    }
}

final class MonitorAudioRing: @unchecked Sendable {
    private let lock = NSLock()
    private let storage: UnsafeMutableBufferPointer<Float>
    private var head = 0
    private var tail = 0
    private var buffered = 0
    private var isPrimed = false

    init() {
        storage = .allocate(capacity: 5_760)
        storage.initialize(repeating: 0)
    }

    deinit {
        storage.deinitialize()
        storage.deallocate()
    }

    func append(_ input: UnsafePointer<Float>, frameCount: Int) {
        guard let destination = storage.baseAddress, frameCount > 0 else { return }
        lock.withLock {
            let count = min(frameCount, storage.count)
            let source = input.advanced(by: frameCount - count)
            let excess = max(0, buffered + count - storage.count)
            head = (head + excess) % storage.count
            buffered -= excess
            let first = min(count, storage.count - tail)
            destination.advanced(by: tail).update(from: source, count: first)
            destination.update(from: source.advanced(by: first), count: count - first)
            tail = (tail + count) % storage.count
            buffered += count
        }
    }

    func render(frameCount: Int, output: UnsafeMutablePointer<AudioBufferList>) -> Bool {
        let channels = UnsafeMutableAudioBufferListPointer(output)
        if read(frameCount: frameCount, into: channels) { return true }
        for buffer in channels {
            if let data = buffer.mData { _ = memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        return false
    }

    private func read(frameCount: Int, into channels: UnsafeMutableAudioBufferListPointer) -> Bool {
        guard frameCount > 0, frameCount <= storage.count, channels.count == 2,
              let source = storage.baseAddress,
              frameCount <= Int(channels[0].mDataByteSize) / MemoryLayout<Float>.stride,
              frameCount <= Int(channels[1].mDataByteSize) / MemoryLayout<Float>.stride,
              let left = channels[0].mData?.assumingMemoryBound(to: Float.self),
              let right = channels[1].mData?.assumingMemoryBound(to: Float.self),
              lock.try() else { return false }
        defer { lock.unlock() }

        // The capture and output devices have separate clocks. Refill briefly after an underrun.
        let required = isPrimed ? frameCount : min(storage.count, max(frameCount, 960))
        guard buffered >= required else {
            isPrimed = false
            return false
        }
        isPrimed = true
        let first = min(frameCount, storage.count - head)
        left.update(from: source.advanced(by: head), count: first)
        left.advanced(by: first).update(from: source, count: frameCount - first)
        right.update(from: left, count: frameCount)
        head = (head + frameCount) % storage.count
        buffered -= frameCount
        return true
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

    static func deviceID(for uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let identifier = uid as CFString
        var qualifier = Unmanaged.passUnretained(identifier).toOpaque()
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        let result = withExtendedLifetime(identifier) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                       UInt32(MemoryLayout.size(ofValue: qualifier)), &qualifier, &size, &device)
        }
        return result == noErr && device != kAudioObjectUnknown ? device : nil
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

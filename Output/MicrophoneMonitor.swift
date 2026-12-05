import AVFoundation
import CoreAudio

@MainActor
final class MicrophoneMonitor: ObservableObject {
    private static let outputPreference = "screenMotionLab.microphoneMonitorOutputUID"

    @Published private(set) var isRunning = false
    @Published private(set) var isStarting = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var outputDevices: [AudioOutputDescriptor] = []
    @Published private(set) var selectedOutputUID = UserDefaults.standard.string(forKey: outputPreference)
    @Published var volume: Double = 0.25 {
        didSet {
            guard isRunning, let listener else { return }
            let level = Float(volume)
            sessionQueue.async { listener.preview.volume = level }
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

    func selectOutput(_ uid: String?) {
        guard uid != selectedOutputUID else { return }
        selectedOutputUID = uid
        UserDefaults.standard.set(uid, forKey: Self.outputPreference)
        errorMessage = nil
        guard isRunning, let listener else { return }
        let level = Float(volume)
        sessionQueue.async {
            listener.preview.volume = 0
            listener.preview.outputDeviceUniqueID = uid
            listener.preview.volume = level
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

        let listener = ListeningSession()
        self.listener = listener
        let outputUID = selectedOutputUID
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
            sessionQueue.async { listener.preview.volume = level }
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
            sessionQueue.async {
                listener.preview.volume = 0
                listener.session.stopRunning()
            }
        }
        listener = nil
        isRunning = false
        isStarting = false
    }

    private func observe(_ session: AVCaptureSession, request: Int) {
        for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: session, queue: .main) { [weak self] notification in
                let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error
                let message = error?.localizedDescription ?? "Microphone monitoring was interrupted. Start listening again."
                Task { @MainActor [weak self] in
                    guard let self, self.generation == request else { return }
                    self.stop()
                    self.errorMessage = message
                }
            }
            sessionObservers.append(observer)
        }
    }
}

// The session and preview output are configured only on the monitor's serial queue.
private final class ListeningSession: @unchecked Sendable {
    let session = AVCaptureSession()
    let preview = AVCaptureAudioPreviewOutput()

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
        preview.volume = 0
        preview.outputDeviceUniqueID = outputUID
        guard session.canAddInput(input) else { throw MonitorError.microphoneUnavailable }
        session.beginConfiguration()
        session.addInput(input)
        guard session.canAddOutput(preview) else {
            session.commitConfiguration()
            throw MonitorError.outputUnavailable
        }
        session.addOutput(preview)
        session.commitConfiguration()
        session.startRunning()
        guard session.isRunning else { throw MonitorError.outputUnavailable }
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

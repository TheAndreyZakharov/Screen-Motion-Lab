import AppKit
import Combine
import CoreAudio
import Foundation

private final class AudioTapMeterState: @unchecked Sendable {
    private let lock = NSLock()
    private var levelDB: Double = -60

    func set(_ value: Double) {
        lock.lock()
        levelDB = value
        lock.unlock()
    }

    func get() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return levelDB
    }
}

@MainActor
final class OBSSystemAudioBridge: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var isMuted = false
    private(set) var hasError = false
    @Published private(set) var status = "System audio for OBS is off"
    @Published private(set) var deviceUID: String?
    @Published private(set) var systemAudioLevelDB: Double = -60
    @Published private(set) var hasManagedOBSInputs: Bool
    @Published var includesMicrophone: Bool {
        didSet { UserDefaults.standard.set(includesMicrophone, forKey: Self.includesMicrophoneKey) }
    }
    let deviceName = "Screen Motion Lab System Audio"

    private static let includesMicrophoneKey = "obs.audio.includesMicrophone"
    private static let hasManagedOBSInputsKey = "obs.audio.hasManagedInputs"

    private var tapID: AudioObjectID?
    private var liveTapDescription: CATapDescription?
    private var aggregateDeviceID: AudioObjectID?
    private var aggregateIOProcID: AudioDeviceIOProcID?
    private var excludedProcessObjectIDs = Set<AudioObjectID>()
    private let meterState = AudioTapMeterState()
    private var meterRefreshTask: Task<Void, Never>?

    init() {
        includesMicrophone = UserDefaults.standard.object(forKey: Self.includesMicrophoneKey) as? Bool ?? true
        hasManagedOBSInputs = UserDefaults.standard.bool(forKey: Self.hasManagedOBSInputsKey)
    }

    deinit {
        if let aggregateDeviceID { _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID) }
        if let tapID { _ = AudioHardwareDestroyProcessTap(tapID) }
    }

    func start() throws -> String {
        if let deviceUID { return deviceUID }

        guard let appBundleID = Bundle.main.bundleIdentifier else {
            throw BridgeError.processExclusionUnavailable("Screen Motion Lab has no bundle identifier for the Core Audio exclusion.")
        }
        let obsApplications = NSWorkspace.shared.runningApplications.filter { application in
            guard let bundleIdentifier = application.bundleIdentifier else { return false }
            return bundleIdentifier == "com.obsproject.obs-studio"
                || bundleIdentifier.hasPrefix("com.obsproject.obs-studio.")
        }
        let obsBundleIDs = obsApplications.compactMap { application -> String? in
            guard let bundleIdentifier = application.bundleIdentifier,
                  bundleIdentifier == "com.obsproject.obs-studio"
                    || bundleIdentifier.hasPrefix("com.obsproject.obs-studio.") else { return nil }
            return bundleIdentifier
        }
        let excludedBundleIDs = Array(Set([appBundleID, "com.obsproject.obs-studio"] + obsBundleIDs)).sorted()
        let excludedPIDs = [ProcessInfo.processInfo.processIdentifier] + obsApplications.map(\.processIdentifier)
        let processObjectIDs = Set(excludedPIDs.compactMap(Self.processObjectID(for:)))
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: Array(processObjectIDs).sorted())
        if #available(macOS 26.0, *) {
            description.bundleIDs = excludedBundleIDs
        }
        description.name = deviceName
        description.isPrivate = false
        description.isMixdown = true
        description.isMono = false
        description.muteBehavior = .unmuted

        var createdTap = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(isMuted ? Self.silentDescription(matching: description) : description, &createdTap)
        guard tapStatus == noErr else { throw BridgeError.coreAudio("Could not create the system audio tap", tapStatus) }
        tapID = createdTap
        liveTapDescription = description
        excludedProcessObjectIDs = processObjectIDs

        let tap = AudioHardwareTap(id: createdTap)
        let tapUID: CFString
        do {
            tapUID = try tap.uid as CFString
        } catch {
            destroyTap()
            throw error
        }
        // OBS stores the device UID in its source settings. Keep it stable so a
        // manually configured Audio Input Capture survives app and tap restarts.
        let uid = "com.screenmotionlab.obs-audio.system"
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: deviceName,
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceIsPrivateKey: 0,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID]]
        ]
        var createdAggregate = AudioObjectID(kAudioObjectUnknown)
        let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &createdAggregate)
        guard aggregateStatus == noErr else {
            destroyTap()
            throw BridgeError.coreAudio("Could not publish the OBS audio device", aggregateStatus)
        }
        aggregateDeviceID = createdAggregate

        let meterState = self.meterState
        var createdIOProc: AudioDeviceIOProcID?
        let ioProcStatus = AudioDeviceCreateIOProcIDWithBlock(
            &createdIOProc,
            createdAggregate,
            DispatchQueue(label: "com.screenmotionlab.system-audio-meter", qos: .userInitiated)
        ) { _, inputData, _, _, _ in
            guard let samples = inputData.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else { return }
            let sampleCount = Int(inputData.pointee.mBuffers.mDataByteSize) / MemoryLayout<Float>.size
            guard sampleCount > 0 else { return }
            var sumSquares = 0.0
            for index in 0..<sampleCount {
                let sample = Double(samples[index])
                sumSquares += sample * sample
            }
            let rms = sqrt(sumSquares / Double(sampleCount))
            meterState.set(rms > 0 ? max(-60, min(0, 20 * log10(rms))) : -60)
        }
        guard ioProcStatus == noErr, let createdIOProc else {
            destroyAggregate()
            destroyTap()
            throw BridgeError.coreAudio("Could not monitor the system audio tap", ioProcStatus)
        }
        aggregateIOProcID = createdIOProc
        let startStatus = AudioDeviceStart(createdAggregate, createdIOProc)
        guard startStatus == noErr else {
            destroyIOProc()
            destroyAggregate()
            destroyTap()
            throw BridgeError.coreAudio("Could not start reading system audio", startStatus)
        }

        deviceUID = uid
        isActive = true
        hasError = false
        status = "System audio is available to OBS as \(deviceName)"
        meterRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let level = self.isMuted ? -60 : self.meterState.get()
                if self.systemAudioLevelDB != level { self.systemAudioLevelDB = level }
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            }
        }
        return uid
    }

    func setMuted(_ muted: Bool) throws {
        guard isMuted != muted else { return }
        if let tapID, let liveTapDescription {
            let description = muted ? Self.silentDescription(matching: liveTapDescription) : liveTapDescription
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioTapPropertyDescription,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var value = Unmanaged.passUnretained(description).toOpaque()
            let result = withExtendedLifetime(description) {
                AudioObjectSetPropertyData(tapID, &address, 0, nil,
                                           UInt32(MemoryLayout.size(ofValue: value)), &value)
            }
            guard result == noErr else {
                throw BridgeError.coreAudio("Could not change the system audio mute state", result)
            }
        }
        isMuted = muted
        meterState.set(-60)
        systemAudioLevelDB = -60
    }

    private static func silentDescription(matching live: CATapDescription) -> CATapDescription {
        // An inclusive tap with no processes produces silence while the OBS device stays attached.
        let silent = CATapDescription(stereoMixdownOfProcesses: [])
        silent.uuid = live.uuid
        silent.name = live.name
        silent.isPrivate = live.isPrivate
        silent.muteBehavior = .unmuted
        return silent
    }

    func stop() {
        meterRefreshTask?.cancel()
        meterRefreshTask = nil
        systemAudioLevelDB = -60
        destroyIOProc()
        destroyAggregate()
        destroyTap()
        deviceUID = nil
        excludedProcessObjectIDs.removeAll()
        isActive = false
        hasError = false
        status = "System audio for OBS is off"
    }

    func report(_ message: String, isError: Bool = false) {
        hasError = isError
        status = message
    }

    func needsProcessExclusionRefresh() -> Bool {
        let obsPIDs = NSWorkspace.shared.runningApplications.compactMap { application -> pid_t? in
            guard let bundleIdentifier = application.bundleIdentifier,
                  bundleIdentifier == "com.obsproject.obs-studio"
                    || bundleIdentifier.hasPrefix("com.obsproject.obs-studio.") else { return nil }
            return application.processIdentifier
        }
        let current = Set(([ProcessInfo.processInfo.processIdentifier] + obsPIDs).compactMap(Self.processObjectID(for:)))
        return current != excludedProcessObjectIDs
    }

    func markManagedOBSInputsExist(_ exist: Bool) {
        hasManagedOBSInputs = exist
        UserDefaults.standard.set(exist, forKey: Self.hasManagedOBSInputsKey)
    }

    func isPublishedDeviceAvailable() -> Bool {
        guard let aggregateDeviceID else { return false }
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &dataSize) == noErr,
              dataSize >= UInt32(MemoryLayout<AudioObjectID>.size) else { return false }
        var deviceIDs = [AudioObjectID](repeating: 0, count: Int(dataSize) / MemoryLayout<AudioObjectID>.size)
        let status = deviceIDs.withUnsafeMutableBytes { bytes in
            AudioObjectGetPropertyData(systemObject, &address, 0, nil, &dataSize, bytes.baseAddress!)
        }
        return status == noErr && deviceIDs.contains(aggregateDeviceID)
    }

    private func destroyAggregate() {
        guard let aggregateDeviceID else { return }
        _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
        self.aggregateDeviceID = nil
    }

    private func destroyIOProc() {
        guard let aggregateDeviceID, let aggregateIOProcID else { return }
        _ = AudioDeviceStop(aggregateDeviceID, aggregateIOProcID)
        _ = AudioDeviceDestroyIOProcID(aggregateDeviceID, aggregateIOProcID)
        self.aggregateIOProcID = nil
    }

    private func destroyTap() {
        guard let tapID else { return }
        _ = AudioHardwareDestroyProcessTap(tapID)
        self.tapID = nil
        liveTapDescription = nil
    }

    private static func processObjectID(for processID: pid_t) -> AudioObjectID? {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var translatedObjectID = AudioObjectID(kAudioObjectUnknown)
        var dataSize = UInt32(MemoryLayout<AudioObjectID>.size)
        var qualifiedProcessID = processID
        let status = withUnsafePointer(to: &qualifiedProcessID) { processIDPointer in
            withUnsafePointer(to: &address) { addressPointer in
                AudioObjectGetPropertyData(
                    systemObject,
                    addressPointer,
                    UInt32(MemoryLayout<pid_t>.size),
                    processIDPointer,
                    &dataSize,
                    &translatedObjectID
                )
            }
        }
        guard status == noErr, translatedObjectID != kAudioObjectUnknown else { return nil }
        return translatedObjectID
    }

    enum BridgeError: LocalizedError {
        case coreAudio(String, OSStatus)
        case processExclusionUnavailable(String)

        var errorDescription: String? {
            switch self {
            case .coreAudio(let message, let status): "\(message) (Core Audio error \(status))."
            case .processExclusionUnavailable(let message): message
            }
        }
    }
}

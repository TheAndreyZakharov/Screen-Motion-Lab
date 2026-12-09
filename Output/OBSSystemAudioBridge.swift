import AppKit
import Combine
import CoreAudio
import Foundation

private final class AudioTapMeterState: @unchecked Sendable {
    private let lock = NSLock()
    private var levelDB: Double = -60
    private var lastBufferTime: UInt64?

    func receive(_ value: Double) {
        lock.withLock {
            levelDB = value
            lastBufferTime = DispatchTime.now().uptimeNanoseconds
        }
    }

    func resetLevel() {
        lock.withLock { levelDB = -60 }
    }

    func snapshot() -> (level: Double, stalled: Bool) {
        lock.withLock {
            let stalled = lastBufferTime.map { DispatchTime.now().uptimeNanoseconds - $0 >= 4_000_000_000 } ?? false
            return (stalled ? -60 : levelDB, stalled)
        }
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
    var onAudioStalled: (() -> Void)?
    @Published private(set) var hasManagedOBSInputs: Bool
    @Published var includesMicrophone: Bool {
        didSet { UserDefaults.standard.set(includesMicrophone, forKey: Self.includesMicrophoneKey) }
    }
    let deviceName = "Screen Motion Lab System Audio"
    var publishedDeviceName: String { deviceUID.map(displayName(for:)) ?? deviceName }

    private static let includesMicrophoneKey = "obs.audio.includesMicrophone"
    private static let hasManagedOBSInputsKey = "obs.audio.hasManagedInputs"
    private static let preferredDeviceUIDKey = "obs.audio.preferredDeviceUID"
    private static let primaryDeviceUID = "com.screenmotionlab.obs-audio.system"
    private static let systemObject = AudioObjectID(kAudioObjectSystemObject)

    private var tapID: AudioObjectID?
    private var liveTapDescription: CATapDescription?
    private var aggregateDeviceID: AudioObjectID?
    private var aggregateIOProcID: AudioDeviceIOProcID?
    private var defaultOutputAtStart: AudioObjectID?
    private var pendingOrphanReleaseUID: String?
    private var excludedProcessObjectIDs = Set<AudioObjectID>()
    private var meterState = AudioTapMeterState()
    private var meterRefreshTask: Task<Void, Never>?

    init() {
        includesMicrophone = UserDefaults.standard.object(forKey: Self.includesMicrophoneKey) as? Bool ?? true
        hasManagedOBSInputs = UserDefaults.standard.bool(forKey: Self.hasManagedOBSInputsKey)
    }

    deinit {
        meterRefreshTask?.cancel()
        if let aggregateDeviceID, let aggregateIOProcID {
            _ = AudioDeviceStop(aggregateDeviceID, aggregateIOProcID)
            _ = AudioDeviceDestroyIOProcID(aggregateDeviceID, aggregateIOProcID)
        }
        if let aggregateDeviceID { _ = AudioHardwareDestroyAggregateDevice(aggregateDeviceID) }
        if let tapID { _ = AudioHardwareDestroyProcessTap(tapID) }
    }

    func start() throws -> String {
        if let deviceUID { return deviceUID }
        guard Bundle.main.bundleIdentifier != nil else { throw BridgeError.missingBundleIdentifier }

        let exclusions = Self.currentExclusions()
        let description = makeTapDescription(exclusions)

        var createdTap = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(isMuted ? Self.silentDescription(matching: description) : description, &createdTap)
        guard tapStatus == noErr else { throw BridgeError.coreAudio("Could not create the system audio tap", tapStatus) }
        tapID = createdTap
        liveTapDescription = description
        excludedProcessObjectIDs = exclusions.processes

        let tap = AudioHardwareTap(id: createdTap)
        let tapUID: CFString
        do {
            tapUID = try tap.uid as CFString
        } catch {
            destroyTap()
            throw error
        }
        let createdAggregate: AudioObjectID
        let uid: String
        do {
            (createdAggregate, uid) = try publishDevice(tapUID: tapUID)
        } catch {
            destroyTap()
            throw error
        }
        aggregateDeviceID = createdAggregate

        let meterState = AudioTapMeterState()
        self.meterState = meterState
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
            meterState.receive(rms > 0 ? max(-60, min(0, 20 * log10(rms))) : -60)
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

        UserDefaults.standard.set(uid, forKey: Self.preferredDeviceUIDKey)
        pendingOrphanReleaseUID = nil
        defaultOutputAtStart = Self.defaultOutputDevice()
        deviceUID = uid
        isActive = true
        hasError = false
        status = "System audio is available to OBS as \(publishedDeviceName)"
        meterRefreshTask = Task { [weak self] in
            var reportedStall = false
            while !Task.isCancelled {
                guard let self else { return }
                let meter = meterState.snapshot()
                let level = self.isMuted ? -60 : meter.level
                if self.systemAudioLevelDB != level { self.systemAudioLevelDB = level }
                let stalled = !self.isMuted && meter.stalled
                if stalled && !reportedStall { self.onAudioStalled?() }
                reportedStall = stalled
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            }
        }
        return uid
    }

    func setMuted(_ muted: Bool) throws {
        guard isMuted != muted else { return }
        if let tapID, let liveTapDescription {
            let description = muted ? Self.silentDescription(matching: liveTapDescription) : liveTapDescription
            try Self.updateTap(tapID, description: description, operation: "Could not change the system audio mute state")
        }
        isMuted = muted
        meterState.resetLevel()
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
        defaultOutputAtStart = nil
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
        Self.currentExclusions().processes != excludedProcessObjectIDs
    }

    func refreshProcessExclusions() throws {
        guard let tapID, let liveTapDescription else { return }
        let exclusions = Self.currentExclusions()
        guard exclusions.processes != excludedProcessObjectIDs else { return }
        let description = makeTapDescription(exclusions)
        description.uuid = liveTapDescription.uuid
        if !isMuted {
            try Self.updateTap(tapID, description: description, operation: "Could not refresh the system audio exclusions")
        }
        self.liveTapDescription = description
        excludedProcessObjectIDs = exclusions.processes
    }

    func markManagedOBSInputsExist(_ exist: Bool) {
        hasManagedOBSInputs = exist
        UserDefaults.standard.set(exist, forKey: Self.hasManagedOBSInputsKey)
    }

    func isPublishedDeviceAvailable() -> Bool {
        guard let aggregateDeviceID, let deviceUID else { return false }
        return Self.objectID(for: deviceUID, selector: kAudioHardwarePropertyTranslateUIDToDevice) == aggregateDeviceID
    }

    var outputDeviceChanged: Bool {
        Self.defaultOutputDevice() != defaultOutputAtStart
    }

    var needsDeviceRestart: Bool {
        !isPublishedDeviceAvailable() || outputDeviceChanged || (!isMuted && meterState.snapshot().stalled)
    }

    private func publishDevice(tapUID: CFString) throws -> (AudioObjectID, String) {
        let savedUID = UserDefaults.standard.string(forKey: Self.preferredDeviceUIDKey)
        let preferredUID = savedUID.flatMap { uid in
            uid == Self.primaryDeviceUID || uid.hasPrefix(Self.primaryDeviceUID + ".") ? uid : nil
        } ?? Self.primaryDeviceUID
        var (device, status) = createAggregate(uid: preferredUID, tapUID: tapUID)
        if status == kAudioHardwareIllegalOperationError {
            // An aggregate can outlive its tap or remain reserved while OBS releases it.
            // Keep the original UID when we can safely remove that orphan.
            if pendingOrphanReleaseUID != preferredUID, removeOrphanedAggregate(uid: preferredUID) {
                pendingOrphanReleaseUID = preferredUID
                throw BridgeError.releasingDevice
            }
            if status == kAudioHardwareIllegalOperationError {
                let replacementUID = Self.primaryDeviceUID + "." + UUID().uuidString
                (device, status) = createAggregate(uid: replacementUID, tapUID: tapUID)
                if status == noErr { return (device, replacementUID) }
            }
        }
        guard status == noErr else { throw BridgeError.coreAudio("Could not publish the OBS audio device", status) }
        return (device, preferredUID)
    }

    private func createAggregate(uid: String, tapUID: CFString) -> (AudioObjectID, OSStatus) {
        let configuration: [String: Any] = [
            kAudioAggregateDeviceNameKey: displayName(for: uid),
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceIsPrivateKey: 0,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID]]
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &device)
        return (device, status)
    }

    private func displayName(for uid: String) -> String {
        if uid == Self.primaryDeviceUID { return deviceName }
        return "\(deviceName) (\(uid.suffix(4)))"
    }

    private func removeOrphanedAggregate(uid: String) -> Bool {
        guard let device = Self.objectID(for: uid, selector: kAudioHardwarePropertyTranslateUIDToDevice),
              device != kAudioObjectUnknown else { return false }
        var address = Self.globalAddress(kAudioAggregateDevicePropertyComposition)
        var composition: Unmanaged<CFDictionary>?
        var size = UInt32(MemoryLayout.size(ofValue: composition))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &composition) == noErr,
              let settings = composition?.takeRetainedValue() as? [String: Any],
              settings[kAudioAggregateDeviceUIDKey] as? String == uid,
              settings[kAudioAggregateDeviceNameKey] as? String == displayName(for: uid),
              let devices = settings[kAudioAggregateDeviceSubDeviceListKey] as? [Any], devices.isEmpty,
              let taps = settings[kAudioAggregateDeviceTapListKey] as? [[String: Any]], !taps.isEmpty else { return false }
        guard taps.allSatisfy({ tap in
            guard let tapUID = tap[kAudioSubTapUIDKey] as? String else { return false }
            return Self.objectID(for: tapUID, selector: kAudioHardwarePropertyTranslateUIDToTap) == kAudioObjectUnknown
        }) else { return false }
        address = Self.globalAddress(kAudioDevicePropertyDeviceIsRunningSomewhere)
        var running: UInt32 = 1
        size = UInt32(MemoryLayout.size(ofValue: running))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr,
              running == 0 else { return false }
        return AudioHardwareDestroyAggregateDevice(device) == noErr
    }

    private static func objectID(for uid: String, selector: AudioObjectPropertySelector) -> AudioObjectID? {
        var address = globalAddress(selector)
        let uid = uid as CFString
        var qualifier = Unmanaged.passUnretained(uid).toOpaque()
        var objectID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: objectID))
        let status = withExtendedLifetime(uid) {
            AudioObjectGetPropertyData(systemObject, &address, UInt32(MemoryLayout.size(ofValue: qualifier)),
                                       &qualifier, &size, &objectID)
        }
        return status == noErr ? objectID : nil
    }

    private static func defaultOutputDevice() -> AudioObjectID? {
        var address = globalAddress(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, &device) == noErr else { return nil }
        return device
    }

    private static func globalAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func currentExclusions() -> (processes: Set<AudioObjectID>, bundleIDs: [String]) {
        let obsBundleID = "com.obsproject.obs-studio"
        let obs = NSWorkspace.shared.runningApplications.filter {
            guard let id = $0.bundleIdentifier else { return false }
            return id == obsBundleID || id.hasPrefix(obsBundleID + ".")
        }
        let pids = [ProcessInfo.processInfo.processIdentifier] + obs.map(\.processIdentifier)
        let bundleIDs = Set([obsBundleID] + obs.compactMap(\.bundleIdentifier) + [Bundle.main.bundleIdentifier].compactMap { $0 })
        return (Set(pids.compactMap(processObjectID(for:))), bundleIDs.sorted())
    }

    private func makeTapDescription(_ exclusions: (processes: Set<AudioObjectID>, bundleIDs: [String])) -> CATapDescription {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: exclusions.processes.sorted())
        if #available(macOS 26.0, *) {
            description.bundleIDs = exclusions.bundleIDs
        }
        description.name = deviceName
        description.isPrivate = false
        description.muteBehavior = .unmuted
        return description
    }

    private static func updateTap(_ tapID: AudioObjectID, description: CATapDescription, operation: String) throws {
        var address = globalAddress(kAudioTapPropertyDescription)
        var value = Unmanaged.passUnretained(description).toOpaque()
        let result = withExtendedLifetime(description) {
            AudioObjectSetPropertyData(tapID, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &value)
        }
        guard result == noErr else { throw BridgeError.coreAudio(operation, result) }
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
        case missingBundleIdentifier
        case releasingDevice

        var errorDescription: String? {
            switch self {
            case .coreAudio(let message, let status): "\(message) (Core Audio error \(status))."
            case .missingBundleIdentifier: "Screen Motion Lab has no bundle identifier for the Core Audio exclusion."
            case .releasingDevice: "Waiting for Core Audio to release the previous Screen Motion Lab device."
            }
        }
    }
}

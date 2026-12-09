import AppKit
import Accelerate
import Combine
import CoreAudio
import Foundation

private final class AudioTapMeterState: @unchecked Sendable {
    private let lock = NSLock()
    private var levelDB: Double = -60
    private var lastBufferTime = DispatchTime.now().uptimeNanoseconds
    private var lastSignalTime = DispatchTime.now().uptimeNanoseconds

    func receive(rms: Double) {
        lock.withLock {
            let now = DispatchTime.now().uptimeNanoseconds
            levelDB = rms > 0 ? max(-60, min(0, 20 * log10(rms))) : -60
            lastBufferTime = now
            if rms > 0.000_000_1 { lastSignalTime = now }
        }
    }

    func allowSignalToSettle(clearLevel: Bool) {
        lock.withLock {
            let now = DispatchTime.now().uptimeNanoseconds
            lastBufferTime = now
            lastSignalTime = now
            if clearLevel { levelDB = -60 }
        }
    }

    func snapshot() -> (level: Double, stalled: Bool, silent: Bool) {
        lock.withLock {
            let now = DispatchTime.now().uptimeNanoseconds
            let stalled = now - lastBufferTime >= 4_000_000_000
            return (stalled ? -60 : levelDB, stalled, now - lastSignalTime >= 5_000_000_000)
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
    private(set) var deviceRevision: UInt64 = 0
    @Published private(set) var systemAudioLevelDB: Double = -60
    var onAudioStalled: ((String) -> Void)?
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
    private var automaticRecoveryAttempts = 0
    private var restartRequested = false
    private var outputStopped = false
    private var isSilenced: Bool { isMuted || outputStopped }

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
        let tapStatus = AudioHardwareCreateProcessTap(isSilenced ? Self.silentDescription(matching: description) : description, &createdTap)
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
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
            var sampleCount = 0
            var energy = 0.0
            for buffer in buffers {
                let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride
                guard count > 0, let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                var sum: Float = 0
                vDSP_svesq(samples, 1, &sum, vDSP_Length(count))
                energy += Double(sum)
                sampleCount += count
            }
            if sampleCount > 0 { meterState.receive(rms: sqrt(energy / Double(sampleCount))) }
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
        deviceRevision &+= 1
        isActive = true
        hasError = false
        status = "System audio is available to OBS as \(publishedDeviceName)"
        meterRefreshTask = Task { [weak self] in
            var nextPlaybackCheck: UInt64 = 0
            while !Task.isCancelled {
                guard let self else { return }
                let meter = meterState.snapshot()
                let level = self.isSilenced ? -60 : meter.level
                if self.systemAudioLevelDB != level { self.systemAudioLevelDB = level }
                if !self.isSilenced, !self.restartRequested {
                    if meter.level > -60 { self.automaticRecoveryAttempts = 0 }
                    if meter.stalled || meter.silent {
                        let now = DispatchTime.now().uptimeNanoseconds
                        if now >= nextPlaybackCheck {
                            nextPlaybackCheck = now + 2_000_000_000
                            if self.hasExternalPlayback() {
                                if self.automaticRecoveryAttempts < 2 {
                                    self.requestAutomaticRecovery(meter.stalled
                                        ? "Core Audio stopped delivering system audio buffers."
                                        : "Core Audio is returning silence while an application has an active audio output.")
                                }
                            } else {
                                self.automaticRecoveryAttempts = 0
                            }
                        }
                    }
                }
                do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            }
        }
        return uid
    }

    func setMuted(_ muted: Bool) throws {
        guard isMuted != muted else { return }
        if !outputStopped { try applySilence(muted) }
        isMuted = muted
    }

    func setOutputStopped(_ stopped: Bool) throws {
        guard outputStopped != stopped else { return }
        outputStopped = stopped
        guard !isMuted else { return }
        do {
            try applySilence(stopped)
        } catch {
            // Disconnect the device if its tap rejected the change.
            stop()
            throw error
        }
    }

    private func applySilence(_ silent: Bool) throws {
        if let tapID, let liveTapDescription {
            let description = silent ? Self.silentDescription(matching: liveTapDescription) : liveTapDescription
            try Self.updateTap(tapID, description: description, operation: "Could not change the system audio mute state")
        }
        resetRecoveryWindow(clearLevel: true)
        systemAudioLevelDB = -60
    }

    func resetRecoveryWindow(clearLevel: Bool = false) {
        automaticRecoveryAttempts = 0
        meterState.allowSignalToSettle(clearLevel: clearLevel)
    }

    func requestRestart() {
        automaticRecoveryAttempts = 0
        restartRequested = isActive
    }

    private func requestAutomaticRecovery(_ reason: String) {
        automaticRecoveryAttempts += 1
        restartRequested = true
        onAudioStalled?(reason)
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
        restartRequested = false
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
        if !isSilenced {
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
        restartRequested || !isPublishedDeviceAvailable() || outputDeviceChanged
    }

    private func hasExternalPlayback() -> Bool {
        var address = Self.globalAddress(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(Self.systemObject, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioObjectID>.stride else { return false }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        let result = processes.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(Self.systemObject, &address, 0, nil, &size, $0.baseAddress!)
        }
        guard result == noErr else { return false }
        let exclusions = Self.currentExclusions()
        for process in processes.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride)
            where !exclusions.processes.contains(process) {
            address = Self.globalAddress(kAudioProcessPropertyIsRunningOutput)
            var running: UInt32 = 0
            var bytes = UInt32(MemoryLayout.size(ofValue: running))
            guard AudioObjectGetPropertyData(process, &address, 0, nil, &bytes, &running) == noErr,
                  running != 0 else { continue }
            address = Self.globalAddress(kAudioProcessPropertyBundleID)
            var bundle: Unmanaged<CFString>?
            bytes = UInt32(MemoryLayout.size(ofValue: bundle))
            if AudioObjectGetPropertyData(process, &address, 0, nil, &bytes, &bundle) == noErr,
               let id = bundle?.takeRetainedValue() as String?, exclusions.bundleIDs.contains(id) { continue }
            return true
        }
        return false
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

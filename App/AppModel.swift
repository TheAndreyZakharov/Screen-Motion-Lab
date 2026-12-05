import AppKit
import AVFoundation
import Carbon.HIToolbox
import Combine
import CoreAudio
import CoreGraphics
import Darwin
import ScreenCaptureKit
import ServiceManagement
import UniformTypeIdentifiers

enum ShortcutAction: String, CaseIterable, Codable, Hashable, Identifiable {
    case startCapture
    case stopCapture
    case pauseCamera
    case resumeCamera
    case lockCamera
    case unlockCamera
    case zoomIn
    case zoomOut
    case showFullScreen
    case focusActiveWindow
    case toggleCameraMode
    case nextProfile
    case previousProfile
    case privacyShield
    case freezeFrame
    case resetCamera
    case toggleAllDisplays
    case toggleCursorFollowing
    case toggleBackgroundBlur
    case toggleEntireFrameBlur
    case toggleWebcam
    case toggleWebcamBlur
    case saveReplay
    case toggleMicrophoneMonitoring
    case toggleBroadcastMicrophoneMute
    case toggleBroadcastSystemAudioMute

    var id: String { rawValue }
    var title: String {
        switch self {
        case .startCapture: "Start capture"
        case .stopCapture: "Stop capture"
        case .pauseCamera: "Pause automatic camera"
        case .resumeCamera: "Resume automatic camera"
        case .lockCamera: "Lock camera position"
        case .unlockCamera: "Unlock camera position"
        case .zoomIn: "Zoom in"
        case .zoomOut: "Zoom out"
        case .showFullScreen: "Show full frame"
        case .focusActiveWindow: "Focus active window"
        case .toggleCameraMode: "Toggle automatic camera"
        case .nextProfile: "Next profile"
        case .previousProfile: "Previous profile"
        case .privacyShield: "Emergency privacy shield"
        case .freezeFrame: "Freeze / resume frame"
        case .resetCamera: "Reset camera position"
        case .toggleAllDisplays: "Toggle all monitors canvas"
        case .toggleCursorFollowing: "Toggle cursor following"
        case .toggleBackgroundBlur: "Toggle background blur"
        case .toggleEntireFrameBlur: "Toggle entire frame blur"
        case .toggleWebcam: "Toggle webcam"
        case .toggleWebcamBlur: "Toggle webcam blur"
        case .saveReplay: "Save replay clip"
        case .toggleMicrophoneMonitoring: "Listen to microphone"
        case .toggleBroadcastMicrophoneMute: "Mute broadcast microphone"
        case .toggleBroadcastSystemAudioMute: "Mute broadcast app audio"
        }
    }
}

struct ManualCaptureSource: Identifiable {
    enum Kind { case display, window }
    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
}

struct GlobalShortcut: Codable, Equatable, Identifiable {
    var action: ShortcutAction
    var keyCode: UInt32
    var modifiers: UInt32
    var isEnabled = true

    var id: ShortcutAction { action }
    static let macroKeys: [(code: UInt32, label: String)] = [
        (UInt32(kVK_F13), "F13"), (UInt32(kVK_F14), "F14"), (UInt32(kVK_F15), "F15"),
        (UInt32(kVK_F16), "F16"), (UInt32(kVK_F17), "F17"), (UInt32(kVK_F18), "F18"),
        (UInt32(kVK_F19), "F19"), (UInt32(kVK_F20), "F20")
    ]

    static func canRegister(keyCode: UInt32, modifiers: UInt32) -> Bool {
        modifiers != 0 || macroKeys.contains(where: { $0.code == keyCode })
    }

    var keyLabel: String {
        Self.macroKeys.first(where: { $0.code == keyCode })?.label ?? KeyCodeNames.name(for: keyCode)
    }
    var combinationLabel: String {
        var label = ""
        if modifiers & ShortcutModifier.control != 0 { label += "⌃" }
        if modifiers & ShortcutModifier.option != 0 { label += "⌥" }
        if modifiers & ShortcutModifier.shift != 0 { label += "⇧" }
        if modifiers & ShortcutModifier.command != 0 { label += "⌘" }
        return label + keyLabel
    }

    static let defaults: [GlobalShortcut] = [
        .init(action: .startCapture, keyCode: 5, modifiers: ShortcutModifier.standard),
        .init(action: .stopCapture, keyCode: 1, modifiers: ShortcutModifier.standard),
        .init(action: .pauseCamera, keyCode: 8, modifiers: ShortcutModifier.standard),
        .init(action: .resumeCamera, keyCode: 9, modifiers: ShortcutModifier.standard),
        .init(action: .lockCamera, keyCode: 37, modifiers: ShortcutModifier.standard),
        .init(action: .unlockCamera, keyCode: 32, modifiers: ShortcutModifier.standard),
        .init(action: .zoomIn, keyCode: 24, modifiers: ShortcutModifier.standard),
        .init(action: .zoomOut, keyCode: 27, modifiers: ShortcutModifier.standard),
        .init(action: .showFullScreen, keyCode: 3, modifiers: ShortcutModifier.standard),
        .init(action: .focusActiveWindow, keyCode: 13, modifiers: ShortcutModifier.standard),
        .init(action: .toggleCameraMode, keyCode: 46, modifiers: ShortcutModifier.standard),
        .init(action: .nextProfile, keyCode: 124, modifiers: ShortcutModifier.standard),
        .init(action: .previousProfile, keyCode: 123, modifiers: ShortcutModifier.standard),
        .init(action: .privacyShield, keyCode: 35, modifiers: ShortcutModifier.standard),
        .init(action: .freezeFrame, keyCode: 49, modifiers: ShortcutModifier.standard),
        .init(action: .resetCamera, keyCode: 15, modifiers: ShortcutModifier.standard),
        .init(action: .toggleAllDisplays, keyCode: 2, modifiers: ShortcutModifier.standard),
        .init(action: .toggleCursorFollowing, keyCode: 17, modifiers: ShortcutModifier.standard),
        .init(action: .toggleBackgroundBlur, keyCode: 11, modifiers: ShortcutModifier.standard),
        .init(action: .toggleEntireFrameBlur, keyCode: 14, modifiers: ShortcutModifier.standard),
        .init(action: .toggleWebcam, keyCode: 47, modifiers: ShortcutModifier.standard),
        .init(action: .toggleWebcamBlur, keyCode: 43, modifiers: ShortcutModifier.standard),
        .init(action: .saveReplay, keyCode: 7, modifiers: ShortcutModifier.standard, isEnabled: false),
        .init(action: .toggleMicrophoneMonitoring, keyCode: UInt32(kVK_F16), modifiers: 0, isEnabled: false),
        .init(action: .toggleBroadcastMicrophoneMute, keyCode: UInt32(kVK_F17), modifiers: 0, isEnabled: false),
        .init(action: .toggleBroadcastSystemAudioMute, keyCode: UInt32(kVK_F18), modifiers: 0, isEnabled: false)
    ]
}

struct AlwaysBlurredApplication: Codable, Equatable, Identifiable {
    let bundleIdentifier: String
    let name: String
    var id: String { bundleIdentifier }

    static let passwords = AlwaysBlurredApplication(bundleIdentifier: "com.apple.Passwords", name: "Passwords")
}

enum ShortcutModifier {
    static let control: UInt32 = 1 << 0
    static let option: UInt32 = 1 << 1
    static let shift: UInt32 = 1 << 2
    static let command: UInt32 = 1 << 3
    static let standard = control | option | command

    static func from(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.control) { result |= control }
        if flags.contains(.option) { result |= option }
        if flags.contains(.shift) { result |= shift }
        if flags.contains(.command) { result |= command }
        return result
    }
}

enum ShortcutRegistrationStatus: Equatable {
    case registered
    case disabled
    case conflict
    case unavailable

    var title: String {
        switch self {
        case .registered: "Active"
        case .disabled: "Off"
        case .conflict: "Conflict"
        case .unavailable: "Unavailable"
        }
    }
}

private enum KeyCodeNames {
    private static let names: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
        20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "Return", 37: "L", 38: "J",
        39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".",
        48: "Tab", 49: "Space", 50: "`", 51: "Delete", 53: "Escape", 96: "F5", 97: "F6", 98: "F7",
        99: "F3", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12", 115: "Home",
        116: "Page Up", 117: "Forward Delete", 118: "F4", 119: "End", 120: "F2", 121: "Page Down",
        122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑"
    ]

    static func name(for keyCode: UInt32) -> String { names[keyCode] ?? "Key \(keyCode)" }
}

private struct ShortcutDocument: Codable {
    var schemaVersion = 1
    var shortcuts: [GlobalShortcut]
}

@MainActor
private final class ShortcutSettingsStore: ObservableObject {
    @Published private(set) var shortcuts: [GlobalShortcut]
    private let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() {
        let supportRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let directory = supportRoot.appendingPathComponent("Screen Motion Lab", isDirectory: true)
        fileURL = directory.appendingPathComponent("shortcuts.json")
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? Data(contentsOf: fileURL),
           let document = try? decoder.decode(ShortcutDocument.self, from: data),
           document.schemaVersion == 1 {
            var saved: [ShortcutAction: GlobalShortcut] = [:]
            document.shortcuts.forEach { saved[$0.action] = $0 }
            shortcuts = ShortcutAction.allCases.map { action in
                saved[action] ?? GlobalShortcut.defaults.first(where: { $0.action == action })!
            }
        } else {
            shortcuts = GlobalShortcut.defaults
        }
    }

    func update(_ shortcut: GlobalShortcut) {
        guard let index = shortcuts.firstIndex(where: { $0.action == shortcut.action }) else { return }
        shortcuts[index] = shortcut
        persist()
    }

    func restoreDefaults() {
        shortcuts = GlobalShortcut.defaults
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(ShortcutDocument(shortcuts: shortcuts)).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Screen Motion Lab shortcut settings save failed: %@", error.localizedDescription)
        }
    }
}

enum CaptureStatus: Equatable {
    case idle
    case choosingSource
    case starting
    case live
    case sleeping
    case recovering
    case stopping
    case failed

    var title: String {
        switch self {
        case .idle: "Ready"
        case .choosingSource: "Choose a source"
        case .starting: "Starting capture"
        case .live: "Live capture"
        case .sleeping: "Suspended during sleep"
        case .recovering: "Restoring capture"
        case .stopping: "Stopping"
        case .failed: "Needs attention"
        }
    }
}

struct DiagnosticEntry: Codable, Equatable, Identifiable {
    var id = UUID()
    var timestamp = Date()
    var event: String
    var details: String?
}

private struct LaunchCaptureSource: Codable {
    enum Kind: String, Codable {
        case display
        case application
        case window
    }

    var kind: Kind
    var displayID: UInt32?
    var windowID: UInt32?
    var bundleIdentifier: String?
}

private actor AsyncOperationGate {
    private var isOccupied = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard isOccupied else {
            isOccupied = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            isOccupied = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

private enum OBSVirtualCameraRouteError: LocalizedError {
    case syphonClientUnavailable

    var errorDescription: String? {
        switch self {
        case .syphonClientUnavailable:
            "OBS is not connected to the Screen Motion Lab Syphon server. Add and select the Syphon Client source in OBS, then try again."
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    private static let sceneWindowAmbiguityMessage = "Several windows from the previously selected app are available. Choose the intended window to resume the scene."

    @Published private(set) var status: CaptureStatus = .idle
    @Published private(set) var sourceName = "No source selected"
    @Published private(set) var activeTargetWindowName = "No active app window"
    @Published private(set) var hasActiveStream = false
    @Published private(set) var errorMessage: String?
    private var lastRendererError: String?
    @Published private(set) var frameRate = 0
    @Published private(set) var outputFrameRate = 0
    @Published private(set) var hasFrame = false
    @Published private(set) var isShowingSourcePlaceholder = false
    @Published private(set) var droppedRenderFrames: UInt64 = 0
    @Published private(set) var frameLatencyMilliseconds: Double?
    @Published private(set) var processCPUPercent: Double = 0
    @Published private(set) var systemCPUPercent: Double?
    @Published private(set) var recentRenderSkips: UInt64 = 0
    @Published private(set) var processMemoryMegabytes: Double = 0
    @Published private(set) var outputSize = "—"
    @Published private(set) var sourceSize = "—"
    @Published private(set) var outputColorSpace: OutputColorSpace = .sRGB
    @Published private(set) var availableWindows: [WindowDescriptor] = []
    private var availableWindowFrames: [UInt32: CGRect] = [:]
    @Published private(set) var alwaysBlurredApplications: [AlwaysBlurredApplication] = [.passwords]
    private var alwaysBlurredWindowFrames: [UInt32: CGRect] = [:]
    @Published private(set) var availableDisplays: [DisplayDescriptor] = []
    @Published private(set) var manualSourcePickerPresented = false
    @Published private(set) var manualCaptureSources: [ManualCaptureSource] = []
    @Published private(set) var isLoadingManualSources = false
    private var manualSourceFilters: [String: SCContentFilter] = [:]
    private var manualSourceBundleIdentifiers: [String: String] = [:]
    @Published private(set) var isDisplayCaptureSource = false
    @Published private(set) var monitorSwitchStatus = "Monitor switching is locked to the selected display."
    @Published private(set) var availableMicrophones: [AudioInputDescriptor] = []
    @Published private(set) var audioRouteStatus: String?
    @Published private(set) var blurMasks: [NormalizedBlurMask] = []
    @Published private(set) var alwaysBlurMasks: [NormalizedBlurMask] = []
    @Published private(set) var privacyMasks: [NormalizedBlurMask] = []
    @Published private(set) var foregroundWindowRect: NormalizedBlurMask?
    @Published private(set) var privacyProtectionAvailable = true
    @Published private(set) var isolatedWindowCaptureActive = false
    @Published private(set) var recordingStatus: RecordingState = .idle
    @Published private(set) var lastRecordingURL: URL?
    @Published private(set) var isSyphonPublishing = false
    @Published private(set) var outputsSystemAudioToOBS = true
    @Published private(set) var obsSystemAudioVolumePercent = 100
    @Published private(set) var obsMicrophoneVolumePercent = 100
    @Published private(set) var obsMicrophoneChannelMode: OBSMicrophoneChannelMode = .stereo
    @Published private(set) var isSyphonRecoveryInProgress = false
    @Published private(set) var syphonClientConnected = false
    @Published private(set) var isVirtualCameraPublishing = false
    @Published private(set) var isVirtualCameraRecoveryInProgress = false
    @Published private(set) var isOBSVirtualCameraPublishing = false
    @Published private(set) var isOBSVirtualCameraStarting = false
    @Published private(set) var isEmergencyPrivacyShieldActive = false
    @Published private(set) var isEmergencyShortcutRegistered = false
    @Published private(set) var shortcutError: String?
    @Published private(set) var shortcutRegistration: [ShortcutAction: ShortcutRegistrationStatus] = [:]
    @Published private(set) var shortcuts = GlobalShortcut.defaults
    @Published private(set) var isCameraPaused = false
    @Published private(set) var isCameraLocked = false
    @Published private(set) var systemReduceMotionEnabled = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    @Published private(set) var isFrameFrozen = false
    @Published private(set) var isShortcutRecording = false
    @Published private(set) var inputMonitoringPermissionGranted = false
    @Published private(set) var screenCapturePermissionGranted = false
    @Published private(set) var fullScreenRecordingPermissionGranted = false
    @Published private(set) var screenCapturePermissionRestartNeeded = false
    private var captureAccessConfirmedThisLaunch = false
    private var didRequestFullScreenRecordingPermissionThisLaunch = false
    private var screenPermissionRecheckTask: Task<Void, Never>?
    private var screenPermissionRecheckDeadline: TimeInterval = 0
    private var startupCaptureWaitingForPermission = false
    private var lastCameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video)
    private static let capturePermissionMessage = "Screen Recording permission is not available yet. Check Screen & System Audio Recording in System Settings."
    @Published private(set) var clickMonitoringActive = false
    @Published private(set) var diagnosticEntries: [DiagnosticEntry] = []
    @Published var automaticallyStartCapture = (UserDefaults.standard.object(forKey: "screenMotionLab.automaticallyStartCapture") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(automaticallyStartCapture, forKey: "screenMotionLab.automaticallyStartCapture") }
    }
    @Published private(set) var loginItemStatus = SMAppService.mainApp.status
    var launchAtLoginRequested: Bool {
        loginItemStatus == .enabled || loginItemStatus == .requiresApproval
    }
    var loginItemStatusDescription: String {
        switch loginItemStatus {
        case .enabled: "Enabled in macOS Login Items."
        case .requiresApproval: "Approval is required in macOS Login Items."
        case .notRegistered: "The app will not launch when you sign in."
        case .notFound: "macOS could not find the app’s login item."
        @unknown default: "Login item status is unavailable."
        }
    }

    let frameBuffer = CapturedFrameBuffer()
    let outputFrameBuffer = CapturedFrameBuffer()
    let liveOverlaySources = LiveOverlaySources()
    let microphoneMonitor = MicrophoneMonitor()
    private let screenDeckPanel = ScreenDeckPanelController()
    private(set) lazy var replayBuffer = ReplayBuffer(frames: outputFrameBuffer)
    let configurationStore: ConfigurationStore
    let obsWebSocketClient: OBSWebSocketClient
    let obsSystemAudioBridge: OBSSystemAudioBridge
    let cameraExtensionManager: CameraExtensionManager
    private let captureOperationGate = AsyncOperationGate()

    private var captureController: ScreenCaptureController!
    private var webcamOnlyCaptureActive = false
    private var didHandleApplicationStartup = false
    private var renderEngine: SceneRenderEngine!
    private var recordingOutput: RecordingOutput!
    private var isFinalizingRecording = false
    private var virtualCameraOutput: VirtualCameraOutput?
    private var virtualCameraRecoveryTask: Task<Void, Never>?
    private var virtualCameraRecoveryGeneration: UInt64 = 0
    private var virtualCameraShouldPublish = false
    private var obsVirtualCameraTask: Task<Void, Never>?
    private var obsVirtualCameraGeneration: UInt64 = 0
    private var obsVirtualCameraStartedByApp = false
    private var syphonWasEnabledForOBSVirtualCamera = false
    private var syphonDisablePendingForOBSCamera = false
    private var virtualCameraFrameObserverID: UUID?
    private var outputFrameAvailabilityObserverID: UUID?
    private var pickerObserver: SharingPickerObserver!
    private var choosingSourceWhileCapturing = false
    private var restoringCaptureFromMenu = false
    private var configurationSubscription: AnyCancellable?
    private var lastAppliedCaptureSettings: SceneConfiguration
    private var blurModeBeforeEntireFrame: BlurMode = .off
    private static let alwaysBlurredApplicationsKey = "screenMotionLab.alwaysBlurredApplications"
    private static let automaticallyPublishSyphonKey = "screenMotionLab.automaticallyPublishSyphon"
    private static let outputsSystemAudioToOBSKey = "screenMotionLab.outputsSystemAudioToOBS"
    private static let obsSystemAudioVolumePercentKey = "screenMotionLab.obsSystemAudioVolumePercent"
    private static let obsMicrophoneVolumePercentKey = "screenMotionLab.obsMicrophoneVolumePercent"
    private static let obsMicrophoneChannelModeKey = "screenMotionLab.obsMicrophoneChannelMode"
    private var sourceFrame: CGRect?
    @Published private(set) var sourceDisplayID: CGDirectDisplayID?
    private var disconnectedDisplayID: CGDirectDisplayID?
    private var windowRefreshTask: Task<Void, Never>?
    private var isRefreshingWindowCatalog = false
    private var windowCatalogRefreshRequested = false
    private var windowCatalogRequestGeneration: UInt64 = 0
    private var windowCatalogErrorMessage: String?
    private var cameraTrackingTask: Task<Void, Never>?
    private var syphonClientMonitorTask: Task<Void, Never>?
    private var syphonRecoveryTask: Task<Void, Never>?
    private var syphonRecoveryGeneration: UInt64 = 0
    private var syphonShouldPublish = false
    @Published private(set) var automaticallyPublishSyphon = true
    private var syphonSafeFrameResumeTask: Task<Void, Never>?
    private var syphonSafeFrameRevision: UInt64 = 0
    private var syphonSafeFrameResumePending = false
    private var windowCatalogLoaded = false
    private var shortcutSettings: ShortcutSettingsStore!
    private var globalHotkeyManager: GlobalHotkeyManager!
    private var mouseClickMonitor: MouseClickMonitor!
    private var lastClickLocation: CGPoint?
    private var lastClickKind: Float = 0
    private var lastClickTime: CFTimeInterval = -1
    private var clickMonitorConfigurationKey: String?
    private var previousCameraCursorPoint: CGPoint?
    private var previousCameraCursorSampleTime: CFTimeInterval = 0
    private var cameraCursorVelocity = CGPoint.zero
    private var cameraCursorMovementStartedAt: CFTimeInterval?
    private var cameraCursorLastMovedAt: CFTimeInterval = 0
    private var cameraCursorOutsideDeadZone = false
    private var smoothedCursorPosition: CGPoint?
    private var lastCursorUpdateTime: CFTimeInterval = 0
    private var cameraHoldPose: CameraPose?
    private var lastActiveTargetBundleIdentifier: String?
    private var lastActiveTargetWindowID: UInt32?
    private var lastActiveTargetProcessIdentifier: pid_t?
    private var lastActiveWindowResolutionTime: CFTimeInterval = 0
    private var displayConfigurationObserver: NSObjectProtocol?
    private var applicationActivationObserver: NSObjectProtocol?
    private var workspaceLifecycleObservers: [NSObjectProtocol] = []
    private var audioDeviceObservers: [NSObjectProtocol] = []
    private var audioRouteRefreshTask: Task<Void, Never>?
    private var obsSystemAudioRecoveryTask: Task<Void, Never>?
    private var obsSystemAudioVolumeTask: Task<Void, Never>?
    private var obsMicrophoneVolumeTask: Task<Void, Never>?
    private var obsSystemAudioTapRefreshTask: Task<Void, Never>?
    private var obsSystemAudioRecoveryIsRunning = false
    private var isConfiguringSystemAudioForOBS = false
    private var needsOBSSystemAudioRefreshAfterConfiguration = false
    private var needsOBSSystemAudioTapRefreshAfterConfiguration = false
    private var shouldStopOBSAudioAfterConfiguration = false
    private var shouldRemoveOBSAudioInputsOnReconnect = false
    private let audioHardwareListenerQueue = DispatchQueue(label: "com.screenmotionlab.audio-hardware-events", qos: .utility)
    private var audioHardwareListenerRegistrations: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var selectedCaptureFilter: SCContentFilter?
    private var screenFilterBeforeWebcamOnly: SCContentFilter?
    private var captureSourceGeneration: UInt64 = 0
    private var captureSourceTransitionTask: Task<Void, Never>?
    private var captureSourceTransitionGeneration: UInt64 = 0
    private var selectedWindowResizeTask: Task<Void, Never>?
    private var shouldResumeAfterWake = false
    private var resumeSyphonAfterWake = false
    private var isSystemSleeping = false
    private var permissionRevocationStopInProgress = false
    private var wakeRecoveryTask: Task<Void, Never>?
    private var captureRecoveryTask: Task<Void, Never>?
    private var captureRecoveryAttempts = 0
    private var captureRecoveryGeneration: UInt64 = 0
    private var resumeSyphonAfterCaptureRecovery = false
    private var performanceMonitoringTask: Task<Void, Never>?
    private var memoryPressureSource: DispatchSourceMemoryPressure?
    private var pendingDisplayCandidateID: CGDirectDisplayID?
    private var pendingDisplayCandidateSince: TimeInterval = 0
    private var displaySwitchInProgress = false
    private(set) var isShuttingDown = false
    private var shutdownTask: Task<Void, Never>?

    private func withCaptureOperation<T>(_ operation: () async throws -> T) async throws -> T {
        await captureOperationGate.acquire()
        do {
            try Task.checkCancellation()
            let result = try await operation()
            await captureOperationGate.release()
            return result
        } catch {
            await captureOperationGate.release()
            throw error
        }
    }

    var isCapturing: Bool { hasActiveStream || status == .starting || status == .recovering }
    var activeTargetWindowID: UInt32? { lastActiveTargetWindowID }
    var isSyphonPublishingRequested: Bool { syphonShouldPublish }
    var isVirtualCameraPublishingRequested: Bool { virtualCameraShouldPublish }
    var isRecording: Bool {
        recordingStatus == .preparing || recordingStatus == .recording || recordingStatus == .finishing
    }

    private func makeVirtualCameraOutputIfNeeded() -> VirtualCameraOutput {
        if let virtualCameraOutput { return virtualCameraOutput }
        let output = VirtualCameraOutput()
        output.onRuntimeFailure = { [weak self] error in
            Task { @MainActor [weak self] in
                self?.handleVirtualCameraRuntimeFailure(error)
            }
        }
        virtualCameraOutput = output
        return output
    }

    func shutdown() async {
        if let shutdownTask {
            await shutdownTask.value
            return
        }
        isShuttingDown = true
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performShutdown()
        }
        shutdownTask = task
        await task.value
    }

    private func performShutdown() async {
        screenDeckPanel.close()
        microphoneMonitor.stop()
        await replayBuffer.shutdown()
        screenPermissionRecheckTask?.cancel()
        SCContentSharingPicker.shared.isActive = false
        if let pickerObserver { SCContentSharingPicker.shared.remove(pickerObserver) }
        liveOverlaySources.stop()
        captureSourceGeneration &+= 1
        windowCatalogRequestGeneration &+= 1
        captureSourceTransitionGeneration &+= 1
        captureSourceTransitionTask?.cancel()
        captureSourceTransitionTask = nil
        selectedWindowResizeTask?.cancel()
        selectedWindowResizeTask = nil
        captureRecoveryGeneration &+= 1
        syphonRecoveryGeneration &+= 1
        virtualCameraRecoveryGeneration &+= 1
        configurationSubscription?.cancel()
        configurationSubscription = nil
        configurationStore.flushPendingSave()
        wakeRecoveryTask?.cancel()
        wakeRecoveryTask = nil
        captureRecoveryTask?.cancel()
        captureRecoveryTask = nil
        syphonRecoveryTask?.cancel()
        syphonRecoveryTask = nil
        syphonSafeFrameResumeTask?.cancel()
        syphonSafeFrameResumeTask = nil
        syphonSafeFrameResumePending = false
        virtualCameraRecoveryTask?.cancel()
        virtualCameraRecoveryTask = nil
        windowRefreshTask?.cancel()
        windowRefreshTask = nil
        isRefreshingWindowCatalog = false
        cameraTrackingTask?.cancel()
        cameraTrackingTask = nil
        syphonClientMonitorTask?.cancel()
        syphonClientMonitorTask = nil
        audioRouteRefreshTask?.cancel()
        audioRouteRefreshTask = nil
        obsSystemAudioRecoveryTask?.cancel()
        obsSystemAudioRecoveryTask = nil
        obsSystemAudioVolumeTask?.cancel()
        obsSystemAudioVolumeTask = nil
        obsMicrophoneVolumeTask?.cancel()
        obsMicrophoneVolumeTask = nil
        obsSystemAudioTapRefreshTask?.cancel()
        obsSystemAudioTapRefreshTask = nil
        performanceMonitoringTask?.cancel()
        performanceMonitoringTask = nil
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        if let displayConfigurationObserver {
            NotificationCenter.default.removeObserver(displayConfigurationObserver)
            self.displayConfigurationObserver = nil
        }
        if let applicationActivationObserver {
            NotificationCenter.default.removeObserver(applicationActivationObserver)
            self.applicationActivationObserver = nil
        }
        workspaceLifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        workspaceLifecycleObservers.removeAll()
        audioDeviceObservers.forEach { NotificationCenter.default.removeObserver($0) }
        audioDeviceObservers.removeAll()
        for registration in audioHardwareListenerRegistrations {
            var address = registration.0
            _ = AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                audioHardwareListenerQueue,
                registration.1
            )
        }
        audioHardwareListenerRegistrations.removeAll()
        isEmergencyPrivacyShieldActive = true
        renderEngine.setEmergencyPrivacyShield(true)
        outputFrameBuffer.clear()
        updateRenderer()
        mouseClickMonitor.stop()
        clickMonitoringActive = false
        globalHotkeyManager.unregisterAll()

        obsVirtualCameraGeneration &+= 1
        let pendingOBSCameraTask = obsVirtualCameraTask
        pendingOBSCameraTask?.cancel()
        obsVirtualCameraTask = nil
        await pendingOBSCameraTask?.value
        if isOBSVirtualCameraPublishing || obsVirtualCameraStartedByApp {
            do {
                try await obsWebSocketClient.stopVirtualCamera()
            } catch {
                recordDiagnostic("OBS virtual camera shutdown failed", details: error.localizedDescription)
            }
        }
        obsVirtualCameraStartedByApp = false
        isOBSVirtualCameraPublishing = false
        isOBSVirtualCameraStarting = false
        if syphonWasEnabledForOBSVirtualCamera {
            syphonWasEnabledForOBSVirtualCamera = false
            setSyphonPublishing(false)
        }
        setSyphonPublishing(false)
        setVirtualCameraPublishing(false)
        virtualCameraOutput?.stop()
        if isRecording { await stopRecording() }
        status = .stopping
        do {
            try await withCaptureOperation {
                try await captureController.stop(hideOutput: true)
            }
        } catch {
            recordDiagnostic("Capture shutdown failed", details: error.localizedDescription)
        }
        status = .idle
        isDisplayCaptureSource = false
        sourceDisplayID = nil

        shouldStopOBSAudioAfterConfiguration = false
        needsOBSSystemAudioRefreshAfterConfiguration = false
        needsOBSSystemAudioTapRefreshAfterConfiguration = false
        obsWebSocketClient.disconnect()
        obsSystemAudioBridge.stop()
        frameBuffer.clear()
        outputFrameBuffer.clear()
        selectedCaptureFilter = nil
        sourceFrame = nil
        hasActiveStream = false
    }

    func configureSystemAudioForOBS() async {
        guard !isShuttingDown, outputsSystemAudioToOBS else { return }
        guard !isConfiguringSystemAudioForOBS else {
            needsOBSSystemAudioRefreshAfterConfiguration = true
            return
        }
        guard !obsSystemAudioRecoveryIsRunning else {
            needsOBSSystemAudioRefreshAfterConfiguration = true
            return
        }
        if !obsWebSocketClient.isConnected {
            do {
                _ = try obsSystemAudioBridge.start()
                obsSystemAudioBridge.report("Local audio device is ready. In OBS, add Audio Input Capture and select Screen Motion Lab System Audio.")
            } catch {
                obsSystemAudioBridge.report("Local audio device could not start: \(error.localizedDescription)", isError: true)
            }
            return
        }
        isConfiguringSystemAudioForOBS = true
        defer {
            isConfiguringSystemAudioForOBS = false
            if shouldStopOBSAudioAfterConfiguration {
                shouldStopOBSAudioAfterConfiguration = false
                needsOBSSystemAudioRefreshAfterConfiguration = false
                needsOBSSystemAudioTapRefreshAfterConfiguration = false
                Task { @MainActor [weak self] in await self?.stopSystemAudioForOBS() }
            } else if needsOBSSystemAudioTapRefreshAfterConfiguration {
                needsOBSSystemAudioTapRefreshAfterConfiguration = false
                needsOBSSystemAudioRefreshAfterConfiguration = false
                scheduleOBSSystemAudioTapRefresh()
            } else if needsOBSSystemAudioRefreshAfterConfiguration {
                needsOBSSystemAudioRefreshAfterConfiguration = false
                scheduleOBSSystemAudioRecovery()
            }
        }
        do {
            let deviceUID = try obsSystemAudioBridge.start()
            obsSystemAudioBridge.markManagedOBSInputsExist(true)
            try await syncOBSAudioInputs(systemDeviceUID: deviceUID)
            shouldRemoveOBSAudioInputsOnReconnect = false
            obsSystemAudioBridge.report(obsSystemAudioBridge.includesMicrophone
                ? "System audio and the selected microphone are routed to the selected OBS scene."
                : "System audio is routed to the selected OBS scene.")
        } catch {
            obsSystemAudioBridge.report("OBS system audio setup failed: \(error.localizedDescription)", isError: true)
        }
    }

    func setOBSIncludesMicrophone(_ includesMicrophone: Bool) async {
        obsSystemAudioBridge.includesMicrophone = includesMicrophone
        guard outputsSystemAudioToOBS, obsWebSocketClient.isConnected else { return }
        await configureSystemAudioForOBS()
    }

    func setOBSSystemAudioOutputEnabled(_ enabled: Bool) {
        guard outputsSystemAudioToOBS != enabled else {
            if enabled, obsWebSocketClient.isConnected, !obsSystemAudioBridge.isActive {
                Task { await configureSystemAudioForOBS() }
            }
            return
        }
        outputsSystemAudioToOBS = enabled
        UserDefaults.standard.set(enabled, forKey: Self.outputsSystemAudioToOBSKey)
        if enabled {
            Task { await configureSystemAudioForOBS() }
        } else {
            obsSystemAudioVolumeTask?.cancel()
            obsSystemAudioVolumeTask = nil
            Task { await stopSystemAudioForOBS() }
        }
    }

    func setOBSSystemAudioVolumePercent(_ percent: Int) {
        let clamped = min(max(percent, 0), 200)
        guard obsSystemAudioVolumePercent != clamped else { return }
        obsSystemAudioVolumePercent = clamped
        UserDefaults.standard.set(clamped, forKey: Self.obsSystemAudioVolumePercentKey)
        obsSystemAudioVolumeTask?.cancel()
        guard outputsSystemAudioToOBS, obsSystemAudioBridge.isActive, obsWebSocketClient.isConnected else { return }
        obsSystemAudioVolumeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self, self.outputsSystemAudioToOBS else { return }
            do {
                try await self.obsWebSocketClient.setSystemAudioInputVolume(Double(clamped) / 100)
            } catch {
                self.obsSystemAudioBridge.report("Could not change OBS audio volume: \(error.localizedDescription)", isError: true)
            }
            self.obsSystemAudioVolumeTask = nil
        }
    }

    func setOBSMicrophoneVolumePercent(_ percent: Int) {
        let clamped = min(max(percent, 0), 200)
        guard obsMicrophoneVolumePercent != clamped else { return }
        obsMicrophoneVolumePercent = clamped
        UserDefaults.standard.set(clamped, forKey: Self.obsMicrophoneVolumePercentKey)
        obsMicrophoneVolumeTask?.cancel()
        guard outputsSystemAudioToOBS, obsSystemAudioBridge.includesMicrophone,
              obsSystemAudioBridge.isActive, obsWebSocketClient.isConnected else { return }
        obsMicrophoneVolumeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self, self.outputsSystemAudioToOBS,
                  self.obsSystemAudioBridge.includesMicrophone else { return }
            do {
                try await self.obsWebSocketClient.setMicrophoneInputVolume(Double(clamped) / 100)
            } catch {
                self.obsSystemAudioBridge.report("Could not change microphone volume: \(error.localizedDescription)", isError: true)
            }
            self.obsMicrophoneVolumeTask = nil
        }
    }

    func setOBSMicrophoneChannelMode(_ mode: OBSMicrophoneChannelMode) {
        guard obsMicrophoneChannelMode != mode else { return }
        obsMicrophoneChannelMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: Self.obsMicrophoneChannelModeKey)
        guard outputsSystemAudioToOBS, obsSystemAudioBridge.includesMicrophone,
              obsWebSocketClient.isConnected else { return }
        Task { await configureSystemAudioForOBS() }
    }

    private func syncOBSAudioInputs(systemDeviceUID: String) async throws {
        let microphoneDeviceUID: String?
        if obsSystemAudioBridge.includesMicrophone {
            let requestedID = configurationStore.scene.microphoneDeviceID
            microphoneDeviceUID = requestedID.flatMap { id in
                availableMicrophones.contains(where: { $0.id == id }) ? id : nil
            } ?? "default"
        } else {
            microphoneDeviceUID = nil
        }
        try await obsWebSocketClient.configureSystemAudioInput(
            deviceUID: systemDeviceUID,
            microphoneDeviceUID: microphoneDeviceUID,
            microphoneChannelMode: obsMicrophoneChannelMode
        )
        try await obsWebSocketClient.setSystemAudioInputVolume(Double(obsSystemAudioVolumePercent) / 100)
        if microphoneDeviceUID != nil {
            try await obsWebSocketClient.setMicrophoneInputVolume(Double(obsMicrophoneVolumePercent) / 100)
        }
    }

    private func cleanupOBSAudioInputsAfterRecoveryFailure() async {
        guard obsSystemAudioBridge.hasManagedOBSInputs else { return }
        guard obsWebSocketClient.isConnected else {
            shouldRemoveOBSAudioInputsOnReconnect = true
            return
        }
        do {
            try await obsWebSocketClient.removeScreenMotionAudioInputs()
            obsSystemAudioBridge.markManagedOBSInputsExist(false)
            shouldRemoveOBSAudioInputsOnReconnect = false
        } catch {
            shouldRemoveOBSAudioInputsOnReconnect = true
            recordDiagnostic("OBS audio source cleanup deferred", details: error.localizedDescription)
        }
    }

    func stopSystemAudioForOBS() async {
        if isConfiguringSystemAudioForOBS || obsSystemAudioRecoveryIsRunning {
            shouldStopOBSAudioAfterConfiguration = true
            obsSystemAudioRecoveryTask?.cancel()
            obsSystemAudioTapRefreshTask?.cancel()
            obsSystemAudioBridge.report("Stopping the audio route after the OBS source update completes…")
            return
        }
        obsSystemAudioRecoveryTask?.cancel()
        obsSystemAudioRecoveryTask = nil
        obsSystemAudioTapRefreshTask?.cancel()
        obsSystemAudioTapRefreshTask = nil
        needsOBSSystemAudioRefreshAfterConfiguration = false
        needsOBSSystemAudioTapRefreshAfterConfiguration = false
        var removalError: String?
        if obsWebSocketClient.isConnected {
            do {
                try await obsWebSocketClient.removeScreenMotionAudioInputs()
                obsSystemAudioBridge.markManagedOBSInputsExist(false)
            } catch {
                removalError = error.localizedDescription
            }
        } else {
            removalError = "OBS is disconnected; cleanup will retry when it reconnects."
        }
        shouldRemoveOBSAudioInputsOnReconnect = removalError != nil
        obsSystemAudioBridge.stop()
        if let removalError {
            obsSystemAudioBridge.report("The local audio route stopped, but OBS could not remove its sources: \(removalError)", isError: true)
        } else {
            obsSystemAudioBridge.report("The local audio route stopped and its OBS sources were removed.")
        }
    }

    init() {
        configurationStore = ConfigurationStore()
        outputsSystemAudioToOBS = UserDefaults.standard.object(forKey: Self.outputsSystemAudioToOBSKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: Self.outputsSystemAudioToOBSKey)
        obsSystemAudioVolumePercent = UserDefaults.standard.object(forKey: Self.obsSystemAudioVolumePercentKey) == nil
            ? 100
            : min(max(UserDefaults.standard.integer(forKey: Self.obsSystemAudioVolumePercentKey), 0), 200)
        obsMicrophoneVolumePercent = UserDefaults.standard.object(forKey: Self.obsMicrophoneVolumePercentKey) == nil
            ? 100
            : min(max(UserDefaults.standard.integer(forKey: Self.obsMicrophoneVolumePercentKey), 0), 200)
        obsMicrophoneChannelMode = OBSMicrophoneChannelMode(
            rawValue: UserDefaults.standard.string(forKey: Self.obsMicrophoneChannelModeKey) ?? ""
        ) ?? .stereo
        automaticallyPublishSyphon = UserDefaults.standard.object(forKey: Self.automaticallyPublishSyphonKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: Self.automaticallyPublishSyphonKey)
        if let data = UserDefaults.standard.data(forKey: Self.alwaysBlurredApplicationsKey),
           let saved = try? JSONDecoder().decode([AlwaysBlurredApplication].self, from: data) {
            alwaysBlurredApplications = [.passwords] + saved.filter {
                $0.bundleIdentifier != AlwaysBlurredApplication.passwords.bundleIdentifier
                    && !$0.bundleIdentifier.isEmpty
            }
        }
        let includeOwnWindowsMigrationKey = "screenMotionLab.includeOwnWindowsMigrationV1"
        if !UserDefaults.standard.bool(forKey: includeOwnWindowsMigrationKey) {
            configurationStore.includeOwnWindowsInSavedProfiles()
            configurationStore.flushPendingSave()
            UserDefaults.standard.set(true, forKey: includeOwnWindowsMigrationKey)
        }
        obsWebSocketClient = OBSWebSocketClient()
        obsSystemAudioBridge = OBSSystemAudioBridge()
        let extensionManager = CameraExtensionManager.shared
        cameraExtensionManager = extensionManager
        let extensionAvailabilityRevision = extensionManager.currentAvailabilityRevision
        Task { @MainActor in
            let isAvailable = await Task.detached(priority: .utility) {
                VirtualCameraOutput.isDeviceAvailable
            }.value
            extensionManager.refreshDetectedAvailability(isAvailable, revision: extensionAvailabilityRevision)
        }
        shortcutSettings = ShortcutSettingsStore()
        shortcuts = shortcutSettings.shortcuts
        lastAppliedCaptureSettings = configurationStore.scene
        recordDiagnostic("Application started")
        obsWebSocketClient.onDiagnostic = { [weak self] event, details in
            guard let self, !self.isShuttingDown else { return }
            self.recordDiagnostic(event, details: details)
            guard event == "OBS WebSocket connected" || event == "OBS WebSocket reconnected" else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }
                if self.shouldRemoveOBSAudioInputsOnReconnect
                    || (!self.obsSystemAudioBridge.isActive && self.obsSystemAudioBridge.hasManagedOBSInputs) {
                    do {
                        try await self.obsWebSocketClient.removeScreenMotionAudioInputs()
                        guard !self.isShuttingDown else { return }
                        self.shouldRemoveOBSAudioInputsOnReconnect = false
                        self.obsSystemAudioBridge.markManagedOBSInputsExist(false)
                        self.obsSystemAudioBridge.report("The local route is stopped; stale OBS audio sources were removed.")
                    } catch {
                        self.obsSystemAudioBridge.report("OBS audio source cleanup is still pending: \(error.localizedDescription)", isError: true)
                    }
                }
                guard self.outputsSystemAudioToOBS else { return }
                if !self.obsSystemAudioBridge.isActive {
                    await self.configureSystemAudioForOBS()
                    return
                }
                guard let deviceUID = self.obsSystemAudioBridge.deviceUID else { return }
                do {
                    try await self.syncOBSAudioInputs(systemDeviceUID: deviceUID)
                    guard !self.isShuttingDown else { return }
                    self.obsSystemAudioBridge.report("OBS audio sources were restored in the selected scene.")
                    self.recordDiagnostic("OBS system audio source restored")
                } catch {
                    self.obsSystemAudioBridge.report("OBS reconnected, but its audio sources could not be restored: \(error.localizedDescription)", isError: true)
                    self.recordDiagnostic("OBS audio source recovery failed", details: error.localizedDescription)
                }
            }
        }
        outputSize = "\(configurationStore.scene.outputWidth) × \(configurationStore.scene.outputHeight)"
        outputColorSpace = configurationStore.scene.activeOutputColorSpace
        refreshAvailableMicrophones()
        refreshScreenCapturePermission()
        refreshAvailableDisplays()
        renderEngine = SceneRenderEngine(sourceFrames: frameBuffer, outputFrames: outputFrameBuffer)
        renderEngine.setLiveOverlaySources(liveOverlaySources)
        liveOverlaySources.onContentChanged = { [weak renderEngine = renderEngine] in
            renderEngine?.requestLiveOverlayRender()
        }
        liveOverlaySources.onCameraFrame = { [weak self] frame in
            Task { @MainActor [weak self] in
                guard let self, self.webcamOnlyCaptureActive, !self.isShuttingDown,
                      self.liveOverlaySources.cameraPreview(for: nil).0 === frame else { return }
                self.frameBuffer.publish(frame)
                if !self.hasActiveStream {
                    self.hasActiveStream = true
                    self.status = .live
                    self.renderEngine.setCaptureActive(true)
                    self.startPerformanceMonitoring()
                    if self.configurationStore.scene.enabledCameraSources.contains(where: {
                        if case .window = $0 { return true }
                        return false
                    }) { self.startWindowRefreshIfNeeded() }
                }
                let size = "\(CVPixelBufferGetWidth(frame)) × \(CVPixelBufferGetHeight(frame))"
                if self.sourceSize != size { self.sourceSize = size }
            }
        }
        liveOverlaySources.onCameraAccessDenied = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.errorMessage = "Allow camera access in macOS System Settings to use the webcam."
                self.invalidateFailedWebcamOnlyOutput()
            }
        }
        liveOverlaySources.onCameraUnavailable = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.errorMessage = "No camera is available. Connect a webcam or select a different camera."
                self.invalidateFailedWebcamOnlyOutput()
            }
        }
        configureLiveOverlays(configurationStore.scene)
        renderEngine.setSystemReduceMotionEnabled(systemReduceMotionEnabled)
        let memoryPressureSource = DispatchSource.makeMemoryPressureSource(
            eventMask: [.warning, .critical],
            queue: DispatchQueue.global(qos: .utility)
        )
        guard let activeRenderEngine = renderEngine else { return }
        memoryPressureSource.setEventHandler { [weak self, weak memoryPressureSource] in
            guard let memoryPressureSource else { return }
            let event = memoryPressureSource.data
            activeRenderEngine.handleMemoryPressure(isCritical: event.contains(.critical))
            Task { @MainActor [weak self] in
                self?.virtualCameraOutput?.handleMemoryPressure()
            }
            guard let self else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }
                self.recordDiagnostic(
                    event.contains(.critical) ? "Critical memory pressure" : "Memory pressure",
                    details: "Released reusable GPU textures and excess output-pool buffers; capture and outputs remain active."
                )
            }
        }
        self.memoryPressureSource = memoryPressureSource
        memoryPressureSource.activate()
        if let renderingError = renderEngine.renderingError(for: configurationStore.scene) {
            lastRendererError = renderingError
            errorMessage = renderingError
            recordDiagnostic("Renderer initialization failed", details: renderingError)
        }
        renderEngine.onOutputRenderFailure = { [weak self] message in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastRendererError = message
                if self.syphonShouldPublish {
                    self.suspendSyphonForSafeFrameRefresh()
                    self.errorMessage = "Syphon is waiting for a safe frame after an output rendering failure: \(message)"
                } else {
                    self.errorMessage = "Output rendering failed: \(message)"
                }
                self.recordDiagnostic("Output rendering failed", details: message)
            }
        }
        virtualCameraFrameObserverID = outputFrameBuffer.addFrameObserver { [weak self] snapshot in
            self?.virtualCameraOutput?.publish(snapshot)
        }
        outputFrameAvailabilityObserverID = outputFrameBuffer.addAvailabilityObserver { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let snapshot = self.outputFrameBuffer.latest
                let latestFrameIsAvailable = snapshot.pixelBuffer != nil
                if snapshot.isSourcePlaceholder != self.isShowingSourcePlaceholder {
                    self.isShowingSourcePlaceholder = snapshot.isSourcePlaceholder
                }
                if self.hasFrame != latestFrameIsAvailable {
                    self.hasFrame = latestFrameIsAvailable
                }
                self.resumeSyphonAfterSafeFrameRefreshIfReady()
                self.updateReplayCapture()
            }
        }
        updateRenderer()
        let recorder = RecordingOutput(frameBuffer: outputFrameBuffer)
        recordingOutput = recorder
        recorder.onStateChange = { [weak self] state in
            Task { @MainActor in
                self?.recordingStatus = state
                if case .failed(let message) = state {
                    self?.errorMessage = message
                    self?.recordDiagnostic("Recording failed", details: message)
                }
                if state == .recording { self?.recordDiagnostic("Recording started") }
            }
        }
        let controller = ScreenCaptureController(frameBuffer: frameBuffer)
        captureController = controller
        displayConfigurationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshAvailableDisplays() }
        }
        applicationActivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleApplicationActivation() }
        }
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        workspaceLifecycleObservers.append(workspaceNotifications.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown else { return }
                let enabled = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                guard self.systemReduceMotionEnabled != enabled else { return }
                self.systemReduceMotionEnabled = enabled
                self.renderEngine.setSystemReduceMotionEnabled(enabled)
            }
        })
        workspaceLifecycleObservers.append(workspaceNotifications.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isShuttingDown, self.hasActiveStream else { return }
                self.refreshActiveTargetWindowIfNeeded(force: true)
                Task { await self.refreshAvailableWindows(force: true) }
                self.synchronizeClickMonitor(for: self.configurationStore.scene)
                self.startCameraTrackingIfNeeded()
                self.updateCameraTarget()
            }
        })
        workspaceLifecycleObservers.append(workspaceNotifications.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.handleSystemWillSleep() }
        })
        workspaceLifecycleObservers.append(workspaceNotifications.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleSystemDidWake() }
        })
        workspaceLifecycleObservers.append(workspaceNotifications.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  application.bundleIdentifier == "com.obsproject.obs-studio" else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.scheduleOBSSystemAudioTapRefresh()
                if self.outputsSystemAudioToOBS,
                   !self.obsWebSocketClient.isConnected,
                   self.obsWebSocketClient.localOBSWebSocketServerIsEnabled {
                    await self.obsWebSocketClient.connect(password: self.obsWebSocketClient.savedPassword)
                }
            }
        })
        configurationSubscription = configurationStore.$scene
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] scene in
                Task { @MainActor [weak self] in
                    guard let self, !self.isShuttingDown else { return }
                    let previous = self.lastAppliedCaptureSettings
                    self.lastAppliedCaptureSettings = scene
                    self.updateReplayCapture()
                    if previous.microphoneDeviceID != scene.microphoneDeviceID {
                        self.microphoneMonitor.stop()
                    }
                    if previous.webcam.enabled != scene.webcam.enabled
                        || previous.webcam.deviceID != scene.webcam.deviceID
                        || previous.webcamOnly != scene.webcamOnly
                        || previous.enabledCameraSources != scene.enabledCameraSources
                        || (!scene.enabledCameraSources.isEmpty && previous.trackedWindows != scene.trackedWindows)
                        || previous.webOverlays != scene.webOverlays
                        || previous.outputWidth != scene.outputWidth
                        || previous.outputHeight != scene.outputHeight {
                        self.configureLiveOverlays(scene)
                    }
                    if previous.selectedWindowID != scene.selectedWindowID,
                       scene.selectedWindowID != nil,
                       self.errorMessage == Self.sceneWindowAmbiguityMessage {
                        self.errorMessage = nil
                    }
                    self.outputColorSpace = scene.activeOutputColorSpace
                    self.synchronizeClickMonitor(for: scene)
                    let sceneCaptureFilterChanged = previous.excludeOwnWindows != scene.excludeOwnWindows
                        || previous.sceneMode != scene.sceneMode
                        || (scene.sceneMode == .selectedWindowOnBackground && previous.selectedWindowID != scene.selectedWindowID)
                    let outputCaptureSettingsChanged = previous.outputFramesPerSecond != scene.outputFramesPerSecond
                        || previous.captureResolutionLimit != scene.captureResolutionLimit
                        || previous.capturesSystemAudio != scene.capturesSystemAudio
                        || previous.capturesMicrophone != scene.capturesMicrophone
                        || previous.microphoneDeviceID != scene.microphoneDeviceID
                        || previous.capturesNativeCursor != scene.capturesNativeCursor
                        || previous.outputColorSpace != scene.outputColorSpace
                    let allDisplaysCaptureChanged = previous.capturesAllDisplays != scene.capturesAllDisplays
                    if self.hasActiveStream,
                       (previous.capturesAllDisplays || scene.capturesAllDisplays),
                       (allDisplaysCaptureChanged || sceneCaptureFilterChanged || outputCaptureSettingsChanged) {
                        await self.restartCaptureForDisplayArrangement()
                        return
                    }
                    if previous.outputFramesPerSecond != scene.outputFramesPerSecond,
                       self.isVirtualCameraPublishing {
                        self.virtualCameraOutput?.setFrameRate(scene.outputFramesPerSecond)
                    }
                    do {
                        if sceneCaptureFilterChanged {
                            self.suspendSyphonForSafeFrameRefresh()
                            self.isolatedWindowCaptureActive = false
                            self.privacyProtectionAvailable = false
                            self.foregroundWindowRect = nil
                            self.outputFrameBuffer.clear()
                            self.updateRenderer()
                        }
                        if previous.outputWidth != scene.outputWidth || previous.outputHeight != scene.outputHeight {
                            self.outputSize = "\(scene.outputWidth) × \(scene.outputHeight)"
                        }
                        if outputCaptureSettingsChanged || sceneCaptureFilterChanged {
                            try await self.withCaptureOperation {
                                guard !self.isShuttingDown else { throw CancellationError() }
                                if outputCaptureSettingsChanged {
                                    try await self.captureController.updateOutput(
                                        framesPerSecond: scene.outputFramesPerSecond,
                                        maximumCaptureDimension: scene.captureResolutionLimit.rawValue,
                                        capturesSystemAudio: scene.capturesSystemAudio,
                                        capturesMicrophone: scene.capturesMicrophone,
                                        microphoneDeviceID: self.effectiveMicrophoneDeviceID(for: scene),
                                        showsCursor: scene.capturesNativeCursor,
                                        outputColorSpace: scene.activeOutputColorSpace
                                    )
                                }
                                if sceneCaptureFilterChanged {
                                    let windowID = scene.sceneMode == .selectedWindowOnBackground ? scene.selectedWindowID : nil
                                    try await self.captureController.updateSceneCapture(
                                        windowID: windowID,
                                        excludeOwnApplication: scene.excludeOwnWindows
                                    )
                                    if self.hasActiveStream {
                                        self.isolatedWindowCaptureActive = scene.sceneMode == .selectedWindowOnBackground
                                            && scene.selectedWindowID != nil
                                    }
                                }
                            }
                        }
                        guard !self.isShuttingDown else { return }
                        self.startWindowRefreshIfNeeded()
                        self.startCameraTrackingIfNeeded()
                        self.updateBlurMasks()
                        if previous.microphoneDeviceID != scene.microphoneDeviceID,
                           self.obsSystemAudioBridge.isActive,
                           self.obsSystemAudioBridge.includesMicrophone,
                           self.obsWebSocketClient.isConnected,
                           let deviceUID = self.obsSystemAudioBridge.deviceUID {
                            try await self.syncOBSAudioInputs(systemDeviceUID: deviceUID)
                            guard !self.isShuttingDown else { return }
                        }
                    } catch {
                        guard !self.isShuttingDown else { return }
                        self.errorMessage = error.localizedDescription
                        if previous.outputColorSpace != scene.outputColorSpace {
                            self.configurationStore.scene.outputColorSpace = previous.outputColorSpace
                        }
                    }
                }
            }
        controller.onStateChange = { [weak self, weak controller] state, generation in
            Task { @MainActor in
                guard let self, let controller,
                      controller.currentStreamGeneration == generation else { return }
                self.handleCaptureState(state)
            }
        }
        controller.onFrame = { [weak self] width, height, frameRate in
            Task { @MainActor in
                self?.handleFrame(width: width, height: height, frameRate: frameRate)
            }
        }
        controller.onAudioSample = { [weak recorder, replayAudio = replayBuffer.audio] outputType, sampleBuffer in
            let source: RecordingAudioSource = outputType == .audio ? .system : .microphone
            recorder?.appendAudio(sampleBuffer, source: source)
            replayAudio.append(sampleBuffer, source: source)
        }
        pickerObserver = SharingPickerObserver(model: self)
        SCContentSharingPicker.shared.add(pickerObserver)
        let hotkeyManager = GlobalHotkeyManager()
        hotkeyManager.onAction = { [weak self] action in
            DispatchQueue.main.async { [weak self] in
                Task { @MainActor [weak self] in self?.performShortcut(action) }
            }
        }
        globalHotkeyManager = hotkeyManager
        refreshShortcutRegistration()
        inputMonitoringPermissionGranted = CGPreflightListenEventAccess()
        let clickMonitor = MouseClickMonitor()
        mouseClickMonitor = clickMonitor
        clickMonitor.onClick = { [weak self] location, kind in
            DispatchQueue.main.async { [weak self] in
                self?.lastClickLocation = location
                self?.lastClickKind = kind
                self?.lastClickTime = CACurrentMediaTime()
            }
        }
        startPerformanceMonitoring()
        observeAudioDeviceChanges()
        observeAudioHardwareChanges()
        if automaticallyPublishSyphon { setSyphonPublishing(true) }
        if configurationStore.scene.webcamOnly {
            Task { @MainActor [weak self] in await self?.startWebcamOnlyCapture() }
        }
    }

    private static func systemCPUTicks() -> [UInt32]? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return [ticks.0, ticks.1, ticks.2, ticks.3]
    }

    func updateReplayCapture() {
        guard !isShuttingDown else { return }
        replayBuffer.update(
            live: !isSystemSleeping && status != .stopping
                && ((hasActiveStream && hasFrame) || isShowingSourcePlaceholder),
            scene: configurationStore.scene
        )
    }

    func openScreenDeck() {
        guard !isShuttingDown else { return }
        screenDeckPanel.show(model: self)
    }

    func startMicrophoneMonitoring() async {
        guard !isShuttingDown else { return }
        await microphoneMonitor.start(deviceUID: configurationStore.scene.microphoneDeviceID)
    }

    var canMuteBroadcastMicrophone: Bool {
        outputsSystemAudioToOBS && obsSystemAudioBridge.includesMicrophone
            && obsWebSocketClient.isConnected && obsWebSocketClient.microphoneIsMuted != nil
    }

    func toggleBroadcastMicrophoneMute() {
        guard canMuteBroadcastMicrophone else {
            recordDiagnostic("Microphone mute unavailable", details: "Connect OBS and add the managed microphone source.")
            return
        }
        Task { @MainActor [weak self] in
            guard let self, !self.isShuttingDown, self.canMuteBroadcastMicrophone else { return }
            do {
                try await self.obsWebSocketClient.toggleManagedMicrophoneMute()
            } catch {
                self.obsSystemAudioBridge.report("Could not mute or unmute the OBS microphone: \(error.localizedDescription)", isError: true)
                self.errorMessage = error.localizedDescription
                self.recordDiagnostic("Broadcast microphone mute failed", details: error.localizedDescription)
            }
        }
    }

    func toggleBroadcastSystemAudioMute() {
        guard !isShuttingDown else { return }
        do {
            try obsSystemAudioBridge.setMuted(!obsSystemAudioBridge.isMuted)
        } catch {
            obsSystemAudioBridge.report(error.localizedDescription, isError: true)
            errorMessage = error.localizedDescription
            recordDiagnostic("Broadcast app audio mute failed", details: error.localizedDescription)
        }
    }

    private func startPerformanceMonitoring() {
        performanceMonitoringTask?.cancel()
        let residentMemory = Double(Self.currentProcessResidentBytes()) / 1_048_576
        if abs(processMemoryMegabytes - residentMemory) >= 1 {
            processMemoryMegabytes = residentMemory
        }
        performanceMonitoringTask = Task { [weak self] in
            guard let outputFrameBuffer = self?.outputFrameBuffer else { return }
            var previousTime = CACurrentMediaTime()
            var previousGeneration = outputFrameBuffer.latest.generation
            var previousLatencySourceGeneration: UInt64? = self?.frameBuffer.latest.generation
            var previousCPUSeconds = Self.currentProcessCPUSeconds()
            var previousSystemTicks = Self.systemCPUTicks()
            var wasCapturing = self?.hasActiveStream ?? false
            while !Task.isCancelled {
                let interval: UInt64 = self?.hasActiveStream == true ? 1_000_000_000 : 5_000_000_000
                do {
                    try await Task.sleep(nanoseconds: interval)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                let now = CACurrentMediaTime()
                let elapsed = max(now - previousTime, 0.001)
                let snapshot = outputFrameBuffer.latest
                let sourceSnapshot = self.frameBuffer.latest
                let isCapturing = self.hasActiveStream
                let ticks = Self.systemCPUTicks()
                if let ticks, let previous = previousSystemTicks {
                    let deltas = zip(ticks, previous).map { UInt64($0 &- $1) }
                    let total = deltas.reduce(0, +)
                    if total > 0 {
                        let percent = (100 * Double(total - deltas[Int(CPU_STATE_IDLE)]) / Double(total)).rounded()
                        if self.systemCPUPercent != percent { self.systemCPUPercent = percent }
                    }
                }
                previousSystemTicks = ticks
                if isCapturing != wasCapturing {
                    previousTime = now
                    previousGeneration = snapshot.generation
                    previousCPUSeconds = Self.currentProcessCPUSeconds()
                    previousLatencySourceGeneration = sourceSnapshot.generation
                    wasCapturing = isCapturing
                    if !isCapturing {
                        if self.outputFrameRate != 0 { self.outputFrameRate = 0 }
                        if self.processCPUPercent != 0 { self.processCPUPercent = 0 }
                        if self.frameLatencyMilliseconds != nil { self.frameLatencyMilliseconds = nil }
                    }
                } else if isCapturing {
                    let generatedFrames = snapshot.generation &- previousGeneration
                    let outputRate = snapshot.pixelBuffer == nil
                        ? 0
                        : Int((Double(generatedFrames) / elapsed).rounded())
                    if self.outputFrameRate != outputRate { self.outputFrameRate = outputRate }
                    let droppedFrames = self.renderEngine.droppedFrames
                    let recent = droppedFrames >= self.droppedRenderFrames ? droppedFrames - self.droppedRenderFrames : 0
                    if self.recentRenderSkips != recent { self.recentRenderSkips = recent }
                    if self.droppedRenderFrames != droppedFrames { self.droppedRenderFrames = droppedFrames }
                    if snapshot.pixelBuffer == nil || sourceSnapshot.pixelBuffer == nil {
                        if self.frameLatencyMilliseconds != nil { self.frameLatencyMilliseconds = nil }
                        previousLatencySourceGeneration = sourceSnapshot.generation
                    } else if sourceSnapshot.generation != previousLatencySourceGeneration {
                        let hostTime = CMClockGetTime(CMClockGetHostTimeClock())
                        let latency = CMTimeGetSeconds(CMTimeSubtract(hostTime, sourceSnapshot.presentationTime))
                        let latencyMilliseconds = latency.isFinite && latency >= 0 && latency < 30 ? latency * 1_000 : nil
                        if self.frameLatencyMilliseconds != latencyMilliseconds {
                            self.frameLatencyMilliseconds = latencyMilliseconds
                        }
                        previousLatencySourceGeneration = sourceSnapshot.generation
                    }
                    let cpuSeconds = Self.currentProcessCPUSeconds()
                    let cpuPercent = min(
                        max((cpuSeconds - previousCPUSeconds) / elapsed * 100 / Double(max(ProcessInfo.processInfo.activeProcessorCount, 1)), 0),
                        100
                    )
                    if abs(self.processCPUPercent - cpuPercent) >= 0.1 {
                        self.processCPUPercent = cpuPercent
                    }
                    previousCPUSeconds = cpuSeconds
                }
                let residentMemory = Double(Self.currentProcessResidentBytes()) / 1_048_576
                if abs(self.processMemoryMegabytes - residentMemory) >= 1 {
                    self.processMemoryMegabytes = residentMemory
                }
                previousGeneration = snapshot.generation
                previousTime = now
            }
        }
    }

    private static func currentProcessCPUSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    private static func currentProcessResidentBytes() -> UInt64 {
        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
            }
        }
        return result == KERN_SUCCESS ? info.resident_size : 0
    }

    private func invalidateFailedWebcamOnlyOutput() {
        guard webcamOnlyCaptureActive else { return }
        hasActiveStream = false
        status = .failed
        frameBuffer.clear(sourceUnavailable: true)
        renderEngine.setCaptureActive(false)
    }

    func startWebcamOnlyCapture() async {
        guard !isShuttingDown else { return }
        startupCaptureWaitingForPermission = false
        let resumeSyphon = syphonShouldPublish
        if let selectedCaptureFilter { screenFilterBeforeWebcamOnly = selectedCaptureFilter }
        if isCapturing { await stopCapture() }
        frameBuffer.clear()
        outputFrameBuffer.clear()
        var scene = configurationStore.scene
        scene.webcamOnly = true
        scene.sceneMode = .screen
        scene.camera.mode = .fullScreen
        scene.fitMode = .fit
        scene.blurMode = .off
        configurationStore.scene = scene
        webcamOnlyCaptureActive = true
        selectedCaptureFilter = nil
        sourceName = "Webcam"
        status = .starting
        privacyProtectionAvailable = true
        configureLiveOverlays(scene)
        updateRenderer()
        if !hasActiveStream { frameBuffer.clear(sourceUnavailable: true) }
        if resumeSyphon { setSyphonPublishing(true) }
        if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
            status = .failed
            errorMessage = "Allow camera access in macOS System Settings to use webcam-only mode."
        }
    }

    func resumeScreenCaptureAfterWebcamOnly() async {
        guard !isShuttingDown else { return }
        let previousFilter = screenFilterBeforeWebcamOnly
        if webcamOnlyCaptureActive { await stopCapture() }
        recheckPrivacyPermissions()
        guard fullScreenRecordingPermissionGranted else {
            errorMessage = Self.capturePermissionMessage
            return
        }
        do {
            let filter: SCContentFilter?
            if let previousFilter {
                filter = previousFilter
            } else {
                filter = try await restoredLaunchFilter()
            }
            if let filter {
                await received(filter: filter)
                screenFilterBeforeWebcamOnly = nil
            }
        } catch {
            errorMessage = "Could not resume screen capture: \(error.localizedDescription)"
        }
    }

    func chooseSource() {
        guard !isShuttingDown else { return }
        startupCaptureWaitingForPermission = false
        if webcamOnlyCaptureActive {
            webcamOnlyCaptureActive = false
            configurationStore.scene.webcamOnly = false
            renderEngine.setCaptureActive(false)
            frameBuffer.clear()
            hasActiveStream = false
        }
        wakeRecoveryTask?.cancel()
        wakeRecoveryTask = nil
        captureRecoveryTask?.cancel()
        captureRecoveryTask = nil
        captureRecoveryGeneration &+= 1
        captureRecoveryAttempts = 0
        resumeSyphonAfterCaptureRecovery = false
        shouldResumeAfterWake = false
        errorMessage = nil
        suspendSyphonForSafeFrameRefresh()
        choosingSourceWhileCapturing = hasActiveStream
        status = .choosingSource

        // The system picker authorizes its selected content. A separate Core
        // Graphics request would prompt again after every ad-hoc rebuild.

        let picker = SCContentSharingPicker.shared
        if #available(macOS 27.0, *), !picker.isAvailable {
            recordDiagnostic("Using built-in source picker", details: "SCContentSharingPicker.isAvailable returned false.")
            presentManualSourcePicker()
            return
        }
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow, .singleDisplay, .singleApplication]
        configuration.allowsChangingSelectedContent = true
        if configurationStore.scene.excludeOwnWindows {
            configuration.excludedBundleIDs = [Bundle.main.bundleIdentifier ?? "com.screenmotionlab.app"]
        }
        picker.defaultConfiguration = configuration
        picker.isActive = true
        picker.present()
    }

    func switchToManualSourcePicker() {
        guard status == .choosingSource, !isLoadingManualSources, !isShuttingDown else { return }
        SCContentSharingPicker.shared.isActive = false
        presentManualSourcePicker()
    }

    func dismissManualSourcePicker() {
        manualSourcePickerPresented = false
        if status == .choosingSource {
            status = choosingSourceWhileCapturing ? .live : .idle
        }
    }

    func refreshManualSources() {
        presentManualSourcePicker()
    }

    func selectManualCaptureSource(_ source: ManualCaptureSource) {
        guard let filter = manualSourceFilters[source.id] else { return }
        manualSourcePickerPresented = false
        errorMessage = nil
        if source.kind == .window,
           configurationStore.scene.sceneMode == .selectedWindowOnBackground,
           let id = UInt32(source.id.split(separator: ":").last ?? "") {
            configurationStore.scene.selectedWindowID = id
            configurationStore.scene.selectedWindowBundleIdentifier = manualSourceBundleIdentifiers[source.id]
        }
        Task { @MainActor [weak self] in
            await self?.received(filter: filter)
        }
    }

    private func presentManualSourcePicker() {
        guard !isShuttingDown, !isLoadingManualSources else { return }
        refreshScreenCapturePermission()
        guard fullScreenRecordingPermissionGranted else {
            status = choosingSourceWhileCapturing ? .live : .failed
            errorMessage = Self.capturePermissionMessage
            return
        }
        isLoadingManualSources = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingManualSources = false }
            do {
                let content = try await WindowCatalogRequest.load(
                    timeoutNanoseconds: 6_000_000_000,
                    onScreenWindowsOnly: true
                )
                let ownBundleID = Bundle.main.bundleIdentifier ?? "com.screenmotionlab.app"
                let includeOwnWindows = !configurationStore.scene.excludeOwnWindows
                var sources: [ManualCaptureSource] = []
                var filters: [String: SCContentFilter] = [:]
                var bundleIdentifiers: [String: String] = [:]

                for display in content.displays.sorted(by: { $0.displayID == CGMainDisplayID() && $1.displayID != CGMainDisplayID() }) {
                    let id = "display:\(display.displayID)"
                    let name = availableDisplays.first(where: { $0.id == display.displayID })?.name
                        ?? (display.displayID == CGMainDisplayID() ? "Main display" : "Display \(display.displayID)")
                    sources.append(ManualCaptureSource(
                        id: id,
                        kind: .display,
                        title: name,
                        subtitle: "Entire display · \(Int(display.frame.width)) × \(Int(display.frame.height))"
                    ))
                    filters[id] = SCContentFilter(display: display, excludingWindows: [])
                }

                let windows = content.windows.filter { window in
                    window.isOnScreen
                        && window.windowLayer == 0
                        && window.frame.width > 0
                        && window.frame.height > 0
                        && (includeOwnWindows || window.owningApplication?.bundleIdentifier != ownBundleID)
                        && !(window.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                }.sorted { left, right in
                    let leftApp = left.owningApplication?.applicationName ?? ""
                    let rightApp = right.owningApplication?.applicationName ?? ""
                    if leftApp != rightApp { return leftApp.localizedCaseInsensitiveCompare(rightApp) == .orderedAscending }
                    return (left.title ?? "").localizedCaseInsensitiveCompare(right.title ?? "") == .orderedAscending
                }
                for window in windows {
                    let id = "window:\(window.windowID)"
                    let app = window.owningApplication?.applicationName ?? "Application"
                    let title = window.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? app
                    sources.append(ManualCaptureSource(
                        id: id,
                        kind: .window,
                        title: title,
                        subtitle: "\(app) · \(Int(window.frame.width)) × \(Int(window.frame.height))"
                    ))
                    filters[id] = SCContentFilter(desktopIndependentWindow: window)
                    if let bundleID = window.owningApplication?.bundleIdentifier { bundleIdentifiers[id] = bundleID }
                }
                manualCaptureSources = sources
                manualSourceFilters = filters
                manualSourceBundleIdentifiers = bundleIdentifiers
                manualSourcePickerPresented = true
                errorMessage = sources.isEmpty ? "No displays or windows are available. Refresh sources after opening a window or connecting a display." : nil
                recordDiagnostic("Built-in source picker ready", details: "\(content.displays.count) displays and \(windows.count) windows.")
            } catch {
                status = choosingSourceWhileCapturing ? .live : .failed
                if !reportScreenPermissionError(error) {
                    errorMessage = "Could not list capture sources: \(error.localizedDescription)"
                }
                recordDiagnostic("Built-in source picker failed", details: error.localizedDescription)
            }
        }
    }

    func startCaptureFromMenu() {
        guard !isShuttingDown, !isCapturing, !restoringCaptureFromMenu else { return }
        startupCaptureWaitingForPermission = false
        refreshScreenCapturePermission()
        if !fullScreenRecordingPermissionGranted {
            chooseSource()
            return
        }
        restoringCaptureFromMenu = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.restoringCaptureFromMenu = false }
            do {
                guard let filter = try await self.restoredLaunchFilter() else {
                    self.chooseSource()
                    return
                }
                await self.received(filter: filter)
            } catch {
                self.errorMessage = "Could not restore the previous capture source: \(error.localizedDescription)"
                self.chooseSource()
            }
        }
    }

    func showFullFrame() {
        setCameraHoldPose(.overview)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginItemStatus = SMAppService.mainApp.status
            errorMessage = nil
        } catch {
            loginItemStatus = SMAppService.mainApp.status
            errorMessage = "Could not update launch at login: \(error.localizedDescription)"
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func markOnboardingCompletedDuringCurrentLaunch() {
        didHandleApplicationStartup = true
    }

    func handleApplicationStartupAfterOnboarding() async {
        guard !isShuttingDown else { return }
        guard !didHandleApplicationStartup else { return }
        guard UserDefaults.standard.bool(forKey: "screenMotionLab.hasCompletedOnboarding") else { return }
        didHandleApplicationStartup = true
        loginItemStatus = SMAppService.mainApp.status
        if outputsSystemAudioToOBS,
           obsWebSocketClient.localOBSWebSocketServerIsEnabled,
           NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == "com.obsproject.obs-studio" }) {
            Task { await obsWebSocketClient.connect(password: obsWebSocketClient.savedPassword) }
        }
        if outputsSystemAudioToOBS {
            Task { await configureSystemAudioForOBS() }
        }
        startupCaptureWaitingForPermission = automaticallyStartCapture
        recheckPrivacyPermissions()
        await restoreStartupCaptureIfReady()
    }

    private func restoreStartupCaptureIfReady() async {
        guard startupCaptureWaitingForPermission, automaticallyStartCapture, fullScreenRecordingPermissionGranted,
              !isShuttingDown, !isCapturing, !isSystemSleeping, !restoringCaptureFromMenu,
              !manualSourcePickerPresented, status == .idle || status == .failed else { return }
        startupCaptureWaitingForPermission = false
        restoringCaptureFromMenu = true
        defer { restoringCaptureFromMenu = false }
        let generation = captureSourceGeneration
        do {
            let restored = try await restoredLaunchFilter()
            guard !isShuttingDown, !Task.isCancelled, captureSourceGeneration == generation,
                  status == .idle || status == .failed else { return }
            guard let filter = restored else { chooseSource(); return }
            await received(filter: filter)
        } catch {
            guard !isShuttingDown, !Task.isCancelled, captureSourceGeneration == generation,
                  status == .idle || status == .failed else { return }
            errorMessage = "Could not restore the previous capture source: \(error.localizedDescription)"
            _ = reportScreenPermissionError(error)
        }
    }

    private func restoredLaunchFilter() async throws -> SCContentFilter? {
        let content = try await WindowCatalogRequest.load(
            timeoutNanoseconds: 5_000_000_000,
            onScreenWindowsOnly: false
        )
        let fallbackDisplay = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
            ?? content.displays.first
        let fallback = fallbackDisplay.map { SCContentFilter(display: $0, excludingWindows: []) }
        guard let data = UserDefaults.standard.data(forKey: "screenMotionLab.lastCaptureSource"),
              let source = try? JSONDecoder().decode(LaunchCaptureSource.self, from: data) else { return fallback }

        if source.kind == .window {
            let matchingWindow = source.windowID.flatMap { id in
                content.windows.first(where: {
                    $0.windowID == id
                        && (source.bundleIdentifier == nil || $0.owningApplication?.bundleIdentifier == source.bundleIdentifier)
                })
            } ?? source.bundleIdentifier.flatMap { bundleID in
                let windows = content.windows.filter {
                    $0.isOnScreen && $0.owningApplication?.bundleIdentifier == bundleID
                }
                return windows.count == 1 ? windows.first : nil
            }
            guard let matchingWindow else { return fallback }
            return SCContentFilter(desktopIndependentWindow: matchingWindow)
        }

        if source.kind == .application {
            guard let bundleID = source.bundleIdentifier,
                  let runningApp = content.applications.first(where: { $0.bundleIdentifier == bundleID }) else { return fallback }
            let appWindows = content.windows.filter { $0.owningApplication?.bundleIdentifier == bundleID && $0.isOnScreen }
            let savedDisplay = source.displayID.flatMap { id in content.displays.first(where: { $0.displayID == id }) }
            let displayWithApp = savedDisplay.flatMap { display in
                appWindows.contains(where: { display.frame.intersects($0.frame) }) ? display : nil
            }
            let display = displayWithApp
                ?? appWindows.first.flatMap { window in content.displays.first(where: { $0.frame.intersects(window.frame) }) }
                ?? savedDisplay
            guard let display else { return fallback }
            return SCContentFilter(display: display, including: [runningApp], exceptingWindows: [])
        }

        guard let displayID = source.displayID,
              let display = content.displays.first(where: { $0.displayID == displayID }) else { return fallback }
        return SCContentFilter(display: display, excludingWindows: [])
    }

    private func rememberCaptureSource(
        _ filter: SCContentFilter,
        content: SCShareableContent,
        expectedSourceGeneration: UInt64
    ) {
        guard expectedSourceGeneration == captureSourceGeneration else { return }
        let sourceRect = filter.contentRect
        let displayID = content.displays.first(where: { display in
            abs(display.frame.minX - sourceRect.minX) <= 1
                && abs(display.frame.minY - sourceRect.minY) <= 1
                && abs(display.frame.width - sourceRect.width) <= 1
                && abs(display.frame.height - sourceRect.height) <= 1
        })?.displayID
        var window: SCWindow?
        var bundleIdentifier: String?
        if filter.style == .window {
            window = content.windows.first(where: { candidate in
                candidate.isOnScreen
                    && abs(candidate.frame.minX - sourceRect.minX) <= 1
                    && abs(candidate.frame.minY - sourceRect.minY) <= 1
                    && abs(candidate.frame.width - sourceRect.width) <= 1
                    && abs(candidate.frame.height - sourceRect.height) <= 1
            })
            bundleIdentifier = window?.owningApplication?.bundleIdentifier
        } else if filter.style == .application {
            if #available(macOS 15.2, *) {
                bundleIdentifier = filter.includedApplications.first?.bundleIdentifier
            }
            if bundleIdentifier == nil {
                let intersectingBundleIDs = Set(content.windows.compactMap { candidate -> String? in
                    guard candidate.isOnScreen, candidate.frame.intersects(sourceRect) else { return nil }
                    return candidate.owningApplication?.bundleIdentifier
                })
                if intersectingBundleIDs.count == 1 {
                    bundleIdentifier = intersectingBundleIDs.first
                }
            }
        }
        let kind: LaunchCaptureSource.Kind
        switch filter.style {
        case .window: kind = .window
        case .application: kind = .application
        case .display, .none: kind = .display
        @unknown default: kind = .display
        }
        let descriptor = LaunchCaptureSource(
            kind: kind,
            displayID: displayID,
            windowID: window?.windowID,
            bundleIdentifier: bundleIdentifier
        )
        guard let data = try? JSONEncoder().encode(descriptor) else { return }
        UserDefaults.standard.set(data, forKey: "screenMotionLab.lastCaptureSource")
    }

    private func restartCaptureForDisplayArrangement() async {
        guard let selectedCaptureFilter else { return }
        if configurationStore.scene.capturesAllDisplays {
            do {
                let content = try await WindowCatalogRequest.load(
                    timeoutNanoseconds: 5_000_000_000,
                    onScreenWindowsOnly: false
                )
                guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                    ?? content.displays.first else { throw ScreenCaptureError.displayUnavailable }
                await received(filter: SCContentFilter(display: display, excludingWindows: []))
            } catch {
                errorMessage = "Cannot update the monitor canvas: \(error.localizedDescription)"
            }
        } else {
            await received(filter: selectedCaptureFilter)
        }
    }

    fileprivate func received(
        filter: SCContentFilter,
        isRecoveryAttempt: Bool = false,
        expectedSourceGeneration: UInt64? = nil
    ) async {
        guard !isShuttingDown else { return }
        if !isRecoveryAttempt { disconnectedDisplayID = nil }
        let captureFilter: SCContentFilter
        if configurationStore.scene.capturesAllDisplays && filter.style != .display {
            do {
                let content = try await WindowCatalogRequest.load(
                    timeoutNanoseconds: 5_000_000_000,
                    onScreenWindowsOnly: false
                )
                guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                    ?? content.displays.first else {
                    throw ScreenCaptureError.displayUnavailable
                }
                captureFilter = SCContentFilter(display: display, excludingWindows: [])
            } catch {
                errorMessage = "Cannot prepare all monitors: \(error.localizedDescription)"
                return
            }
        } else {
            captureFilter = filter
        }
        let sourceGeneration: UInt64
        if let expectedSourceGeneration {
            guard expectedSourceGeneration == captureSourceGeneration else { return }
            sourceGeneration = expectedSourceGeneration
        } else {
            captureSourceGeneration &+= 1
            sourceGeneration = captureSourceGeneration
            wakeRecoveryTask?.cancel()
            wakeRecoveryTask = nil
            captureRecoveryTask?.cancel()
            captureRecoveryTask = nil
            captureRecoveryGeneration &+= 1
            captureRecoveryAttempts = 0
            shouldResumeAfterWake = false
            resumeSyphonAfterWake = false
            resumeSyphonAfterCaptureRecovery = false
        }
        windowCatalogRequestGeneration &+= 1
        selectedWindowResizeTask?.cancel()
        selectedWindowResizeTask = nil
        suspendSyphonForSafeFrameRefresh()
        privacyProtectionAvailable = false
        status = .starting
        sourceName = "Preparing selected source…"
        if !isRecoveryAttempt || !frameBuffer.latest.sourceUnavailable { outputFrameBuffer.clear() }
        updateRenderer()
        captureSourceTransitionGeneration &+= 1
        let transitionGeneration = captureSourceTransitionGeneration
        captureSourceTransitionTask?.cancel()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performReceived(
                filter: captureFilter,
                isRecoveryAttempt: isRecoveryAttempt,
                sourceGeneration: sourceGeneration
            )
        }
        captureSourceTransitionTask = task
        await task.value
        if captureSourceTransitionGeneration == transitionGeneration {
            captureSourceTransitionTask = nil
        }
    }

    private func performReceived(
        filter: SCContentFilter,
        isRecoveryAttempt: Bool,
        sourceGeneration: UInt64
    ) async {
        guard !isShuttingDown, sourceGeneration == captureSourceGeneration else { return }
        recordDiagnostic("Capture source selected")
        selectedCaptureFilter = filter
        refreshScreenCapturePermission()
        errorMessage = nil
        status = .starting
        sourceName = "Preparing selected source…"

        sourceFrame = nil
        sourceDisplayID = nil
        isDisplayCaptureSource = false
        windowCatalogLoaded = false
        availableWindows = []
        availableWindowFrames = [:]
        blurMasks = []
        privacyMasks = []
        foregroundWindowRect = nil
        privacyProtectionAvailable = false
        updateRenderer()
        isFrameFrozen = false
        renderEngine.setFrozen(false)
        frameBuffer.clear(preserveUnavailable: isRecoveryAttempt)
        if !isRecoveryAttempt || !frameBuffer.latest.sourceUnavailable { outputFrameBuffer.clear() }

        do {
            try await withCaptureOperation {
                guard !self.isShuttingDown, sourceGeneration == self.captureSourceGeneration else {
                    throw CancellationError()
                }
                try await self.captureController.stop(hideOutput: true, preservesSourcePlaceholder: isRecoveryAttempt)
            }
        } catch {
            guard !Task.isCancelled, sourceGeneration == captureSourceGeneration, !isShuttingDown else { return }
            errorMessage = error.localizedDescription
            status = .failed
            recordDiagnostic("Previous capture source could not be stopped", details: error.localizedDescription)
            return
        }
        guard !Task.isCancelled, sourceGeneration == captureSourceGeneration, !isShuttingDown else { return }
        status = .starting
        frameBuffer.clear(preserveUnavailable: isRecoveryAttempt)
        if !isRecoveryAttempt || !frameBuffer.latest.sourceUnavailable { outputFrameBuffer.clear() }

        guard !Task.isCancelled, sourceGeneration == captureSourceGeneration else { return }
        isolatedWindowCaptureActive = false
        let contentRect = filter.contentRect
        guard contentRect.width > 0, contentRect.height > 0 else {
            sourceFrame = nil
            sourceDisplayID = nil
            errorMessage = "The selected capture source has no available frame. Select it again in the macOS sharing picker."
            status = .failed
            return
        }
        sourceFrame = contentRect
        sourceDisplayID = filter.style == .display ? displayID(matching: contentRect) : nil
        isDisplayCaptureSource = filter.style == .display
        pendingDisplayCandidateID = nil
        monitorSwitchStatus = isDisplayCaptureSource
            ? "Capturing \(availableDisplays.first(where: { $0.id == sourceDisplayID })?.name ?? "selected display")."
            : "Monitor switching is available when capturing a display."
        privacyProtectionAvailable = configurationStore.scene.sceneMode != .selectedWindowOnBackground
            && configurationStore.scene.trackedWindows.filter(\.isPrivate).isEmpty
        updateRenderer()
        if configurationStore.scene.sceneMode == .selectedWindowOnBackground {
            await refreshAvailableWindows()
            guard !Task.isCancelled, sourceGeneration == captureSourceGeneration else { return }
        }
        updateBlurMasks()
        do {
            let shareableContent = try await withCaptureOperation {
                guard !Task.isCancelled, sourceGeneration == self.captureSourceGeneration else {
                    throw CancellationError()
                }
                let shareableContent = try await captureController.start(
                    filter: filter,
                    excludeOwnApplication: configurationStore.scene.excludeOwnWindows,
                    maximumCaptureDimension: configurationStore.scene.captureResolutionLimit.rawValue,
                    framesPerSecond: configurationStore.scene.outputFramesPerSecond,
                    capturesSystemAudio: configurationStore.scene.capturesSystemAudio,
                    capturesMicrophone: configurationStore.scene.capturesMicrophone,
                    microphoneDeviceID: effectiveMicrophoneDeviceID(for: configurationStore.scene),
                    showsCursor: configurationStore.scene.capturesNativeCursor,
                    outputColorSpace: configurationStore.scene.activeOutputColorSpace,
                    capturesAllDisplays: configurationStore.scene.capturesAllDisplays
                        && configurationStore.scene.sceneMode == .screen,
                    preservesSourcePlaceholder: isRecoveryAttempt
                )
                guard !Task.isCancelled, sourceGeneration == self.captureSourceGeneration else {
                    try? await captureController.stop(hideOutput: true)
                    throw CancellationError()
                }
                if configurationStore.scene.sceneMode == .selectedWindowOnBackground {
                    try await captureController.updateSceneCapture(
                        windowID: configurationStore.scene.selectedWindowID,
                        excludeOwnApplication: configurationStore.scene.excludeOwnWindows,
                        content: shareableContent
                    )
                    guard !Task.isCancelled, sourceGeneration == self.captureSourceGeneration else {
                        try? await captureController.stop(hideOutput: true)
                        throw CancellationError()
                    }
                }
                return shareableContent
            }
            guard !Task.isCancelled, sourceGeneration == captureSourceGeneration else { return }
            if configurationStore.scene.capturesAllDisplays && filter.style == .display {
                let combinedFrame = shareableContent.displays.reduce(CGRect.null) { $0.union($1.frame) }
                if !combinedFrame.isNull, combinedFrame.width > 0, combinedFrame.height > 0 {
                    sourceFrame = combinedFrame
                    sourceDisplayID = nil
                    monitorSwitchStatus = "Capturing all \(shareableContent.displays.count) displays as one canvas."
                }
            }
            rememberCaptureSource(filter, content: shareableContent, expectedSourceGeneration: sourceGeneration)
            if configurationStore.scene.sceneMode == .selectedWindowOnBackground {
                isolatedWindowCaptureActive = configurationStore.scene.selectedWindowID != nil
                updateBlurMasks()
            }
            if configurationStore.scene.capturesAllDisplays {
                updateBlurMasks()
                startCameraTrackingIfNeeded()
            }
            if shouldResumeAfterWake {
                shouldResumeAfterWake = false
                if resumeSyphonAfterWake && privacyProtectionAvailable {
                    setSyphonPublishing(true)
                }
                resumeSyphonAfterWake = false
            }
        } catch {
            guard !Task.isCancelled, sourceGeneration == captureSourceGeneration else { return }
            status = .failed
            if !reportScreenPermissionError(error) { errorMessage = error.localizedDescription }
            recordDiagnostic("Capture start failed", details: error.localizedDescription)
            if !isRecoveryAttempt {
                let nsError = error as NSError
                scheduleCaptureRecovery(for: filter, domain: nsError.domain, code: nsError.code, message: error.localizedDescription)
            }
            if !isSystemSleeping { resumeSyphonAfterWake = false }
        }
    }

    fileprivate func pickerCancelled() {
        if status == .choosingSource, !isLoadingManualSources, !manualSourcePickerPresented {
            status = choosingSourceWhileCapturing ? .live : .idle
        }
    }

    fileprivate func pickerSelected(_ filter: SCContentFilter) async {
        guard SCContentSharingPicker.shared.isActive, !isLoadingManualSources, !manualSourcePickerPresented else { return }
        await received(filter: filter)
    }

    fileprivate func pickerFailed(_ error: Error) {
        recordDiagnostic("System source picker failed", details: error.localizedDescription)
        if status == .choosingSource {
            switchToManualSourcePicker()
        } else {
            errorMessage = error.localizedDescription
            status = .failed
        }
    }

    func stopCapture() async {
        guard isCapturing || webcamOnlyCaptureActive || isShowingSourcePlaceholder || frameBuffer.latest.sourceUnavailable else { return }
        disconnectedDisplayID = nil
        replayBuffer.update(live: false, scene: configurationStore.scene)
        if webcamOnlyCaptureActive {
            webcamOnlyCaptureActive = false
            configurationStore.scene.webcamOnly = false
            configureLiveOverlays(configurationStore.scene)
            frameBuffer.clear()
            renderEngine.setCaptureActive(false)
            hasActiveStream = false
            status = .idle
            sourceName = "No source selected"
            return
        }
        captureSourceGeneration &+= 1
        windowCatalogRequestGeneration &+= 1
        captureSourceTransitionGeneration &+= 1
        captureSourceTransitionTask?.cancel()
        captureSourceTransitionTask = nil
        wakeRecoveryTask?.cancel()
        wakeRecoveryTask = nil
        captureRecoveryTask?.cancel()
        captureRecoveryTask = nil
        captureRecoveryGeneration &+= 1
        resumeSyphonAfterCaptureRecovery = false
        shouldResumeAfterWake = false
        selectedCaptureFilter = nil
        status = .stopping
        if frameBuffer.latest.sourceUnavailable {
            frameBuffer.clear()
            setSyphonPublishing(false)
        }
        windowRefreshTask?.cancel()
        windowRefreshTask = nil
        cameraTrackingTask?.cancel()
        cameraTrackingTask = nil
        mouseClickMonitor.stop()
        clickMonitoringActive = false
        isFrameFrozen = false
        renderEngine.setFrozen(false)
        renderEngine.updateCursorState(.hidden)
        smoothedCursorPosition = nil
        lastCursorUpdateTime = 0
        do {
            try await withCaptureOperation {
                try await captureController.stop(hideOutput: configurationStore.scene.hideOutputWhenSourceEnds)
            }
            status = .idle
            isDisplayCaptureSource = false
            sourceDisplayID = nil
            sourceFrame = nil
            monitorSwitchStatus = "Capture stopped."
        } catch {
            errorMessage = error.localizedDescription
            status = .failed
        }
    }

    func startRecording() {
        guard !isShuttingDown, isCapturing, !isRecording else { return }
        if let renderingError = renderEngine.renderingError(for: configurationStore.scene) {
            errorMessage = renderingError
            recordDiagnostic("Recording blocked by renderer", details: renderingError)
            return
        }
        let panel = NSSavePanel()
        panel.title = "Save Screen Motion Lab Recording"
        panel.nameFieldStringValue = "Screen Motion Lab Recording.mp4"
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.canCreateDirectories = true
        panel.begin { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            guard !self.isShuttingDown else { return }
            if let renderingError = self.renderEngine.renderingError(for: self.configurationStore.scene) {
                self.errorMessage = renderingError
                self.recordDiagnostic("Recording blocked by renderer", details: renderingError)
                return
            }
            do {
                try self.recordingOutput.start(url: url, scene: self.configurationStore.scene)
                self.lastRecordingURL = nil
                self.errorMessage = nil
                self.recordDiagnostic("Recording requested")
            } catch {
                self.errorMessage = error.localizedDescription
                self.recordingStatus = .failed(error.localizedDescription)
                self.recordDiagnostic("Recording start failed", details: error.localizedDescription)
            }
        }
    }

    func stopRecording() async {
        guard isRecording, !isFinalizingRecording else { return }
        isFinalizingRecording = true
        defer { isFinalizingRecording = false }
        do {
            lastRecordingURL = try await recordingOutput.stop()
            errorMessage = renderEngine.renderingError(for: configurationStore.scene)
            recordDiagnostic("Recording finalized")
        } catch {
            errorMessage = error.localizedDescription
            recordingStatus = .failed(error.localizedDescription)
            recordDiagnostic("Recording finalization failed", details: error.localizedDescription)
        }
    }

    func setSyphonPublishing(_ enabled: Bool) {
        guard !isShuttingDown || !enabled else { return }
        if !enabled && (isOBSVirtualCameraPublishing || isOBSVirtualCameraStarting) {
            syphonDisablePendingForOBSCamera = true
            setOBSVirtualCameraPublishing(false)
            return
        }
        guard enabled != syphonShouldPublish else { return }
        if enabled, let renderingError = renderEngine.syphonRenderingError(for: configurationStore.scene) {
            errorMessage = renderingError
            recordDiagnostic("Syphon blocked by renderer configuration", details: renderingError)
            return
        }
        if !enabled {
            syphonSafeFrameRevision &+= 1
            syphonSafeFrameResumeTask?.cancel()
            syphonSafeFrameResumeTask = nil
            syphonSafeFrameResumePending = false
        }
        syphonShouldPublish = enabled
        syphonRecoveryGeneration &+= 1
        let recoveryGeneration = syphonRecoveryGeneration
        syphonRecoveryTask?.cancel()
        syphonRecoveryTask = nil
        isSyphonRecoveryInProgress = false
        do {
            try renderEngine.setSyphonEnabled(enabled)
            if enabled {
                completeSyphonEnable()
            } else {
                isSyphonPublishing = false
                recordDiagnostic("Syphon output stopped")
                syphonClientMonitorTask?.cancel()
                syphonClientMonitorTask = nil
                syphonClientConnected = false
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            recordDiagnostic("Syphon output failed", details: error.localizedDescription)
            if enabled { scheduleSyphonRecovery(generation: recoveryGeneration) }
        }
    }

    func setAutomaticallyPublishSyphon(_ enabled: Bool) {
        guard automaticallyPublishSyphon != enabled else { return }
        automaticallyPublishSyphon = enabled
        UserDefaults.standard.set(enabled, forKey: Self.automaticallyPublishSyphonKey)
    }

    private func completeSyphonEnable(recordEvent: Bool = true) {
        isSyphonPublishing = true
        isSyphonRecoveryInProgress = false
        errorMessage = nil
        if recordEvent { recordDiagnostic("Syphon output started") }
        renderEngine.requestRender()
        syphonClientConnected = renderEngine.syphonHasClients
        syphonClientMonitorTask?.cancel()
        syphonClientMonitorTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval: UInt64 = self?.hasActiveStream == true ? 1_000_000_000 : 5_000_000_000
                do {
                    try await Task.sleep(nanoseconds: interval)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                let hasClients = self.renderEngine.syphonHasClients
                if self.syphonClientConnected != hasClients {
                    self.syphonClientConnected = hasClients
                }
            }
        }
    }

    private func suspendSyphonForSafeFrameRefresh() {
        guard syphonShouldPublish else { return }
        syphonSafeFrameRevision &+= 1
        let revision = syphonSafeFrameRevision
        syphonSafeFrameResumePending = true
        syphonSafeFrameResumeTask?.cancel()
        syphonRecoveryGeneration &+= 1
        syphonRecoveryTask?.cancel()
        syphonRecoveryTask = nil
        syphonClientMonitorTask?.cancel()
        syphonClientMonitorTask = nil
        syphonClientConnected = false
        isSyphonPublishing = false
        isSyphonRecoveryInProgress = true
        do {
            try renderEngine.setSyphonEnabled(false)
        } catch {
            recordDiagnostic("Syphon privacy suspension failed", details: error.localizedDescription)
        }
        recordDiagnostic("Syphon paused while output safety state refreshes")
        syphonSafeFrameResumeTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 350_000_000)
            } catch {
                return
            }
            guard let self, self.syphonSafeFrameRevision == revision else { return }
            self.syphonSafeFrameResumeTask = nil
            self.resumeSyphonAfterSafeFrameRefreshIfReady()
        }
    }

    private func resumeSyphonAfterSafeFrameRefreshIfReady() {
        guard syphonSafeFrameResumePending, syphonSafeFrameResumeTask == nil else { return }
        guard syphonShouldPublish else {
            syphonSafeFrameResumePending = false
            isSyphonRecoveryInProgress = false
            return
        }
        let frame = outputFrameBuffer.latest
        guard (privacyProtectionAvailable || frame.isSourcePlaceholder),
              !isEmergencyPrivacyShieldActive,
              frame.pixelBuffer != nil else { return }

        syphonSafeFrameResumePending = false
        do {
            try renderEngine.setSyphonEnabled(true)
            completeSyphonEnable(recordEvent: false)
            recordDiagnostic("Syphon resumed after safe frame refresh")
        } catch {
            isSyphonRecoveryInProgress = false
            errorMessage = error.localizedDescription
            scheduleSyphonRecovery(generation: syphonRecoveryGeneration)
        }
    }

    private func scheduleSyphonRecovery(generation: UInt64) {
        guard syphonRecoveryTask == nil else { return }
        isSyphonRecoveryInProgress = true
        recordDiagnostic("Syphon output recovery scheduled")
        syphonRecoveryTask = Task { [weak self] in
            guard let self else { return }
            for attempt in 1...3 {
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 500_000_000)
                guard !Task.isCancelled, self.syphonRecoveryGeneration == generation else { return }
                do {
                    try self.renderEngine.setSyphonEnabled(true)
                    self.syphonRecoveryTask = nil
                    self.completeSyphonEnable()
                    self.recordDiagnostic("Syphon output recovered", details: "Attempt \(attempt) of 3.")
                    return
                } catch {
                    self.errorMessage = error.localizedDescription
                    self.recordDiagnostic("Syphon recovery attempt failed", details: "Attempt \(attempt) of 3: \(error.localizedDescription)")
                }
            }
            guard !Task.isCancelled, self.syphonRecoveryGeneration == generation else { return }
            self.syphonRecoveryTask = nil
            self.isSyphonRecoveryInProgress = false
            self.recordDiagnostic("Syphon recovery exhausted", details: "Three automatic attempts failed.")
        }
    }

    func restartSyphonPublishing() {
        guard syphonShouldPublish else { return }
        setSyphonPublishing(false)
        setSyphonPublishing(true)
    }

    func setOBSVirtualCameraPublishing(_ enabled: Bool) {
        guard !isShuttingDown || !enabled else { return }
        if enabled {
            guard !isOBSVirtualCameraPublishing, !isOBSVirtualCameraStarting else { return }
        } else {
            guard isOBSVirtualCameraPublishing || isOBSVirtualCameraStarting else { return }
        }

        obsVirtualCameraGeneration &+= 1
        let generation = obsVirtualCameraGeneration
        let pendingTask = obsVirtualCameraTask
        pendingTask?.cancel()
        obsVirtualCameraTask = nil

        guard enabled else {
            let shouldStopCamera = isOBSVirtualCameraPublishing || isOBSVirtualCameraStarting || obsVirtualCameraStartedByApp
            isOBSVirtualCameraStarting = false
            let shouldStopSyphon = syphonWasEnabledForOBSVirtualCamera || syphonDisablePendingForOBSCamera
            obsVirtualCameraTask = Task { [weak self] in
                guard let self else { return }
                await pendingTask?.value
                var cameraStopped = !shouldStopCamera
                if shouldStopCamera {
                    do {
                        try await self.obsWebSocketClient.stopVirtualCamera()
                        cameraStopped = true
                        self.isOBSVirtualCameraPublishing = false
                        self.obsVirtualCameraStartedByApp = false
                        self.syphonWasEnabledForOBSVirtualCamera = false
                        self.syphonDisablePendingForOBSCamera = false
                    } catch {
                        self.isOBSVirtualCameraPublishing = true
                        self.errorMessage = error.localizedDescription
                        self.recordDiagnostic("OBS virtual camera stop failed", details: error.localizedDescription)
                    }
                } else {
                    self.isOBSVirtualCameraPublishing = false
                    self.obsVirtualCameraStartedByApp = false
                }
                if shouldStopSyphon, cameraStopped {
                    self.syphonWasEnabledForOBSVirtualCamera = false
                    self.setSyphonPublishing(false)
                } else if shouldStopSyphon {
                    self.recordDiagnostic("Syphon kept active for safety", details: "OBS could not confirm that its virtual camera stopped; the live frame remains connected.")
                }
                self.obsVirtualCameraTask = nil
            }
            if !shouldStopCamera {
                recordDiagnostic("OBS virtual camera released", details: "An output started outside Screen Motion Lab is left running.")
            }
            return
        }

        guard isCapturing else {
            errorMessage = "Select a screen or window before starting the OBS virtual camera."
            return
        }
        guard obsWebSocketClient.isConnected else {
            errorMessage = "Connect OBS WebSocket before starting its virtual camera."
            return
        }

        let didOwnSyphonStart = !syphonShouldPublish
        if didOwnSyphonStart { setSyphonPublishing(true) }
        syphonWasEnabledForOBSVirtualCamera = didOwnSyphonStart
        isOBSVirtualCameraStarting = true
        errorMessage = nil
        obsVirtualCameraTask = Task { [weak self] in
            guard let self else { return }
            do {
                var syphonClientAvailable = self.syphonClientConnected
                for _ in 0..<20 where !syphonClientAvailable {
                    try await Task.sleep(nanoseconds: 150_000_000)
                    guard !Task.isCancelled, self.obsVirtualCameraGeneration == generation else { return }
                    syphonClientAvailable = self.syphonClientConnected
                }
                guard syphonClientAvailable else {
                    throw OBSVirtualCameraRouteError.syphonClientUnavailable
                }
                let startedByRequest = try await self.obsWebSocketClient.startVirtualCamera()
                guard !Task.isCancelled, self.obsVirtualCameraGeneration == generation else {
                    if startedByRequest { try? await self.obsWebSocketClient.stopVirtualCamera() }
                    return
                }
                self.obsVirtualCameraStartedByApp = startedByRequest
                self.isOBSVirtualCameraPublishing = true
                self.isOBSVirtualCameraStarting = false
                self.obsVirtualCameraTask = nil
                self.errorMessage = nil
                self.recordDiagnostic(
                    "OBS virtual camera active",
                    details: startedByRequest ? "Started by Screen Motion Lab." : "OBS camera was already running and remains under OBS control."
                )
            } catch {
                guard self.obsVirtualCameraGeneration == generation else { return }
                self.isOBSVirtualCameraStarting = false
                self.isOBSVirtualCameraPublishing = false
                self.obsVirtualCameraTask = nil
                if self.syphonWasEnabledForOBSVirtualCamera {
                    self.syphonWasEnabledForOBSVirtualCamera = false
                    self.setSyphonPublishing(false)
                }
                self.errorMessage = error.localizedDescription
                self.recordDiagnostic("OBS virtual camera failed", details: error.localizedDescription)
            }
        }
    }

    func setVirtualCameraPublishing(_ enabled: Bool) {
        guard !isShuttingDown || !enabled else { return }
        guard enabled != virtualCameraShouldPublish || enabled != isVirtualCameraPublishing else { return }
        if enabled, let renderingError = renderEngine.renderingError(for: configurationStore.scene) {
            errorMessage = renderingError
            recordDiagnostic("Virtual camera blocked by renderer", details: renderingError)
            return
        }
        virtualCameraShouldPublish = enabled
        virtualCameraRecoveryGeneration &+= 1
        virtualCameraRecoveryTask?.cancel()
        virtualCameraRecoveryTask = nil
        isVirtualCameraRecoveryInProgress = false
        guard enabled else {
            virtualCameraOutput?.stop()
            isVirtualCameraPublishing = false
            errorMessage = nil
            recordDiagnostic("Virtual camera output stopped")
            return
        }
        guard isCapturing else {
            virtualCameraShouldPublish = false
            errorMessage = "Select a screen or window before starting the virtual camera."
            return
        }
        do {
            try makeVirtualCameraOutputIfNeeded().start(
                frameSource: outputFrameBuffer,
                framesPerSecond: configurationStore.scene.outputFramesPerSecond
            )
            isVirtualCameraPublishing = true
            errorMessage = nil
            recordDiagnostic("Virtual camera output started")
        } catch {
            isVirtualCameraPublishing = false
            errorMessage = error.localizedDescription
            recordDiagnostic("Virtual camera output failed", details: error.localizedDescription)
            scheduleVirtualCameraRecovery()
        }
    }

    private func handleVirtualCameraRuntimeFailure(_ error: Error) {
        guard virtualCameraShouldPublish else { return }
        isVirtualCameraPublishing = false
        errorMessage = error.localizedDescription
        recordDiagnostic("Virtual camera output failed during publishing", details: error.localizedDescription)
        scheduleVirtualCameraRecovery()
    }

    private func scheduleVirtualCameraRecovery() {
        guard !isShuttingDown, virtualCameraShouldPublish, virtualCameraRecoveryTask == nil else { return }
        virtualCameraRecoveryGeneration &+= 1
        let generation = virtualCameraRecoveryGeneration
        isVirtualCameraRecoveryInProgress = true
        recordDiagnostic("Virtual camera recovery scheduled")
        virtualCameraRecoveryTask = Task { [weak self] in
            guard let self else { return }
            for attempt in 1...3 {
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 500_000_000)
                guard !Task.isCancelled,
                      self.virtualCameraRecoveryGeneration == generation,
                      self.virtualCameraShouldPublish else { return }
                do {
                    try self.makeVirtualCameraOutputIfNeeded().start(
                        frameSource: self.outputFrameBuffer,
                        framesPerSecond: self.configurationStore.scene.outputFramesPerSecond
                    )
                    self.isVirtualCameraPublishing = true
                    self.isVirtualCameraRecoveryInProgress = false
                    self.virtualCameraRecoveryTask = nil
                    self.errorMessage = nil
                    self.recordDiagnostic("Virtual camera output recovered", details: "Attempt \(attempt) of 3.")
                    return
                } catch {
                    self.errorMessage = error.localizedDescription
                    self.recordDiagnostic("Virtual camera recovery attempt failed", details: "Attempt \(attempt) of 3: \(error.localizedDescription)")
                }
            }
            guard !Task.isCancelled,
                  self.virtualCameraRecoveryGeneration == generation,
                  self.virtualCameraShouldPublish else { return }
            self.virtualCameraRecoveryTask = nil
            self.isVirtualCameraRecoveryInProgress = false
            self.virtualCameraShouldPublish = false
            self.recordDiagnostic("Virtual camera recovery exhausted", details: "Three automatic attempts failed.")
        }
    }

    func toggleEmergencyPrivacyShield() {
        setEmergencyPrivacyShield(!isEmergencyPrivacyShieldActive)
    }

    func setEmergencyPrivacyShield(_ active: Bool) {
        guard active != isEmergencyPrivacyShieldActive else { return }
        if !active && !privacyProtectionAvailable {
            errorMessage = "The privacy shield can only be released after every protected source is available."
            return
        }
        isEmergencyPrivacyShieldActive = active
        renderEngine.setEmergencyPrivacyShield(active)
        updateRenderer()
        if active {
            if isOBSVirtualCameraPublishing || isOBSVirtualCameraStarting {
                setOBSVirtualCameraPublishing(false)
            } else {
                setSyphonPublishing(false)
            }
        }
        errorMessage = nil
    }

    func requestClickEffectsPermission() {
        guard configurationStore.scene.cursor.hasClickEffect else { return }
        inputMonitoringPermissionGranted = CGRequestListenEventAccess() || CGPreflightListenEventAccess()
        guard inputMonitoringPermissionGranted else { return }
        if hasActiveStream {
            clickMonitoringActive = mouseClickMonitor.start()
        }
        startCameraTrackingIfNeeded()
        updateCursorOverlay()
    }

    func updateShortcut(_ action: ShortcutAction, keyCode: UInt32, modifiers: UInt32, enabled: Bool? = nil) {
        guard GlobalShortcut.canRegister(keyCode: keyCode, modifiers: modifiers) else {
            shortcutError = "Use F13–F20 by themselves, or include a modifier key."
            return
        }
        if shortcuts.contains(where: {
            $0.action != action && $0.isEnabled && $0.keyCode == keyCode && $0.modifiers == modifiers
        }) {
            shortcutError = "That key combination is already assigned to another action."
            return
        }
        var shortcut = shortcuts.first(where: { $0.action == action })
            ?? GlobalShortcut.defaults.first(where: { $0.action == action })!
        shortcut.keyCode = keyCode
        shortcut.modifiers = modifiers
        if let enabled { shortcut.isEnabled = enabled }
        shortcutSettings.update(shortcut)
        shortcuts = shortcutSettings.shortcuts
        refreshShortcutRegistration()
        shortcutError = nil
    }

    func setShortcutEnabled(_ action: ShortcutAction, enabled: Bool) {
        guard var shortcut = shortcuts.first(where: { $0.action == action }) else { return }
        shortcut.isEnabled = enabled
        shortcutSettings.update(shortcut)
        shortcuts = shortcutSettings.shortcuts
        refreshShortcutRegistration()
    }

    func restoreDefaultShortcuts() {
        shortcutSettings.restoreDefaults()
        shortcuts = shortcutSettings.shortcuts
        refreshShortcutRegistration()
        shortcutError = nil
    }

    private func refreshShortcutRegistration() {
        guard !isShortcutRecording else {
            shortcutRegistration = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, .disabled) })
            isEmergencyShortcutRegistered = false
            return
        }
        shortcutRegistration = globalHotkeyManager.register(shortcuts)
        isEmergencyShortcutRegistered = shortcutRegistration[.privacyShield] == .registered
    }

    func setShortcutRecording(_ isRecording: Bool) {
        guard isShortcutRecording != isRecording else { return }
        isShortcutRecording = isRecording
        if isRecording {
            globalHotkeyManager.unregisterAll()
            shortcutRegistration = Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, .disabled) })
            isEmergencyShortcutRegistered = false
        } else {
            refreshShortcutRegistration()
        }
    }

    func performShortcut(_ action: ShortcutAction) {
        guard !isShuttingDown else { return }
        switch action {
        case .startCapture:
            startCaptureFromMenu()
        case .stopCapture:
            Task { await stopCapture() }
        case .pauseCamera:
            setCameraPaused(true)
        case .resumeCamera:
            setCameraPaused(false)
        case .lockCamera:
            setCameraLocked(true)
        case .unlockCamera:
            setCameraLocked(false)
        case .zoomIn:
            adjustCameraZoom(by: 1.15)
        case .zoomOut:
            adjustCameraZoom(by: 1 / 1.15)
        case .showFullScreen:
            setCameraHoldPose(.overview)
        case .focusActiveWindow:
            focusActiveWindow()
        case .toggleCameraMode:
            setCameraMode(configurationStore.scene.camera.mode == .manual ? .smart : .manual)
        case .nextProfile:
            configurationStore.selectAdjacentProfile(direction: 1)
            releaseCameraHold()
        case .previousProfile:
            configurationStore.selectAdjacentProfile(direction: -1)
            releaseCameraHold()
        case .privacyShield:
            toggleEmergencyPrivacyShield()
        case .freezeFrame:
            toggleFrameFreeze()
        case .resetCamera:
            isCameraPaused = false
            isCameraLocked = false
            releaseCameraHold()
            updateCameraTarget()
        case .toggleAllDisplays:
            configurationStore.scene.capturesAllDisplays.toggle()
        case .toggleCursorFollowing:
            if configurationStore.scene.camera.mode == .cursorFollow {
                configurationStore.scene.camera.mode = .fullScreen
            }
            configurationStore.scene.cursorFollowOverlayEnabled.toggle()
        case .toggleBackgroundBlur:
            configurationStore.scene.blurMode = configurationStore.scene.blurMode == .background
                ? .off : .background
        case .toggleEntireFrameBlur:
            if configurationStore.scene.blurMode == .entireFrame {
                configurationStore.scene.blurMode = blurModeBeforeEntireFrame
            } else {
                blurModeBeforeEntireFrame = configurationStore.scene.blurMode
                configurationStore.scene.blurMode = .entireFrame
            }
        case .toggleWebcam:
            configurationStore.scene.webcam.enabled.toggle()
        case .toggleWebcamBlur:
            configurationStore.scene.webcam.isBlurred.toggle()
        case .saveReplay:
            Task { await replayBuffer.save() }
        case .toggleMicrophoneMonitoring:
            if microphoneMonitor.isStarting || microphoneMonitor.isRunning {
                microphoneMonitor.stop()
            } else {
                Task { await startMicrophoneMonitoring() }
            }
        case .toggleBroadcastMicrophoneMute:
            toggleBroadcastMicrophoneMute()
        case .toggleBroadcastSystemAudioMute:
            toggleBroadcastSystemAudioMute()
        }
    }

    func setCameraPaused(_ paused: Bool) {
        isCameraPaused = paused
        if paused { setCameraHoldPose(renderEngine.currentCameraPose()) }
        else if !isCameraLocked { releaseCameraHold() }
    }

    func setCameraMode(_ mode: CameraBehaviorMode) {
        var camera = configurationStore.scene.camera
        if mode == .manual {
            let currentPose = cameraHoldPose ?? renderEngine.currentCameraPose()
            camera.centerX = currentPose.centerX
            camera.centerY = currentPose.centerY
            camera.defaultZoom = min(max(currentPose.zoom, camera.minimumZoom), camera.maximumZoom)
        }
        camera.mode = mode
        configurationStore.scene.camera = camera
        if !isCameraLocked && !isCameraPaused {
            cameraHoldPose = nil
        }
    }

    func setCameraLocked(_ locked: Bool) {
        isCameraLocked = locked
        if locked { setCameraHoldPose(renderEngine.currentCameraPose()) }
        else if !isCameraPaused { releaseCameraHold() }
    }

    private func setCameraHoldPose(_ pose: CameraPose) {
        cameraHoldPose = pose
        renderEngine.updateCameraTarget(pose)
    }

    private func releaseCameraHold() {
        cameraHoldPose = nil
        updateCameraTarget()
    }

    private func adjustCameraZoom(by multiplier: Float) {
        let camera = configurationStore.scene.camera
        let current = cameraHoldPose ?? renderEngine.currentCameraPose()
        let pose = CameraPose(
            centerX: current.centerX,
            centerY: current.centerY,
            zoom: min(max(current.zoom * multiplier, camera.minimumZoom), camera.maximumZoom)
        )
        setCameraHoldPose(pose)
    }

    private func focusActiveWindow() {
        guard let sourceFrame,
              let window = activeTargetWindow(),
              let frame = availableWindowFrames[window.id],
              frame.intersects(sourceFrame),
              let rect = normalizedMask(for: window, padding: 0) else {
            errorMessage = "The active window is not available in the current capture source."
            return
        }
        let scene = configurationStore.scene
        let content = sceneContentSize(
            sourceAspect: sourceFrame.width / sourceFrame.height,
            outputAspect: CGFloat(scene.outputWidth) / CGFloat(scene.outputHeight),
            scene: scene
        )
        let origin = sceneContentOrigin(contentSize: content, scene: scene)
        let centerX = Float(rect.x + rect.width / 2)
        let centerY = Float(rect.y + rect.height / 2)
        let targetZoom = zoomToFit(rect, camera: scene.camera, scene: scene)
        let pose = CameraPose(
            centerX: Float(origin.x + CGFloat(centerX) * content.width),
            centerY: Float(origin.y + CGFloat(centerY) * content.height),
            zoom: targetZoom,
            bypassMinimumZoom: targetZoom < scene.camera.minimumZoom,
            bypassMaximumZoom: targetZoom > scene.camera.maximumZoom
        )
        setCameraHoldPose(pose)
    }

    func toggleFrameFreeze() {
        guard hasActiveStream else { return }
        if !isFrameFrozen && frameBuffer.latest.pixelBuffer == nil {
            errorMessage = "Wait for the first capture frame before freezing the output."
            return
        }
        isFrameFrozen.toggle()
        renderEngine.setFrozen(isFrameFrozen)
        errorMessage = nil
    }

    private func synchronizeClickMonitor(for scene: SceneConfiguration, cameraMode: CameraBehaviorMode? = nil) {
        let activeBundleIdentifier = activeTargetBundleIdentifier()
        let effectiveCamera = effectiveCameraConfiguration(for: scene, activeBundleIdentifier: activeBundleIdentifier)
        let resolvedMode = cameraMode ?? effectiveCamera.mode
        let bundleKey = activeBundleIdentifier ?? ""
        let key = "\(hasActiveStream)|\(scene.sceneMode.rawValue)|\(scene.cursor.hasClickEffect)|\(resolvedMode.rawValue)|\(bundleKey)"
        guard clickMonitorConfigurationKey != key else { return }
        clickMonitorConfigurationKey = key
        let shouldMonitor = hasActiveStream
            && (scene.cursor.hasClickEffect || (scene.sceneMode == .screen && sourceFrame != nil && resolvedMode == .clickFocus))
        guard shouldMonitor != clickMonitoringActive else { return }
        guard shouldMonitor else {
            mouseClickMonitor.stop()
            clickMonitoringActive = false
            return
        }
        inputMonitoringPermissionGranted = CGPreflightListenEventAccess()
        clickMonitoringActive = inputMonitoringPermissionGranted && mouseClickMonitor.start()
    }

    private func handleCaptureState(_ state: ScreenCaptureController.State) {
        guard !isShuttingDown else { return }
        defer { updateReplayCapture() }
        switch state {
        case .running(let name):
            recordDiagnostic("Capture started")
            captureAccessConfirmedThisLaunch = true
            screenCapturePermissionGranted = true
            sourceName = name
            hasActiveStream = true
            renderEngine.setCaptureActive(true)
            startPerformanceMonitoring()
            if resumeSyphonAfterCaptureRecovery {
                let hasProtectedWindows = configurationStore.scene.trackedWindows.contains(where: \.isPrivate)
                let syphonCanResume = privacyProtectionAvailable
                    && !hasProtectedWindows
                    && configurationStore.scene.sceneMode != .selectedWindowOnBackground
                resumeSyphonAfterCaptureRecovery = false
                if syphonCanResume { setSyphonPublishing(true) }
            }
            if isSystemSleeping {
                status = .sleeping
                return
            }
            status = .live
            synchronizeClickMonitor(for: configurationStore.scene)
            startWindowRefreshIfNeeded()
            startCameraTrackingIfNeeded()
        case .stopped:
            if webcamOnlyCaptureActive { return }
            recordDiagnostic("Capture stopped")
            hasActiveStream = false
            renderEngine.setCaptureActive(false)
            resetActivePerformanceMetrics()
            isFrameFrozen = false
            renderEngine.setFrozen(false)
            isolatedWindowCaptureActive = false
            mouseClickMonitor.stop()
            clickMonitoringActive = false
            clickMonitorConfigurationKey = nil
            renderEngine.updateCursorState(.hidden)
            smoothedCursorPosition = nil
            lastCursorUpdateTime = 0
            if selectedCaptureFilter == nil || status == .stopping {
                setSyphonPublishing(false)
            }
            windowRefreshTask?.cancel()
            windowRefreshTask = nil
            cameraTrackingTask?.cancel()
            cameraTrackingTask = nil
            if isSystemSleeping {
                status = .sleeping
            } else if status != .failed {
                status = .idle
            }
        case .failed(let message, let domain, let code):
            recordDiagnostic("Capture failed", details: message)
            resumeSyphonAfterCaptureRecovery = resumeSyphonAfterCaptureRecovery || isSyphonPublishing
            hasActiveStream = false
            renderEngine.setCaptureActive(false)
            resetActivePerformanceMetrics()
            isFrameFrozen = false
            renderEngine.setFrozen(false)
            isolatedWindowCaptureActive = false
            mouseClickMonitor.stop()
            clickMonitoringActive = false
            renderEngine.updateCursorState(.hidden)
            smoothedCursorPosition = nil
            lastCursorUpdateTime = 0
            windowRefreshTask?.cancel()
            windowRefreshTask = nil
            cameraTrackingTask?.cancel()
            cameraTrackingTask = nil
            status = isSystemSleeping ? .sleeping : .failed
            if reportScreenPermissionError(NSError(domain: domain, code: code)) {
                frameBuffer.clear()
                suspendSyphonForSafeFrameRefresh()
            } else {
                errorMessage = message
                refreshScreenCapturePermission()
                if !screenCapturePermissionGranted {
                    frameBuffer.clear()
                    suspendSyphonForSafeFrameRefresh()
                }
            }
            if !isSystemSleeping, wakeRecoveryTask == nil, captureRecoveryTask == nil, let filter = selectedCaptureFilter {
                scheduleCaptureRecovery(for: filter, domain: domain, code: code, message: message)
            }
        }
    }

    private func resetActivePerformanceMetrics() {
        if recentRenderSkips != 0 { recentRenderSkips = 0 }
        if frameRate != 0 { frameRate = 0 }
        if outputFrameRate != 0 { outputFrameRate = 0 }
        if processCPUPercent != 0 { processCPUPercent = 0 }
        if frameLatencyMilliseconds != nil { frameLatencyMilliseconds = nil }
    }

    private func handleFrame(width: Int, height: Int, frameRate: Int) {
        let nextSourceSize = "\(width) × \(height)"
        if sourceSize != nextSourceSize { sourceSize = nextSourceSize }
        if self.frameRate != frameRate { self.frameRate = frameRate }
    }

    func refreshAvailableWindows(force: Bool = false) async {
        guard !isShuttingDown, !isSystemSleeping else { return }
        guard !displaySwitchInProgress else {
            if force { windowCatalogRefreshRequested = true }
            return
        }
        guard !isRefreshingWindowCatalog else {
            if force { windowCatalogRefreshRequested = true }
            return
        }
        let requestGeneration = windowCatalogRequestGeneration
        isRefreshingWindowCatalog = true
        defer {
            isRefreshingWindowCatalog = false
            if windowCatalogRefreshRequested, !isShuttingDown, !isSystemSleeping, !displaySwitchInProgress {
                windowCatalogRefreshRequested = false
                Task { @MainActor [weak self] in
                    await self?.refreshAvailableWindows(force: true)
                }
            }
        }
        do {
            let content = try await WindowCatalogRequest.load(timeoutNanoseconds: 1_500_000_000)
            guard !isShuttingDown else { return }
            guard !isSystemSleeping else {
                windowCatalogRefreshRequested = true
                return
            }
            guard requestGeneration == windowCatalogRequestGeneration else {
                windowCatalogRefreshRequested = true
                return
            }
            let ownBundleID = Bundle.main.bundleIdentifier
            let excludeOwnWindows = configurationStore.scene.excludeOwnWindows
            let protectedBundleIDs = Set(alwaysBlurredApplications.map(\.bundleIdentifier))
            let protectedFrames = Dictionary(uniqueKeysWithValues: content.windows.compactMap { window -> (UInt32, CGRect)? in
                guard window.isOnScreen,
                      window.frame.width > 0, window.frame.height > 0,
                      let bundleIdentifier = window.owningApplication?.bundleIdentifier,
                      protectedBundleIDs.contains(bundleIdentifier) else { return nil }
                return (window.windowID, window.frame)
            })
            let refreshedWindows = content.windows
                .filter { window in
                    window.isOnScreen && window.windowLayer == 0
                        && window.frame.width > 0 && window.frame.height > 0
                        && (!excludeOwnWindows || window.owningApplication?.bundleIdentifier != ownBundleID)
                }
                .map { window -> (descriptor: WindowDescriptor, frame: CGRect) in
                    let title = window.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return (
                        descriptor: WindowDescriptor(
                            id: window.windowID,
                            title: title.isEmpty ? "Untitled window" : title,
                            applicationName: window.owningApplication?.applicationName ?? "Unknown app",
                            bundleIdentifier: window.owningApplication?.bundleIdentifier,
                            processID: window.owningApplication?.processID,
                            width: Int(window.frame.width.rounded()),
                            height: Int(window.frame.height.rounded())
                        ),
                        frame: window.frame
                    )
                }
                .sorted {
                    let left = "\($0.descriptor.applicationName) \($0.descriptor.title)".localizedLowercase
                    let right = "\($1.descriptor.applicationName) \($1.descriptor.title)".localizedLowercase
                    if left != right { return left < right }
                    let leftArea = $0.frame.width * $0.frame.height
                    let rightArea = $1.frame.width * $1.frame.height
                    return leftArea == rightArea
                        ? $0.descriptor.id < $1.descriptor.id
                        : leftArea > rightArea
                }
            let refreshedDescriptors = refreshedWindows.map(\.descriptor)
            liveOverlaySources.refreshWindowDimensions(refreshedDescriptors)
            let refreshedFrames = Dictionary(uniqueKeysWithValues: refreshedWindows.map { ($0.descriptor.id, $0.frame) })
            let catalogChanged = refreshedDescriptors != availableWindows
                || refreshedFrames != availableWindowFrames
                || protectedFrames != alwaysBlurredWindowFrames
            let selectedWindowID = configurationStore.scene.sceneMode == .selectedWindowOnBackground
                ? configurationStore.scene.selectedWindowID : nil
            let previousSelectedFrame = selectedWindowID.flatMap { availableWindowFrames[$0] }
            availableWindowFrames = refreshedFrames
            alwaysBlurredWindowFrames = protectedFrames
            if isolatedWindowCaptureActive,
               let selectedWindowID,
               let previousSelectedFrame,
               let currentFrame = refreshedFrames[selectedWindowID],
               abs(previousSelectedFrame.width - currentFrame.width) > 2
                || abs(previousSelectedFrame.height - currentFrame.height) > 2 {
                scheduleSelectedWindowCaptureResize(windowID: selectedWindowID)
            }
            if refreshedDescriptors != availableWindows {
                availableWindows = refreshedDescriptors
            }
            updateActiveTargetWindowName()
            let firstSuccessfulLoad = !windowCatalogLoaded
            windowCatalogLoaded = true
            let selectedWindowIsAvailable = configurationStore.scene.selectedWindowID.map { selectedID in
                availableWindows.contains(where: { $0.id == selectedID })
            } ?? false
            if let bundleIdentifier = configurationStore.scene.selectedWindowBundleIdentifier,
               !selectedWindowIsAvailable {
                let candidates = availableWindows.filter { $0.bundleIdentifier == bundleIdentifier }
                if candidates.count == 1 {
                    configurationStore.scene.selectedWindowID = candidates[0].id
                    if errorMessage == Self.sceneWindowAmbiguityMessage { errorMessage = nil }
                } else if candidates.count > 1, configurationStore.scene.selectedWindowID != nil {
                    configurationStore.scene.selectedWindowID = nil
                    let message = Self.sceneWindowAmbiguityMessage
                    if errorMessage != message {
                        errorMessage = message
                        recordDiagnostic("Scene window restoration was ambiguous", details: bundleIdentifier)
                    }
                }
            }
            if catalogChanged || firstSuccessfulLoad {
                updateBlurMasks()
            }
            if errorMessage == windowCatalogErrorMessage {
                errorMessage = nil
            }
            windowCatalogErrorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard requestGeneration == windowCatalogRequestGeneration else {
                windowCatalogRefreshRequested = true
                return
            }
            let catalogError = error.localizedDescription
            windowCatalogErrorMessage = catalogError
            windowCatalogLoaded = false
            availableWindows = []
            availableWindowFrames = [:]
            alwaysBlurredWindowFrames = [:]
            let scene = configurationStore.scene
            let windowGeometryRequired = windowGeometryFailureRequiresSafeOutput(for: scene)
            privacyProtectionAvailable = !windowGeometryRequired
            blurMasks = []
            privacyMasks = []
            foregroundWindowRect = nil
            if windowGeometryRequired {
                suspendSyphonForSafeFrameRefresh()
                outputFrameBuffer.clear()
            }
            updateBlurMasks()
            errorMessage = catalogError
            recordDiagnostic("Window catalog unavailable", details: catalogError)
        }
    }

    private func scheduleSelectedWindowCaptureResize(windowID: UInt32) {
        selectedWindowResizeTask?.cancel()
        selectedWindowResizeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, !Task.isCancelled,
                  self.hasActiveStream,
                  self.isolatedWindowCaptureActive,
                  self.configurationStore.scene.sceneMode == .selectedWindowOnBackground,
                  self.configurationStore.scene.selectedWindowID == windowID else { return }
            do {
                try await self.withCaptureOperation {
                    try await self.captureController.updateSceneCapture(
                        windowID: windowID,
                        excludeOwnApplication: self.configurationStore.scene.excludeOwnWindows
                    )
                }
            } catch {
                self.errorMessage = "Could not resize the selected window capture: \(error.localizedDescription)"
            }
        }
    }

    private func windowGeometryFailureRequiresSafeOutput(for scene: SceneConfiguration) -> Bool {
        let hasConfiguredWindowMask = scene.trackedWindows.contains { $0.shouldBlur || $0.isPrivate }
        return scene.sceneMode == .selectedWindowOnBackground
            || (scene.blurMode == .selectedWindows && hasConfiguredWindowMask)
            || (scene.blurMode == .background && scene.selectedWindowID != nil)
    }

    func refreshAvailableMicrophones() {
        guard !isShuttingDown else { return }
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        availableMicrophones = discovery.devices
            .map { AudioInputDescriptor(id: $0.uniqueID, name: $0.localizedName) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if configurationStore.scene.capturesMicrophone,
           let selectedID = configurationStore.scene.microphoneDeviceID,
           !availableMicrophones.contains(where: { $0.id == selectedID }) {
            audioRouteStatus = "The selected microphone is unavailable. The active stream will use the macOS default until it reconnects."
        } else {
            audioRouteStatus = nil
        }
    }

    func refreshAudioInputs() {
        guard !isShuttingDown else { return }
        refreshAvailableMicrophones()
        scheduleAudioRouteRefresh()
    }

    private func effectiveMicrophoneDeviceID(for scene: SceneConfiguration) -> String? {
        guard scene.capturesMicrophone,
              let requestedID = scene.microphoneDeviceID,
              availableMicrophones.contains(where: { $0.id == requestedID }) else { return nil }
        return requestedID
    }

    private func applyAudioRoute(_ scene: SceneConfiguration, microphoneDeviceID: String?) async throws {
        guard !isShuttingDown else { throw CancellationError() }
        try await withCaptureOperation {
            guard !self.isShuttingDown else { throw CancellationError() }
            try await captureController.updateOutput(
                framesPerSecond: scene.outputFramesPerSecond,
                maximumCaptureDimension: scene.captureResolutionLimit.rawValue,
                capturesSystemAudio: scene.capturesSystemAudio,
                capturesMicrophone: scene.capturesMicrophone,
                microphoneDeviceID: microphoneDeviceID,
                showsCursor: scene.capturesNativeCursor,
                outputColorSpace: scene.activeOutputColorSpace
            )
        }
    }

    private func observeAudioDeviceChanges() {
        for notification in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            audioDeviceObservers.append(NotificationCenter.default.addObserver(
                forName: notification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isShuttingDown else { return }
                    self.liveOverlaySources.refreshDevices()
                    self.scheduleAudioRouteRefresh()
                    self.scheduleOBSSystemAudioRecovery()
                }
            })
        }
    }

    private func observeAudioHardwareChanges() {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        let properties = [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultInputDevice,
            kAudioHardwarePropertyDefaultOutputDevice,
            kAudioHardwarePropertyProcessObjectList
        ].map { selector in
            AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
        }
        for address in properties {
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isShuttingDown else { return }
                    if address.mSelector == kAudioHardwarePropertyProcessObjectList {
                        if self.obsSystemAudioBridge.isActive,
                           self.obsSystemAudioBridge.needsProcessExclusionRefresh() {
                            self.scheduleOBSSystemAudioTapRefresh()
                        }
                    } else {
                        if address.mSelector == kAudioHardwarePropertyDevices {
                            self.microphoneMonitor.refreshOutputDevices()
                        }
                        self.scheduleAudioRouteRefresh()
                        self.scheduleOBSSystemAudioRecovery()
                    }
                }
            }
            let status = withUnsafePointer(to: address) { addressPointer in
                AudioObjectAddPropertyListenerBlock(
                    systemObject,
                    addressPointer,
                    audioHardwareListenerQueue,
                    listener
                )
            }
            if status == noErr {
                audioHardwareListenerRegistrations.append((address, listener))
            } else {
                recordDiagnostic("Audio hardware listener failed", details: "Could not observe Core Audio property changes (\(status)).")
            }
        }
    }

    private func scheduleOBSSystemAudioRecovery() {
        guard !isShuttingDown, obsSystemAudioBridge.isActive else { return }
        if isConfiguringSystemAudioForOBS {
            needsOBSSystemAudioRefreshAfterConfiguration = true
            return
        }
        guard !obsSystemAudioRecoveryIsRunning else { return }
        obsSystemAudioRecoveryTask?.cancel()
        obsSystemAudioRecoveryTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 600_000_000) } catch { return }
            guard let self,
                  !Task.isCancelled,
                  self.obsSystemAudioBridge.isActive else { return }

            self.obsSystemAudioRecoveryIsRunning = true
            defer {
                self.obsSystemAudioRecoveryIsRunning = false
                self.obsSystemAudioRecoveryTask = nil
                if self.shouldStopOBSAudioAfterConfiguration {
                    self.shouldStopOBSAudioAfterConfiguration = false
                    self.needsOBSSystemAudioRefreshAfterConfiguration = false
                    self.needsOBSSystemAudioTapRefreshAfterConfiguration = false
                    Task { @MainActor [weak self] in await self?.stopSystemAudioForOBS() }
                } else if self.needsOBSSystemAudioTapRefreshAfterConfiguration {
                    self.needsOBSSystemAudioTapRefreshAfterConfiguration = false
                    self.needsOBSSystemAudioRefreshAfterConfiguration = false
                    self.scheduleOBSSystemAudioTapRefresh()
                } else if self.needsOBSSystemAudioRefreshAfterConfiguration {
                    self.needsOBSSystemAudioRefreshAfterConfiguration = false
                    self.scheduleOBSSystemAudioRecovery()
                }
            }
            if self.obsSystemAudioBridge.isPublishedDeviceAvailable(),
               let deviceUID = self.obsSystemAudioBridge.deviceUID {
                guard self.obsWebSocketClient.isConnected else { return }
                do {
                    try await self.syncOBSAudioInputs(systemDeviceUID: deviceUID)
                    guard !Task.isCancelled else { return }
                    self.obsSystemAudioBridge.report("OBS audio sources were refreshed after an audio-device change.")
                    self.recordDiagnostic("OBS audio routes refreshed")
                } catch {
                    self.obsSystemAudioBridge.report("OBS audio route refresh failed: \(error.localizedDescription)", isError: true)
                    self.recordDiagnostic("OBS audio route refresh failed", details: error.localizedDescription)
                }
                return
            }

            self.obsSystemAudioBridge.report("The OBS audio device disappeared; restoring it…")
            self.recordDiagnostic("OBS system audio recovery started")
            self.obsSystemAudioBridge.stop()
            for attempt in 0 ..< 3 {
                guard !Task.isCancelled else { return }
                do {
                    let deviceUID = try self.obsSystemAudioBridge.start()
                    if self.obsWebSocketClient.isConnected {
                        try await self.syncOBSAudioInputs(systemDeviceUID: deviceUID)
                    }
                    guard !Task.isCancelled else { return }
                    self.obsSystemAudioBridge.report("System audio was restored for OBS.")
                    self.recordDiagnostic("OBS system audio recovered", details: "Attempt \(attempt + 1)")
                    return
                } catch {
                    self.obsSystemAudioBridge.report("Restoring OBS system audio (attempt \(attempt + 1) of 3): \(error.localizedDescription)")
                    self.recordDiagnostic("OBS system audio recovery attempt failed", details: error.localizedDescription)
                    guard attempt < 2 else { break }
                    do { try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 700_000_000) } catch { return }
                }
            }
            await self.cleanupOBSAudioInputsAfterRecoveryFailure()
            self.obsSystemAudioBridge.report("OBS system audio could not be restored. Use Send system audio to OBS to retry.", isError: true)
        }
    }

    private func scheduleOBSSystemAudioTapRefresh() {
        guard !isShuttingDown, obsSystemAudioBridge.isActive else { return }
        if obsSystemAudioTapRefreshTask != nil {
            needsOBSSystemAudioTapRefreshAfterConfiguration = true
            return
        }
        obsSystemAudioTapRefreshTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
            guard let self,
                  !Task.isCancelled,
                  self.obsSystemAudioBridge.isActive else { return }
            guard !self.isConfiguringSystemAudioForOBS,
                  !self.obsSystemAudioRecoveryIsRunning else {
                self.needsOBSSystemAudioTapRefreshAfterConfiguration = true
                self.obsSystemAudioTapRefreshTask = nil
                return
            }

            self.obsSystemAudioRecoveryIsRunning = true
            defer {
                self.obsSystemAudioRecoveryIsRunning = false
                self.obsSystemAudioTapRefreshTask = nil
                if self.shouldStopOBSAudioAfterConfiguration {
                    self.shouldStopOBSAudioAfterConfiguration = false
                    self.needsOBSSystemAudioRefreshAfterConfiguration = false
                    self.needsOBSSystemAudioTapRefreshAfterConfiguration = false
                    Task { @MainActor [weak self] in await self?.stopSystemAudioForOBS() }
                } else if self.needsOBSSystemAudioTapRefreshAfterConfiguration {
                    self.needsOBSSystemAudioTapRefreshAfterConfiguration = false
                    self.needsOBSSystemAudioRefreshAfterConfiguration = false
                    self.scheduleOBSSystemAudioTapRefresh()
                } else if self.needsOBSSystemAudioRefreshAfterConfiguration {
                    self.needsOBSSystemAudioRefreshAfterConfiguration = false
                    self.scheduleOBSSystemAudioRecovery()
                }
            }
            self.obsSystemAudioBridge.report("Refreshing the system audio exclusion for OBS…")
            self.recordDiagnostic("OBS audio exclusion refresh started")
            self.obsSystemAudioBridge.stop()
            for attempt in 0 ..< 3 {
                guard !Task.isCancelled else { return }
                do {
                    let deviceUID = try self.obsSystemAudioBridge.start()
                    if self.obsWebSocketClient.isConnected {
                        try await self.syncOBSAudioInputs(systemDeviceUID: deviceUID)
                    }
                    guard !Task.isCancelled else { return }
                    self.obsSystemAudioBridge.report("System audio is routed to OBS with current process exclusions.")
                    self.recordDiagnostic("OBS audio exclusion refreshed", details: "Attempt \(attempt + 1)")
                    return
                } catch {
                    self.obsSystemAudioBridge.report("Refreshing the OBS audio exclusion (attempt \(attempt + 1) of 3): \(error.localizedDescription)")
                    self.recordDiagnostic("OBS audio exclusion refresh failed", details: error.localizedDescription)
                    guard attempt < 2 else { break }
                    do { try await Task.sleep(nanoseconds: UInt64(attempt + 1) * 700_000_000) } catch { return }
                }
            }
            await self.cleanupOBSAudioInputsAfterRecoveryFailure()
            self.obsSystemAudioBridge.report("The system audio exclusion could not be refreshed. Use Send system audio to OBS to retry.", isError: true)
        }
    }

    private func scheduleAudioRouteRefresh() {
        guard !isShuttingDown else { return }
        audioRouteRefreshTask?.cancel()
        audioRouteRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self, !self.isShuttingDown else { return }
            self.refreshAvailableMicrophones()
            guard self.configurationStore.scene.capturesMicrophone || self.configurationStore.scene.capturesSystemAudio,
                  self.hasActiveStream else { return }

            let scene = self.configurationStore.scene
            let effectiveID = self.effectiveMicrophoneDeviceID(for: scene)
            do {
                try await self.applyAudioRoute(scene, microphoneDeviceID: effectiveID)
                guard !Task.isCancelled, !self.isShuttingDown else { return }
                self.recordDiagnostic(
                    "Audio route refreshed",
                    details: [
                        scene.capturesMicrophone
                            ? (effectiveID == nil ? "Using the macOS default microphone." : "Selected microphone connected.")
                            : "Microphone capture is disabled.",
                        scene.capturesSystemAudio ? "System audio route refreshed." : "System audio capture is disabled."
                    ].joined(separator: " ")
                )
            } catch {
                guard !Task.isCancelled, !self.isShuttingDown else { return }
                guard effectiveID != nil else {
                    self.audioRouteStatus = "The audio route could not be refreshed: \(error.localizedDescription)"
                    self.recordDiagnostic("Audio input refresh failed", details: error.localizedDescription)
                    return
                }
                do {
                    try await self.applyAudioRoute(scene, microphoneDeviceID: nil)
                    guard !Task.isCancelled, !self.isShuttingDown else { return }
                    self.audioRouteStatus = "The selected microphone rejected the updated format. Using the macOS default until it reconnects."
                    self.recordDiagnostic("Audio input fell back to the system default", details: error.localizedDescription)
                } catch {
                    guard !Task.isCancelled, !self.isShuttingDown else { return }
                    self.audioRouteStatus = "The audio route could not be refreshed: \(error.localizedDescription)"
                    self.recordDiagnostic("Audio input refresh failed", details: error.localizedDescription)
                }
            }
        }
    }

    func refreshScreenCapturePermission() {
        let allowed = CGPreflightScreenCaptureAccess()
        let newlyAllowed = allowed && !fullScreenRecordingPermissionGranted
        if fullScreenRecordingPermissionGranted != allowed { fullScreenRecordingPermissionGranted = allowed }
        let canCapture = allowed || captureAccessConfirmedThisLaunch
        if screenCapturePermissionGranted != canCapture { screenCapturePermissionGranted = canCapture }
        guard allowed else { return }
        if screenCapturePermissionRestartNeeded { screenCapturePermissionRestartNeeded = false }
        if errorMessage == Self.capturePermissionMessage {
            errorMessage = nil
            if status == .failed && !isEmergencyPrivacyShieldActive { status = .idle }
        }
        guard newlyAllowed, didHandleApplicationStartup, !isShuttingDown else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.isShuttingDown, self.fullScreenRecordingPermissionGranted else { return }
            self.configureLiveOverlays(self.configurationStore.scene, retryWindows: true)
            if self.outputsSystemAudioToOBS && !self.obsSystemAudioBridge.isActive {
                Task { await self.configureSystemAudioForOBS() }
            }
            await self.restoreStartupCaptureIfReady()
        }
    }

    @discardableResult
    private func reportScreenPermissionError(_ error: Error) -> Bool {
        let failure = error as NSError
        guard failure.domain == SCStreamErrorDomain, failure.code == SCStreamError.Code.userDeclined.rawValue else { return false }
        refreshScreenCapturePermission()
        guard !fullScreenRecordingPermissionGranted else { return false }
        captureAccessConfirmedThisLaunch = false
        if screenCapturePermissionGranted { screenCapturePermissionGranted = false }
        errorMessage = Self.capturePermissionMessage
        scheduleScreenPermissionRecheck(for: 4)
        return true
    }

    func recheckPrivacyPermissions() {
        guard !isShuttingDown else { return }
        refreshScreenCapturePermission()
        let inputAllowed = CGPreflightListenEventAccess()
        if inputMonitoringPermissionGranted != inputAllowed {
            if hasActiveStream { refreshClickPermissionState() }
            else { inputMonitoringPermissionGranted = inputAllowed }
        }
        let cameraAuthorization = AVCaptureDevice.authorizationStatus(for: .video)
        if cameraAuthorization != lastCameraAuthorization {
            lastCameraAuthorization = cameraAuthorization
            liveOverlaySources.refreshDevices()
        }
        scheduleScreenPermissionRecheck(for: 4)
    }

    private func scheduleScreenPermissionRecheck(for duration: TimeInterval) {
        guard !fullScreenRecordingPermissionGranted, !isShuttingDown else { return }
        screenPermissionRecheckDeadline = max(screenPermissionRecheckDeadline, ProcessInfo.processInfo.systemUptime + duration)
        guard screenPermissionRecheckTask == nil else { return }
        screenPermissionRecheckTask = Task { @MainActor [weak self] in
            defer { self?.screenPermissionRecheckTask = nil }
            var delay = 0.25
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, !self.isShuttingDown else { return }
                self.refreshScreenCapturePermission()
                if self.fullScreenRecordingPermissionGranted
                    || ProcessInfo.processInfo.systemUptime >= self.screenPermissionRecheckDeadline { return }
                delay = min(delay * 2, 2)
            }
        }
    }

    func openScreenRecordingSettings() {
        refreshScreenCapturePermission()
        if !fullScreenRecordingPermissionGranted {
            screenCapturePermissionRestartNeeded = true
            scheduleScreenPermissionRecheck(for: 30)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func requestScreenCapturePermission() {
        refreshScreenCapturePermission()
        guard !fullScreenRecordingPermissionGranted else { return }
        guard !didRequestFullScreenRecordingPermissionThisLaunch else {
            openScreenRecordingSettings()
            return
        }
        didRequestFullScreenRecordingPermissionThisLaunch = true
        _ = CGRequestScreenCaptureAccess()
        refreshScreenCapturePermission()
        if !fullScreenRecordingPermissionGranted {
            screenCapturePermissionRestartNeeded = true
            scheduleScreenPermissionRecheck(for: 30)
        }
    }

    func refreshCameraSources() async {
        guard !isShuttingDown else { return }
        refreshScreenCapturePermission()
        configureLiveOverlays(configurationStore.scene, retryWindows: true)
        if fullScreenRecordingPermissionGranted { await refreshAvailableWindows(force: true) }
    }

    private func configureLiveOverlays(_ scene: SceneConfiguration, retryWindows: Bool = false) {
        liveOverlaySources.configure(scene: scene,
            blockedBundles: Set(alwaysBlurredApplications.map(\.bundleIdentifier)), retryWindows: retryWindows)
    }

    func restartApplicationToApplyPermission() {
        (NSApp.delegate as? ScreenMotionLabApplicationDelegate)?.restartApplication()
    }

    func recordDiagnostic(_ event: String, details: String? = nil) {
        diagnosticEntries.append(DiagnosticEntry(event: event, details: details))
        if diagnosticEntries.count > 300 {
            diagnosticEntries.removeFirst(diagnosticEntries.count - 300)
        }
    }

    func clearDiagnostics() {
        diagnosticEntries.removeAll(keepingCapacity: true)
    }

    private func handleApplicationActivation() {
        guard !isShuttingDown else { return }
        loginItemStatus = SMAppService.mainApp.status
        recheckPrivacyPermissions()
        guard hasActiveStream, !webcamOnlyCaptureActive, !screenCapturePermissionGranted, !permissionRevocationStopInProgress else { return }
        permissionRevocationStopInProgress = true
        recordDiagnostic("Screen Recording permission revoked; output hidden")
        setEmergencyPrivacyShield(true)
        errorMessage = "Screen Recording permission was revoked. Output is hidden until access is restored and the capture source is selected again."
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.stopCapture()
            guard !self.isShuttingDown else { return }
            self.errorMessage = "Screen Recording permission was revoked. Restore access in System Settings, then choose the capture source again."
            self.status = .failed
            self.permissionRevocationStopInProgress = false
        }
    }

    private func handleSystemWillSleep() async {
        guard !isShuttingDown else { return }
        captureSourceGeneration &+= 1
        windowCatalogRequestGeneration &+= 1
        captureSourceTransitionGeneration &+= 1
        captureSourceTransitionTask?.cancel()
        captureSourceTransitionTask = nil
        wakeRecoveryTask?.cancel()
        wakeRecoveryTask = nil
        captureRecoveryTask?.cancel()
        captureRecoveryTask = nil
        captureRecoveryGeneration &+= 1
        isSystemSleeping = true
        microphoneMonitor.stop()
        updateReplayCapture()
        shouldResumeAfterWake = isCapturing && selectedCaptureFilter != nil
        recordDiagnostic("System entering sleep", details: shouldResumeAfterWake ? "Capture will resume after wake." : nil)
        resumeSyphonAfterWake = isSyphonPublishing
        setSyphonPublishing(false)
        if isRecording { await stopRecording() }
        guard !isShuttingDown else { return }
        frameBuffer.clear()
        outputFrameBuffer.clear()
        guard shouldResumeAfterWake else {
            status = .sleeping
            return
        }
        isFrameFrozen = false
        renderEngine.setFrozen(false)
        status = .sleeping
    }

    private func handleSystemDidWake() {
        guard !isShuttingDown else { return }
        isSystemSleeping = false
        refreshScreenCapturePermission()
        refreshAvailableDisplays()
        recordDiagnostic("System woke", details: shouldResumeAfterWake ? "Attempting to restore capture." : nil)
        guard shouldResumeAfterWake, let filter = selectedCaptureFilter else {
            if status == .sleeping { status = hasActiveStream ? .live : .idle }
            return
        }
        let sourceGeneration = captureSourceGeneration
        wakeRecoveryTask?.cancel()
        status = .recovering
        wakeRecoveryTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, self.captureSourceGeneration == sourceGeneration else { return }
            self.refreshScreenCapturePermission()
            guard self.screenCapturePermissionGranted else {
                self.errorMessage = "Screen Recording permission is unavailable. Grant it in System Settings → Privacy & Security, then choose the capture source again."
                self.status = .failed
                self.shouldResumeAfterWake = false
                self.resumeSyphonAfterWake = false
                self.recordDiagnostic("Wake recovery stopped", details: "Screen Recording permission is unavailable.")
                return
            }
            do {
                try await self.withCaptureOperation {
                    try await self.captureController.stop(hideOutput: true)
                }
            } catch {
                NSLog("Screen Motion Lab could not stop the suspended capture stream: %@", error.localizedDescription)
            }
            guard !Task.isCancelled, self.captureSourceGeneration == sourceGeneration else { return }
            await self.received(
                filter: filter,
                isRecoveryAttempt: true,
                expectedSourceGeneration: sourceGeneration
            )
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled,
                  self.captureSourceGeneration == sourceGeneration,
                  self.shouldResumeAfterWake,
                  self.status == .failed else { return }
            self.status = .recovering
            self.errorMessage = "Capture did not resume after wake; retrying once."
            self.recordDiagnostic("Wake recovery retry")
            await self.received(
                filter: filter,
                isRecoveryAttempt: true,
                expectedSourceGeneration: sourceGeneration
            )
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if self.captureSourceGeneration == sourceGeneration && self.status == .failed {
                self.shouldResumeAfterWake = false
                self.resumeSyphonAfterWake = false
                self.recordDiagnostic("Wake recovery failed", details: self.errorMessage)
            }
        }
    }

    private func scheduleCaptureRecovery(
        for filter: SCContentFilter,
        domain: String,
        code: Int,
        message: String
    ) {
        let transientScreenCaptureCodes: Set<Int> = [-3802, -3805, -3811, -3821]
        guard domain == (SCStreamErrorDomain as String),
              !isShuttingDown,
              transientScreenCaptureCodes.contains(code),
              !isSystemSleeping,
              !permissionRevocationStopInProgress,
              captureRecoveryTask == nil else { return }

        if !screenCapturePermissionGranted {
            errorMessage = "Capture stopped and cannot be restored until Screen Recording permission is available."
            recordDiagnostic("Automatic capture recovery unavailable", details: "Screen Recording permission is missing.")
            return
        }

        resumeSyphonAfterCaptureRecovery = resumeSyphonAfterCaptureRecovery || isSyphonPublishing
        captureRecoveryGeneration &+= 1
        let recoveryGeneration = captureRecoveryGeneration
        let sourceGeneration = captureSourceGeneration
        status = .recovering
        recordDiagnostic("Transient capture error; recovery scheduled", details: "\(domain) / \(code): \(message)")
        captureRecoveryTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.captureRecoveryGeneration == recoveryGeneration {
                    self.captureRecoveryTask = nil
                }
            }

            while self.captureRecoveryAttempts < 2, !Task.isCancelled {
                self.captureRecoveryAttempts += 1
                let attempt = self.captureRecoveryAttempts
                self.status = .recovering
                self.recordDiagnostic("Capture recovery attempt", details: "Attempt \(attempt) of 2.")
                try? await Task.sleep(nanoseconds: UInt64(attempt) * 700_000_000)
                guard !Task.isCancelled,
                      self.captureRecoveryGeneration == recoveryGeneration,
                      self.captureSourceGeneration == sourceGeneration else { return }
                self.refreshScreenCapturePermission()
                guard self.screenCapturePermissionGranted else {
                    self.frameBuffer.clear()
                    self.suspendSyphonForSafeFrameRefresh()
                    self.errorMessage = "Screen Recording permission is unavailable. Restore access, then choose the capture source again."
                    self.status = .failed
                    self.recordDiagnostic("Capture recovery stopped", details: "Screen Recording permission was revoked.")
                    return
                }

                do {
                    try await self.withCaptureOperation {
                        try await self.captureController.stop(hideOutput: true, preservesSourcePlaceholder: true)
                    }
                } catch {
                    NSLog("Screen Motion Lab could not stop the failed capture stream: %@", error.localizedDescription)
                }
                guard !Task.isCancelled,
                      self.captureRecoveryGeneration == recoveryGeneration,
                      self.captureSourceGeneration == sourceGeneration else { return }
                await self.received(
                    filter: filter,
                    isRecoveryAttempt: true,
                    expectedSourceGeneration: sourceGeneration
                )
                try? await Task.sleep(nanoseconds: 900_000_000)
                guard !Task.isCancelled,
                      self.captureRecoveryGeneration == recoveryGeneration,
                      self.captureSourceGeneration == sourceGeneration else { return }
                if self.hasActiveStream {
                    self.recordDiagnostic("Capture recovered", details: "Automatic recovery succeeded on attempt \(attempt).")
                    Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 30_000_000_000)
                        guard let self,
                              self.captureRecoveryGeneration == recoveryGeneration,
                              self.hasActiveStream else { return }
                        self.captureRecoveryAttempts = 0
                    }
                    return
                }
            }

            guard !Task.isCancelled,
                  self.captureRecoveryGeneration == recoveryGeneration,
                  self.captureSourceGeneration == sourceGeneration else { return }
            self.errorMessage = "Capture stopped after two automatic recovery attempts. Choose the source again or inspect Diagnostics."
            self.status = .failed
            self.resumeSyphonAfterCaptureRecovery = false
            self.recordDiagnostic("Capture recovery exhausted", details: "Two automatic attempts failed.")
        }
    }

    func refreshAvailableDisplays() {
        guard !isShuttingDown else { return }
        let previousDisplays = availableDisplays
        availableDisplays = NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return DisplayDescriptor(
                id: number.uint32Value,
                name: screen.localizedName,
                frame: screen.frame,
                isMain: number.uint32Value == CGMainDisplayID(),
                backingScale: screen.backingScaleFactor
            )
        }
        .sorted { left, right in
            if left.isMain != right.isMain { return left.isMain }
            return left.name.localizedCaseInsensitiveCompare(right.name) == .orderedAscending
        }

        if let disconnectedDisplayID, availableDisplays.contains(where: { $0.id == disconnectedDisplayID }),
           !previousDisplays.contains(where: { $0.id == disconnectedDisplayID }) {
            let generation = captureSourceGeneration
            Task { await restoreDisconnectedDisplay(disconnectedDisplayID, generation: generation) }
            return
        }

        if configurationStore.scene.capturesAllDisplays,
           isDisplayCaptureSource,
           hasActiveStream,
           previousDisplays != availableDisplays {
            monitorSwitchStatus = "Display arrangement changed; updating the canvas."
            Task { await restartCaptureForDisplayArrangement() }
            return
        }

        guard isDisplayCaptureSource, let sourceDisplayID else { return }
        if let previous = previousDisplays.first(where: { $0.id == sourceDisplayID }),
           let current = availableDisplays.first(where: { $0.id == sourceDisplayID }) {
            if previous.frame != current.frame || previous.backingScale != current.backingScale {
                monitorSwitchStatus = "Display geometry changed; updating capture."
                Task { await switchCaptureDisplay(to: sourceDisplayID, reconfigureCurrentDisplay: true) }
            }
            return
        }
        guard !availableDisplays.contains(where: { $0.id == sourceDisplayID }) else { return }

        self.sourceDisplayID = nil
        sourceFrame = nil
        privacyProtectionAvailable = false
        foregroundWindowRect = nil
        frameBuffer.clear(sourceUnavailable: true)
        updateBlurMasks()
        updateRenderer()
        let behavior = configurationStore.scene.monitorSwitchingBehavior
        if behavior != .locked,
           let fallback = availableDisplays.first(where: \.isMain)?.id ?? availableDisplays.first?.id {
            monitorSwitchStatus = "Selected display disconnected; switching to an available display."
            Task { await switchCaptureDisplay(to: fallback) }
        } else {
            disconnectedDisplayID = sourceDisplayID
            monitorSwitchStatus = "Selected display disconnected. Waiting for it to reconnect."
            errorMessage = monitorSwitchStatus
            status = .failed
            hasActiveStream = false
            renderEngine.setCaptureActive(false)
            isDisplayCaptureSource = false
            let generation = captureSourceGeneration
            Task {
                try? await withCaptureOperation {
                    guard self.captureSourceGeneration == generation, self.disconnectedDisplayID == sourceDisplayID else { return }
                    try await captureController.stop(hideOutput: true, preservesSourcePlaceholder: true)
                }
            }
        }
    }

    private func restoreDisconnectedDisplay(_ id: CGDirectDisplayID, generation: UInt64) async {
        do {
            let content = try await WindowCatalogRequest.load(
                timeoutNanoseconds: 5_000_000_000, onScreenWindowsOnly: false
            )
            guard !isShuttingDown, !isSystemSleeping, captureSourceGeneration == generation,
                  disconnectedDisplayID == id, let display = content.displays.first(where: { $0.displayID == id }) else { return }
            disconnectedDisplayID = nil
            await received(filter: SCContentFilter(display: display, excludingWindows: []),
                           isRecoveryAttempt: true, expectedSourceGeneration: generation)
        } catch {
            guard captureSourceGeneration == generation, disconnectedDisplayID == id else { return }
            errorMessage = "Could not reconnect the display: \(error.localizedDescription)"
        }
    }

    func switchCaptureDisplay(to displayID: CGDirectDisplayID, reconfigureCurrentDisplay: Bool = false) async {
        guard isDisplayCaptureSource,
              configurationStore.scene.sceneMode == .screen,
              hasActiveStream,
              !displaySwitchInProgress else { return }
        guard availableDisplays.contains(where: { $0.id == displayID }) else {
            monitorSwitchStatus = "That display is no longer available."
            return
        }
        guard sourceDisplayID != displayID || reconfigureCurrentDisplay else { return }

        displaySwitchInProgress = true
        defer {
            displaySwitchInProgress = false
            if windowCatalogRefreshRequested, !isShuttingDown, !isSystemSleeping {
                windowCatalogRefreshRequested = false
                Task { @MainActor [weak self] in
                    await self?.refreshAvailableWindows(force: true)
                }
            }
        }
        windowCatalogRequestGeneration &+= 1
        windowCatalogLoaded = false
        availableWindows = []
        availableWindowFrames = [:]
        blurMasks = []
        privacyMasks = []
        foregroundWindowRect = nil
        let sourceGeneration = captureSourceGeneration
        pendingDisplayCandidateID = nil
        let displayName = availableDisplays.first(where: { $0.id == displayID })?.name ?? "display"
        monitorSwitchStatus = "Switching capture to \(displayName)…"
        suspendSyphonForSafeFrameRefresh()
        privacyProtectionAvailable = false
        foregroundWindowRect = nil
        outputFrameBuffer.clear()
        updateRenderer()
        do {
            let selection = try await withCaptureOperation {
                guard sourceGeneration == self.captureSourceGeneration else {
                    throw CancellationError()
                }
                return try await captureController.switchDisplayCapture(
                    to: displayID,
                    excludeOwnApplication: configurationStore.scene.excludeOwnWindows
                )
            }
            guard sourceGeneration == captureSourceGeneration else { return }
            sourceDisplayID = displayID
            sourceFrame = selection.frame
            sourceName = displayName
            selectedCaptureFilter = selection.filter
            rememberCaptureSource(
                selection.filter,
                content: selection.shareableContent,
                expectedSourceGeneration: sourceGeneration
            )
            guard sourceGeneration == captureSourceGeneration else { return }
            monitorSwitchStatus = "Capturing \(displayName)."
            frameBuffer.clear()
            outputFrameBuffer.clear()
            windowCatalogLoaded = false
            availableWindows = []
            availableWindowFrames = [:]
            blurMasks = []
            privacyMasks = []
            foregroundWindowRect = nil
            updateBlurMasks()
            updateRenderer()
            Task { @MainActor [weak self] in
                await self?.refreshAvailableWindows(force: true)
            }
        } catch {
            guard sourceGeneration == captureSourceGeneration, !isShuttingDown else { return }
            monitorSwitchStatus = "Could not switch display: \(error.localizedDescription)"
            errorMessage = error.localizedDescription
            frameBuffer.clear()
            outputFrameBuffer.clear()
            updateBlurMasks()
            updateRenderer()
            windowCatalogRefreshRequested = true
        }
    }

    func addApplicationCameraRule(bundleIdentifier: String) {
        guard let application = availableWindows.first(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
        var rules = configurationStore.scene.applicationRules
        if let index = rules.firstIndex(where: { $0.bundleIdentifier == bundleIdentifier }) {
            rules[index].isEnabled = true
        } else {
            rules.append(ApplicationCameraRule(
                bundleIdentifier: bundleIdentifier,
                applicationName: application.applicationName
            ))
        }
        configurationStore.scene.applicationRules = rules
    }

    func addAlwaysBlurredApplication(at url: URL) {
        guard let bundle = Bundle(url: url),
              let bundleIdentifier = bundle.bundleIdentifier,
              !bundleIdentifier.isEmpty,
              bundleIdentifier != Bundle.main.bundleIdentifier,
              !alwaysBlurredApplications.contains(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        alwaysBlurredApplications.append(.init(bundleIdentifier: bundleIdentifier, name: name))
        alwaysBlurredApplications.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        saveAlwaysBlurredApplications()
        refreshAlwaysBlurredWindowRules()
    }

    func removeAlwaysBlurredApplication(_ bundleIdentifier: String) {
        guard bundleIdentifier != AlwaysBlurredApplication.passwords.bundleIdentifier else { return }
        alwaysBlurredApplications.removeAll { $0.bundleIdentifier == bundleIdentifier }
        saveAlwaysBlurredApplications()
        refreshAlwaysBlurredWindowRules()
    }

    private func saveAlwaysBlurredApplications() {
        let custom = alwaysBlurredApplications.filter {
            $0.bundleIdentifier != AlwaysBlurredApplication.passwords.bundleIdentifier
        }
        if let data = try? JSONEncoder().encode(custom) {
            UserDefaults.standard.set(data, forKey: Self.alwaysBlurredApplicationsKey)
        }
    }

    private func refreshAlwaysBlurredWindowRules() {
        if !configurationStore.scene.enabledCameraSources.isEmpty { configureLiveOverlays(configurationStore.scene) }
        alwaysBlurredWindowFrames = [:]
        windowCatalogLoaded = false
        updateBlurMasks()
        Task { @MainActor [weak self] in
            await self?.refreshAvailableWindows(force: true)
        }
    }

    private func startWindowRefreshIfNeeded() {
        let scene = configurationStore.scene
        let needsWindowGeometry = !alwaysBlurredApplications.isEmpty
                || (scene.webcam.enabled && scene.webcam.adaptsSize)
                || scene.blurMode == .selectedWindows
                || scene.blurMode == .background
                || scene.trackedWindows.contains(where: \.isPrivate)
                || scene.sceneMode == .selectedWindowOnBackground
                || (sourceFrame != nil && (
                    (scene.camera.mode == .smart || scene.camera.mode == .windowFocus)
                        || scene.monitorSwitchingBehavior == .followActiveWindow
                        || scene.monitorSwitchingBehavior == .followCursorOrActiveWindow
                        || scene.applicationRules.contains(where: { rule in
                            guard rule.isEnabled else { return false }
                            let effective = rule.applying(to: scene.camera)
                            return effective.mode == .smart || effective.mode == .windowFocus
                        })
                ))
        guard needsWindowGeometry, hasActiveStream else {
            windowRefreshTask?.cancel()
            windowRefreshTask = nil
            blurMasks = []
            alwaysBlurMasks = []
            if !configurationStore.scene.trackedWindows.contains(where: \.isPrivate) { privacyMasks = [] }
            if configurationStore.scene.sceneMode != .selectedWindowOnBackground { foregroundWindowRect = nil }
            return
        }
        guard windowRefreshTask == nil else { return }
        windowRefreshTask?.cancel()
        windowRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAvailableWindows()
                let interval = self?.windowCatalogRefreshIntervalNanoseconds ?? 1_000_000_000
                try? await Task.sleep(nanoseconds: interval)
            }
        }
    }

    private var windowCatalogRefreshIntervalNanoseconds: UInt64 {
        let scene = configurationStore.scene
        let protectedBundleIDs = Set(alwaysBlurredApplications.map(\.bundleIdentifier))
        if NSWorkspace.shared.runningApplications.contains(where: { application in
            application.bundleIdentifier.map(protectedBundleIDs.contains) == true
        }) {
            return 150_000_000
        }
        if scene.trackedWindows.contains(where: \.isPrivate)
            || scene.blurMode == .background
            || scene.sceneMode == .selectedWindowOnBackground
            || (scene.sceneMode == .screen && (scene.camera.mode == .smart || scene.camera.mode == .windowFocus)) {
            return 200_000_000
        }
        if scene.blurMode == .selectedWindows || scene.blurMode == .background {
            return 500_000_000
        }
        return 500_000_000
    }

    private func updateBlurMasks() {
        guard let sourceFrame, sourceFrame.width > 0, sourceFrame.height > 0 else {
            blurMasks = []
            alwaysBlurMasks = []
            privacyMasks = []
            foregroundWindowRect = nil
            privacyProtectionAvailable = configurationStore.scene.trackedWindows.filter(\.isPrivate).isEmpty
            updateRenderer()
            return
        }
        let scene = configurationStore.scene
        if scene.sceneMode == .selectedWindowOnBackground {
            let isolatedWindow = scene.selectedWindowID.flatMap { selectedID in
                availableWindows.first(where: { $0.id == selectedID })
            }
            let fullFrameMask = NormalizedBlurMask(x: 0, y: 0, width: 1, height: 1)
            let protectedBundleIDs = Set(alwaysBlurredApplications.map(\.bundleIdentifier))
            let selectedBundleID = isolatedWindow?.bundleIdentifier ?? scene.selectedWindowBundleIdentifier
            alwaysBlurMasks = !windowCatalogLoaded
                || selectedBundleID.map(protectedBundleIDs.contains) == true
                ? [fullFrameMask] : []
            let isolatedWindowShouldBlur = isolatedWindow.map { window in
                scene.trackedWindows.contains(where: { $0.id == window.id && $0.shouldBlur })
            } == true
            blurMasks = (scene.blurMode == .background || (scene.blurMode == .selectedWindows && isolatedWindowShouldBlur))
                ? [fullFrameMask]
                : []
            privacyMasks = []
            foregroundWindowRect = isolatedWindow.map { _ in fullFrameMask }
            let selectedWindowIsPrivate = scene.selectedWindowID.map { selectedID in
                scene.trackedWindows.contains(where: { $0.id == selectedID && $0.isPrivate })
            } ?? false
            privacyProtectionAvailable = windowCatalogLoaded
                && isolatedWindowCaptureActive
                && isolatedWindow != nil
                && !selectedWindowIsPrivate
            if !privacyProtectionAvailable { suspendSyphonForSafeFrameRefresh() }
            updateRenderer()
            resumeSyphonAfterSafeFrameRefreshIfReady()
            return
        }
        let targetIDs: Set<UInt32>
        switch scene.blurMode {
        case .off, .entireFrame:
            targetIDs = []
        case .selectedWindows:
            targetIDs = Set(scene.trackedWindows.filter(\.shouldBlur).map(\.id))
        case .background:
            if let selectedWindowID = scene.selectedWindowID {
                targetIDs = [selectedWindowID]
            } else {
                targetIDs = []
            }
        }

        func masks(for ids: Set<UInt32>) -> [NormalizedBlurMask] {
            let padding = CGFloat(scene.blurMaskPadding)
            return availableWindows.compactMap { window in
                guard ids.contains(window.id), let frame = availableWindowFrames[window.id] else { return nil }
                let expanded = frame.insetBy(dx: -padding, dy: -padding)
                let clipped = expanded.intersection(sourceFrame)
                guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
                return NormalizedBlurMask(
                    x: Float((clipped.minX - sourceFrame.minX) / sourceFrame.width),
                    y: Float((clipped.minY - sourceFrame.minY) / sourceFrame.height),
                    width: Float(clipped.width / sourceFrame.width),
                    height: Float(clipped.height / sourceFrame.height)
                )
            }
        }
        blurMasks = masks(for: targetIDs)
        let protectedMasks = alwaysBlurredWindowFrames.keys.sorted().compactMap { id -> NormalizedBlurMask? in
            guard let frame = alwaysBlurredWindowFrames[id] else { return nil }
            let clipped = frame.insetBy(dx: -4, dy: -4).intersection(sourceFrame)
            guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
            return NormalizedBlurMask(
                x: Float((clipped.minX - sourceFrame.minX) / sourceFrame.width),
                y: Float((clipped.minY - sourceFrame.minY) / sourceFrame.height),
                width: Float(clipped.width / sourceFrame.width),
                height: Float(clipped.height / sourceFrame.height)
            )
        }
        let fullFrameMask = NormalizedBlurMask(x: 0, y: 0, width: 1, height: 1)
        alwaysBlurMasks = !windowCatalogLoaded || protectedMasks.count > 32
            ? [fullFrameMask] : protectedMasks
        let nextPrivacyMasks = masks(for: Set(scene.trackedWindows.filter(\.isPrivate).map(\.id)))
        if privacyMasks != nextPrivacyMasks {
            suspendSyphonForSafeFrameRefresh()
        }
        privacyMasks = nextPrivacyMasks
        let privateIDs = Set(scene.trackedWindows.filter(\.isPrivate).map(\.id))
        privacyProtectionAvailable = (privateIDs.isEmpty || windowCatalogLoaded)
            && privacyMasks.count <= 32
            && privateIDs.allSatisfy { id in
                guard let window = availableWindows.first(where: { $0.id == id }) else { return false }
                guard let frame = availableWindowFrames[id] else { return false }
                guard frame.intersects(sourceFrame) else { return true }
                return normalizedMask(for: window, padding: CGFloat(scene.blurMaskPadding)) != nil
            }
        if !privacyProtectionAvailable { suspendSyphonForSafeFrameRefresh() }
        foregroundWindowRect = scene.selectedWindowID
            .flatMap { id in availableWindows.first(where: { $0.id == id }) }
            .flatMap { normalizedMask(for: $0, padding: 0) }
        updateRenderer()
        resumeSyphonAfterSafeFrameRefreshIfReady()
    }

    private func normalizedMask(for window: WindowDescriptor, padding: CGFloat) -> NormalizedBlurMask? {
        guard let sourceFrame,
              sourceFrame.width > 0,
              sourceFrame.height > 0,
              let frame = availableWindowFrames[window.id] else { return nil }
        let expanded = frame.insetBy(dx: -padding, dy: -padding)
        let clipped = expanded.intersection(sourceFrame)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
        return NormalizedBlurMask(
            x: Float((clipped.minX - sourceFrame.minX) / sourceFrame.width),
            y: Float((clipped.minY - sourceFrame.minY) / sourceFrame.height),
            width: Float(clipped.width / sourceFrame.width),
            height: Float(clipped.height / sourceFrame.height)
        )
    }

    private func displayID(matching contentRect: CGRect) -> CGDirectDisplayID? {
        let tolerance: CGFloat = 1
        guard let screen = NSScreen.screens.first(where: { screen in
            abs(screen.frame.minX - contentRect.minX) <= tolerance
                && abs(screen.frame.minY - contentRect.minY) <= tolerance
                && abs(screen.frame.width - contentRect.width) <= tolerance
                && abs(screen.frame.height - contentRect.height) <= tolerance
        }),
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        return CGDirectDisplayID(number.uint32Value)
    }

    private func updateRenderer() {
        guard renderEngine != nil else { return }
        let renderScene = configurationStore.scene
        renderEngine.update(
            scene: renderScene,
            blurMasks: blurMasks,
            alwaysBlurMasks: alwaysBlurMasks,
            privacyMasks: privacyMasks,
            foregroundWindowRect: foregroundWindowRect,
            privacyProtectionAvailable: privacyProtectionAvailable
        )
        if let renderingError = renderEngine.renderingError(for: renderScene) {
            outputFrameBuffer.clear()
            if syphonShouldPublish { setSyphonPublishing(false) }
            if virtualCameraShouldPublish { setVirtualCameraPublishing(false) }
            if isRecording {
                Task { @MainActor [weak self] in await self?.stopRecording() }
            }
            lastRendererError = renderingError
            errorMessage = renderingError
        } else if let lastRendererError {
            if errorMessage == lastRendererError { errorMessage = nil }
            self.lastRendererError = nil
        }
        if syphonShouldPublish,
           let syphonError = renderEngine.syphonRenderingError(for: renderScene) {
            setSyphonPublishing(false)
            errorMessage = syphonError
            recordDiagnostic("Syphon stopped by renderer configuration", details: syphonError)
        }
        updateCameraTarget()
    }

    private func startCameraTrackingIfNeeded() {
        let scene = configurationStore.scene
        let camera = effectiveCameraConfiguration(for: scene, activeBundleIdentifier: activeTargetBundleIdentifier())
        let tracksCameraMovement = camera.mode == .smart
            || camera.mode == .windowFocus
            || camera.mode == .cursorFollow
            || camera.mode == .clickFocus
        let shouldTrackCamera = hasActiveStream
            && (scene.sceneMode == .screen || scene.cursorFollowOverlayEnabled)
            && sourceFrame != nil
            && (scene.blurMode == .background
                || scene.highlightsActiveWindow
                || tracksCameraMovement
                || scene.cursorFollowOverlayEnabled)
        let shouldTrackMonitor = hasActiveStream
            && isDisplayCaptureSource
            && !scene.capturesAllDisplays
            && scene.sceneMode == .screen
            && scene.monitorSwitchingBehavior != .locked
        let cursor = configurationStore.scene.cursor
        let shouldTrackCursor = hasActiveStream
            && (cursor.mode == .smooth || cursor.mode == .custom || (cursor.hasClickEffect && clickMonitoringActive))
        guard shouldTrackCamera || shouldTrackCursor || shouldTrackMonitor else {
            cameraTrackingTask?.cancel()
            cameraTrackingTask = nil
            updateCameraTarget()
            renderEngine.updateCursorState(.hidden)
            smoothedCursorPosition = nil
            lastCursorUpdateTime = 0
            return
        }
        guard cameraTrackingTask == nil else { return }
        cameraTrackingTask = Task { [weak self] in
            var lastPermissionCheck = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                self?.updateCameraTarget()
                self?.updateCursorOverlay()
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastPermissionCheck >= 1 {
                    self?.refreshClickPermissionState()
                    lastPermissionCheck = now
                }
                let frameRate = min(max(self?.configurationStore.scene.outputFramesPerSecond ?? 30, 1), 120)
                try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 / frameRate))
            }
        }
    }

    private func refreshClickPermissionState() {
        let isAllowed = CGPreflightListenEventAccess()
        inputMonitoringPermissionGranted = isAllowed
        if !isAllowed {
            mouseClickMonitor.stop()
            clickMonitoringActive = false
            renderEngine.updateCursorState(.hidden)
        } else if configurationStore.scene.cursor.hasClickEffect
            || (configurationStore.scene.sceneMode == .screen
                && effectiveCameraConfiguration(
                    for: configurationStore.scene,
                    activeBundleIdentifier: activeTargetBundleIdentifier()
                ).mode == .clickFocus) {
            guard !clickMonitoringActive else { return }
            clickMonitoringActive = mouseClickMonitor.start()
        }
    }

    private func updateCursorOverlay() {
        let scene = configurationStore.scene
        let settings = scene.cursor
        let cursorIsVirtual = settings.mode == .smooth || settings.mode == .custom
        let clickEffectsActive = clickMonitoringActive && settings.hasClickEffect
        guard hasActiveStream, (cursorIsVirtual || clickEffectsActive), let sourceFrame else {
            renderEngine.updateCursorState(.hidden)
            smoothedCursorPosition = nil
            lastCursorUpdateTime = 0
            return
        }

        var pointerFrame = sourceFrame
        if scene.sceneMode == .selectedWindowOnBackground,
           let selectedWindowID = scene.selectedWindowID,
           let selectedWindowFrame = availableWindowFrames[selectedWindowID] {
            pointerFrame = selectedWindowFrame
        }
        guard pointerFrame.width > 0, pointerFrame.height > 0 else {
            renderEngine.updateCursorState(.hidden)
            smoothedCursorPosition = nil
            lastCursorUpdateTime = 0
            return
        }

        let now = CACurrentMediaTime()
        let currentLocation = CGEvent(source: nil)?.location
        let pointerLocation = currentLocation.flatMap { pointerFrame.contains($0) ? $0 : nil }
        var state = CursorRenderState.hidden
        if let pointerLocation {
            let target = CGPoint(
                x: (pointerLocation.x - pointerFrame.minX) / pointerFrame.width,
                y: (pointerLocation.y - pointerFrame.minY) / pointerFrame.height
            )
            let position: CGPoint
            if cursorIsVirtual, let smoothedCursorPosition {
                let deltaTime = min(max(now - lastCursorUpdateTime, 0), 0.2)
                let timeConstant = (0.025 + Double(settings.smoothing) * 0.25) / Double(settings.responsiveness)
                let factor = CGFloat(1 - exp(-deltaTime / timeConstant))
                position = CGPoint(
                    x: smoothedCursorPosition.x + (target.x - smoothedCursorPosition.x) * factor,
                    y: smoothedCursorPosition.y + (target.y - smoothedCursorPosition.y) * factor
                )
            } else {
                position = target
            }
            smoothedCursorPosition = position
            state.pointerX = Float(position.x)
            state.pointerY = Float(position.y)
            state.pointerVisible = cursorIsVirtual
        } else {
            smoothedCursorPosition = nil
        }
        lastCursorUpdateTime = now

        if clickEffectsActive, lastClickKind > 0, lastClickTime >= 0 {
            let age = now - lastClickTime
            if age < Double(settings.clickDuration), let click = lastClickLocation, pointerFrame.contains(click) {
                state.clickX = Float((click.x - pointerFrame.minX) / pointerFrame.width)
                state.clickY = Float((click.y - pointerFrame.minY) / pointerFrame.height)
                state.clickAge = Float(age)
                state.clickKind = lastClickKind
                state.pointerVisible = true
            } else if age >= Double(settings.clickDuration) {
                lastClickKind = 0
            }
        }
        renderEngine.updateCursorState(state)
    }

    private func updateCameraTarget() {
        let scene = configurationStore.scene
        refreshActiveTargetWindowIfNeeded()
        updateMonitorDirector(for: scene)
        let activeBundleIdentifier = activeTargetBundleIdentifier()
        let activeWindowForComposition = scene.selectedWindowID
            .flatMap { selectedID in availableWindows.first(where: { $0.id == selectedID }) }
            ?? activeTargetWindow()
        let activeWindowRect = (scene.highlightsActiveWindow || scene.blurMode == .background
                || (scene.webcam.enabled && scene.webcam.adaptsSize))
            && scene.sceneMode == .screen
            && hasActiveStream
            ? activeWindowForComposition.flatMap { normalizedMask(for: $0, padding: 0) }
            : nil
        renderEngine.updateActiveWindowRect(activeWindowRect)
        let camera = effectiveCameraConfiguration(for: scene, activeBundleIdentifier: activeBundleIdentifier)
        synchronizeClickMonitor(for: scene, cameraMode: camera.mode)
        let defaultPose = CameraPose(centerX: camera.centerX, centerY: camera.centerY, zoom: camera.defaultZoom)
        if let cameraHoldPose {
            renderEngine.updateCameraTarget(cameraHoldPose)
            return
        }
        if scene.sceneMode == .selectedWindowOnBackground,
           scene.cursorFollowOverlayEnabled,
           let sourceFrame,
           sourceFrame.width > 0,
           sourceFrame.height > 0 {
            let contentSize = sceneContentSize(
                sourceAspect: sourceFrame.width / sourceFrame.height,
                outputAspect: CGFloat(scene.outputWidth) / CGFloat(scene.outputHeight),
                scene: scene
            )
            let contentOrigin = CGPoint(x: (1 - contentSize.width) * 0.5,
                                        y: (1 - contentSize.height) * 0.5)
            let baseZoom = scene.windowCompositionScale * (1 - 2 * scene.windowCompositionPadding)
            let targetZoom = max(baseZoom * scene.cursorFollowZoom, 0.5)
            let baseCenter = CGPoint(x: CGFloat(1 - scene.windowCompositionPositionX),
                                     y: CGFloat(1 - scene.windowCompositionPositionY))
            if let cursor = CGEvent(source: nil)?.location, sourceFrame.contains(cursor) {
                let point = CGPoint(x: (cursor.x - sourceFrame.minX) / sourceFrame.width,
                                    y: (cursor.y - sourceFrame.minY) / sourceFrame.height)
                let currentPose = renderEngine.currentCameraPose()
                let cameraCenter = cameraCenterForCursor(point, camera: camera,
                    currentPose: currentPose, contentSize: contentSize,
                    contentOrigin: contentOrigin) ?? CGPoint(x: CGFloat(currentPose.centerX), y: CGFloat(currentPose.centerY))
                renderEngine.updateCameraTarget(CameraPose(
                    centerX: Float(cameraCenter.x), centerY: Float(cameraCenter.y),
                    zoom: targetZoom, bypassMinimumZoom: true,
                    bypassMaximumZoom: targetZoom > camera.maximumZoom
                ))
            } else {
                cameraCursorOutsideDeadZone = false
                renderEngine.updateCameraTarget(CameraPose(
                    centerX: Float(baseCenter.x), centerY: Float(baseCenter.y),
                    zoom: targetZoom, bypassMinimumZoom: true,
                    bypassMaximumZoom: targetZoom > camera.maximumZoom
                ))
            }
            return
        }
        guard scene.sceneMode == .screen,
              let sourceFrame,
              sourceFrame.width > 0,
              sourceFrame.height > 0 else {
            renderEngine.updateCameraTarget(defaultPose)
            return
        }

        if !scene.cursorFollowOverlayEnabled {
        switch camera.mode {
        case .manual:
            resetCameraCursorMotionIfNeeded()
            cameraCursorOutsideDeadZone = false
            renderEngine.updateCameraTarget(defaultPose)
            return
        case .fullScreen:
            resetCameraCursorMotionIfNeeded()
            cameraCursorOutsideDeadZone = false
            renderEngine.updateCameraTarget(.overview)
            return
        case .regionFocus:
            resetCameraCursorMotionIfNeeded()
            cameraCursorOutsideDeadZone = false
            let region = NormalizedBlurMask(
                x: camera.regionX,
                y: camera.regionY,
                width: camera.regionWidth,
                height: camera.regionHeight
            )
            let regionCenter = CGPoint(
                x: CGFloat(region.x + region.width * 0.5),
                y: CGFloat(region.y + region.height * 0.5)
            )
            let contentSize = sceneContentSize(
                sourceAspect: sourceFrame.width / sourceFrame.height,
                outputAspect: CGFloat(scene.outputWidth) / CGFloat(scene.outputHeight),
                scene: scene
            )
            let contentOrigin = sceneContentOrigin(contentSize: contentSize, scene: scene)
            renderEngine.updateCameraTarget(CameraPose(
                centerX: Float(contentOrigin.x + regionCenter.x * contentSize.width),
                centerY: Float(contentOrigin.y + regionCenter.y * contentSize.height),
                zoom: zoomToFit(region, camera: camera, scene: scene)
            ))
            return
        case .clickFocus:
            resetCameraCursorMotionIfNeeded()
            cameraCursorOutsideDeadZone = false
            guard clickMonitoringActive else {
                renderEngine.updateCameraTarget(defaultPose)
                return
            }
            guard let click = lastClickLocation else {
                renderEngine.updateCameraTarget(defaultPose)
                return
            }
            guard sourceFrame.contains(click) else { return }
            let sourcePoint = CGPoint(
                x: (click.x - sourceFrame.minX) / sourceFrame.width,
                y: (click.y - sourceFrame.minY) / sourceFrame.height
            )
            let contentSize = sceneContentSize(
                sourceAspect: sourceFrame.width / sourceFrame.height,
                outputAspect: CGFloat(scene.outputWidth) / CGFloat(scene.outputHeight),
                scene: scene
            )
            let contentOrigin = sceneContentOrigin(contentSize: contentSize, scene: scene)
            let magnification: Float = lastClickKind == 2 ? 1.75 : (lastClickKind == 3 ? 1.25 : 1.4)
            renderEngine.updateCameraTarget(CameraPose(
                centerX: Float(contentOrigin.x + sourcePoint.x * contentSize.width),
                centerY: Float(contentOrigin.y + sourcePoint.y * contentSize.height),
                zoom: min(max(camera.defaultZoom * magnification, camera.minimumZoom), camera.maximumZoom)
            ))
            return
        case .smart, .windowFocus, .cursorFollow:
            break
        }
        }

        let contentSize = sceneContentSize(
            sourceAspect: sourceFrame.width / sourceFrame.height,
            outputAspect: CGFloat(scene.outputWidth) / CGFloat(scene.outputHeight),
            scene: scene
        )
        let contentOrigin = sceneContentOrigin(contentSize: contentSize, scene: scene)
        var cursorSourcePoint: CGPoint?
        let followsCursor = scene.cursorFollowOverlayEnabled || camera.mode == .cursorFollow
        let focusesActiveWindow = camera.mode == .smart || camera.mode == .windowFocus
        if followsCursor,
           let cursor = CGEvent(source: nil)?.location,
           sourceFrame.contains(cursor),
           (camera.mode != .smart || activeTargetWindow().flatMap { availableWindowFrames[$0.id] }?.contains(cursor) == true) {
            cursorSourcePoint = CGPoint(
                x: (cursor.x - sourceFrame.minX) / sourceFrame.width,
                y: (cursor.y - sourceFrame.minY) / sourceFrame.height
            )
        }

        let focusedWindowRect: NormalizedBlurMask? = if focusesActiveWindow,
           let activeWindow = activeTargetWindow(),
           let rect = normalizedMask(for: activeWindow, padding: 0) {
            rect
        } else {
            nil
        }

        if followsCursor, let cursorSourcePoint {
            // Allow a small area of pointer movement before moving the camera.
            // Once outside that area, the camera director smooths the new target.
            let currentPose = renderEngine.currentCameraPose()
            let targetPose = renderEngine.targetCameraPose()
            let cameraCenter = cameraCenterForCursor(
                cursorSourcePoint,
                camera: camera,
                currentPose: currentPose,
                contentSize: contentSize,
                contentOrigin: contentOrigin
            ) ?? CGPoint(x: CGFloat(targetPose.centerX), y: CGFloat(targetPose.centerY))
            renderEngine.updateCameraTarget(CameraPose(
                centerX: Float(cameraCenter.x),
                centerY: Float(cameraCenter.y),
                zoom: scene.cursorFollowOverlayEnabled
                    ? (focusedWindowRect.map { zoomToFit($0, camera: camera, scene: scene) } ?? 1) * scene.cursorFollowZoom
                    : camera.defaultZoom,
                bypassMaximumZoom: scene.cursorFollowOverlayEnabled
            ))
            return
        }

        cameraCursorOutsideDeadZone = false
        resetCameraCursorMotionIfNeeded()
        let targetSourcePoint: CGPoint
        let targetZoom: Float
        if let focusedWindowRect {
            targetSourcePoint = CGPoint(
                x: CGFloat(focusedWindowRect.x + focusedWindowRect.width * 0.5),
                y: CGFloat(focusedWindowRect.y + focusedWindowRect.height * 0.5)
            )
            targetZoom = zoomToFit(focusedWindowRect, camera: camera, scene: scene)
        } else if camera.mode == .cursorFollow {
            return
        } else {
            targetSourcePoint = CGPoint(x: 0.5, y: 0.5)
            targetZoom = camera.defaultZoom
        }
        let outputCenter = CGPoint(
            x: contentOrigin.x + targetSourcePoint.x * contentSize.width,
            y: contentOrigin.y + targetSourcePoint.y * contentSize.height
        )
        renderEngine.updateCameraTarget(CameraPose(
            centerX: Float(outputCenter.x),
            centerY: Float(outputCenter.y),
            zoom: targetZoom,
            bypassMinimumZoom: focusedWindowRect != nil && targetZoom < camera.minimumZoom,
            bypassMaximumZoom: focusedWindowRect != nil && targetZoom > camera.maximumZoom
        ))
    }

    private func predictedCameraCursorPoint(
        _ point: CGPoint,
        camera: CameraConfiguration,
        contentSize: CGSize,
        currentZoom: Float,
        now: CFTimeInterval
    ) -> (point: CGPoint, isDebounced: Bool) {
        var velocity = cameraCursorVelocity
        if let previous = previousCameraCursorPoint, previousCameraCursorSampleTime > 0 {
            let deltaTime = min(max(now - previousCameraCursorSampleTime, 1.0 / 240.0), 0.2)
            let delta = CGPoint(x: point.x - previous.x, y: point.y - previous.y)
            if hypot(delta.x, delta.y) > 0.002 {
                if cameraCursorMovementStartedAt == nil { cameraCursorMovementStartedAt = now }
                cameraCursorLastMovedAt = now
                let instantaneousVelocity = CGPoint(x: delta.x / deltaTime, y: delta.y / deltaTime)
                velocity = CGPoint(
                    x: velocity.x * 0.45 + instantaneousVelocity.x * 0.55,
                    y: velocity.y * 0.45 + instantaneousVelocity.y * 0.55
                )
            } else {
                let decay = exp(-deltaTime * 8)
                velocity = CGPoint(x: velocity.x * decay, y: velocity.y * decay)
                if cameraCursorMovementStartedAt != nil,
                   now - cameraCursorLastMovedAt > max(Double(camera.movementDebounce), 0.05) {
                    cameraCursorMovementStartedAt = nil
                    velocity = .zero
                }
            }
        }
        previousCameraCursorPoint = point
        previousCameraCursorSampleTime = now
        cameraCursorVelocity = velocity

        let movementIsActive = cameraCursorMovementStartedAt != nil
            && now - cameraCursorLastMovedAt <= 0.05
        let isDebounced = movementIsActive
            && now - (cameraCursorMovementStartedAt ?? now) < Double(camera.movementDebounce)
        let zoom = max(CGFloat(currentZoom), 0.5)
        let maxLeadX = camera.lookAheadLimit / max(Float(contentSize.width) * Float(zoom), 0.001)
        let maxLeadY = camera.lookAheadLimit / max(Float(contentSize.height) * Float(zoom), 0.001)
        let leadX = min(max(velocity.x * CGFloat(camera.lookAheadSeconds), -CGFloat(maxLeadX)), CGFloat(maxLeadX))
        let leadY = min(max(velocity.y * CGFloat(camera.lookAheadSeconds), -CGFloat(maxLeadY)), CGFloat(maxLeadY))
        return (
            CGPoint(x: min(max(point.x + leadX, 0), 1), y: min(max(point.y + leadY, 0), 1)),
            isDebounced
        )
    }

    private func cameraCenterForCursor(
        _ point: CGPoint,
        camera: CameraConfiguration,
        currentPose: CameraPose,
        contentSize: CGSize,
        contentOrigin: CGPoint
    ) -> CGPoint? {
        let zoom = max(CGFloat(currentPose.zoom), 0.5)
        let offset = CGPoint(x: CGFloat(camera.deadZoneOffsetX), y: CGFloat(camera.deadZoneOffsetY))
        let currentCenter = CGPoint(
            x: (CGFloat(currentPose.centerX) - contentOrigin.x) / max(contentSize.width, 0.001),
            y: (CGFloat(currentPose.centerY) - contentOrigin.y) / max(contentSize.height, 0.001)
        )
        let delta = CGPoint(
            x: (point.x - currentCenter.x) * contentSize.width * zoom - offset.x,
            y: (point.y - currentCenter.y) * contentSize.height * zoom - offset.y
        )
        let deadZone = CGFloat(camera.deadZone)
        let hysteresis = CGFloat(camera.hysteresis)
        let distance: CGFloat
        switch camera.deadZoneShape {
        case .rectangle:
            distance = max(abs(delta.x), abs(delta.y))
        case .ellipse:
            let radius = max(deadZone, 0.001)
            distance = hypot(delta.x / radius, delta.y / radius) * radius
        }
        let enterThreshold = deadZone + hysteresis
        let exitThreshold = max(deadZone - hysteresis, 0)
        if cameraCursorOutsideDeadZone {
            if distance <= exitThreshold { cameraCursorOutsideDeadZone = false }
        } else if distance > enterThreshold {
            cameraCursorOutsideDeadZone = true
        }
        guard cameraCursorOutsideDeadZone else { return nil }

        let limitedDelta: CGPoint
        switch camera.deadZoneShape {
        case .rectangle:
            limitedDelta = CGPoint(
                x: min(max(delta.x, -exitThreshold), exitThreshold),
                y: min(max(delta.y, -exitThreshold), exitThreshold)
            )
        case .ellipse:
            let length = hypot(delta.x, delta.y)
            let scale = length > exitThreshold && length > 0 ? exitThreshold / length : 1
            limitedDelta = CGPoint(x: delta.x * scale, y: delta.y * scale)
        }
        return CGPoint(
            x: contentOrigin.x + point.x * contentSize.width - (offset.x + limitedDelta.x) / zoom,
            y: contentOrigin.y + point.y * contentSize.height - (offset.y + limitedDelta.y) / zoom
        )
    }

    private func resetCameraCursorMotionIfNeeded() {
        previousCameraCursorPoint = nil
        previousCameraCursorSampleTime = 0
        cameraCursorVelocity = .zero
        cameraCursorMovementStartedAt = nil
        cameraCursorLastMovedAt = 0
    }

    private func updateMonitorDirector(for scene: SceneConfiguration) {
        guard isDisplayCaptureSource,
              !scene.capturesAllDisplays,
              hasActiveStream,
              !displaySwitchInProgress,
              scene.monitorSwitchingBehavior != .locked else {
            pendingDisplayCandidateID = nil
            return
        }

        let cursorDisplayID = availableDisplays.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.id
        let activeWindowDisplayID: CGDirectDisplayID? = {
            guard let activeWindow = activeTargetWindow(),
                  let activeWindowFrame = availableWindowFrames[activeWindow.id] else { return nil }
            let center = CGPoint(x: activeWindowFrame.midX, y: activeWindowFrame.midY)
            return availableDisplays.first(where: { $0.frame.contains(center) })?.id
        }()

        let candidate: CGDirectDisplayID?
        switch scene.monitorSwitchingBehavior {
        case .locked:
            candidate = nil
        case .followCursor:
            candidate = cursorDisplayID
        case .followActiveWindow:
            candidate = activeWindowDisplayID
        case .followCursorOrActiveWindow:
            candidate = activeWindowDisplayID ?? cursorDisplayID
        }

        guard let candidate,
              candidate != sourceDisplayID,
              availableDisplays.contains(where: { $0.id == candidate }) else {
            pendingDisplayCandidateID = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if pendingDisplayCandidateID != candidate {
            pendingDisplayCandidateID = candidate
            pendingDisplayCandidateSince = now
            return
        }
        guard now - pendingDisplayCandidateSince >= 0.45 else { return }
        pendingDisplayCandidateID = nil
        Task { @MainActor [weak self] in
            await self?.switchCaptureDisplay(to: candidate)
        }
    }

    private func activeTargetBundleIdentifier() -> String? {
        refreshActiveTargetWindowIfNeeded()
        return lastActiveTargetBundleIdentifier
    }

    private func activeTargetWindow() -> WindowDescriptor? {
        guard let lastActiveTargetWindowID else { return nil }
        return availableWindows.first(where: { $0.id == lastActiveTargetWindowID })
    }

    private func refreshActiveTargetWindowIfNeeded(force: Bool = false) {
        guard hasActiveStream, configurationStore.scene.sceneMode == .screen else { return }
        let now = CACurrentMediaTime()
        guard force || now - lastActiveWindowResolutionTime >= 0.1 else { return }
        lastActiveWindowResolutionTime = now

        guard let frontmostApplication = NSWorkspace.shared.frontmostApplication,
              (!configurationStore.scene.excludeOwnWindows
                  || frontmostApplication.bundleIdentifier != Bundle.main.bundleIdentifier) else {
            updateActiveTargetWindowName()
            return
        }
        guard let bundleIdentifier = frontmostApplication.bundleIdentifier else { return }
        let processIdentifier = frontmostApplication.processIdentifier
        guard let windowInformation = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return }

        let orderedWindowIDs = windowInformation.compactMap { information -> UInt32? in
            guard (information[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == processIdentifier,
                  (information[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let number = information[kCGWindowNumber as String] as? NSNumber else { return nil }
            return number.uint32Value
        }
        let candidates = orderedWindowIDs.filter { id in
            availableWindows.contains(where: { $0.id == id && $0.bundleIdentifier == bundleIdentifier })
        }
        let largestArea = candidates.compactMap { id -> CGFloat? in
            guard let frame = availableWindowFrames[id] else { return nil }
            return frame.width * frame.height
        }.max() ?? 0
        // Transient panels and popovers can be ahead of the document window in
        // the CG list. Keep front-to-back order among substantial windows.
        let resolvedWindowID = candidates.first { id in
            guard let frame = availableWindowFrames[id] else { return false }
            return frame.width * frame.height >= largestArea * 0.35
        } ?? candidates.first
        guard let resolvedWindowID else { return }
        let targetChanged = lastActiveTargetBundleIdentifier != bundleIdentifier
            || lastActiveTargetProcessIdentifier != processIdentifier
            || lastActiveTargetWindowID != resolvedWindowID
        lastActiveTargetBundleIdentifier = bundleIdentifier
        lastActiveTargetProcessIdentifier = processIdentifier
        lastActiveTargetWindowID = resolvedWindowID
        if targetChanged { updateActiveTargetWindowName() }
    }

    private func updateActiveTargetWindowName() {
        let name: String
        if let window = activeTargetWindow(), window.bundleIdentifier == lastActiveTargetBundleIdentifier {
            name = "\(window.applicationName) · \(window.title)"
        } else if let bundleIdentifier = lastActiveTargetBundleIdentifier,
                  let application = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first {
            name = application.localizedName ?? "Active app window"
        } else {
            name = "No active app window"
        }
        if activeTargetWindowName != name { activeTargetWindowName = name }
    }

    private func effectiveCameraConfiguration(for scene: SceneConfiguration, activeBundleIdentifier: String?) -> CameraConfiguration {
        scene.applicationRules.first(where: {
            $0.isEnabled && $0.bundleIdentifier == activeBundleIdentifier
        })?.applying(to: scene.camera) ?? scene.camera
    }

    private func zoomToFit(_ rect: NormalizedBlurMask, camera: CameraConfiguration, scene: SceneConfiguration) -> Float {
        guard let sourceFrame else { return camera.defaultZoom }
        let content = sceneContentSize(
            sourceAspect: sourceFrame.width / sourceFrame.height,
            outputAspect: CGFloat(scene.outputWidth) / CGFloat(scene.outputHeight),
            scene: scene
        )
        let paddingFactor = 1 + max(camera.windowPadding, 0.12) * 2
        let horizontalSize = rect.width + Float(32 / sourceFrame.width)
        let verticalSize = rect.height + Float(32 / sourceFrame.height)
        let horizontalZoom = 1 / max(horizontalSize * paddingFactor * Float(content.width), 0.0001)
        let verticalZoom = 1 / max(verticalSize * paddingFactor * Float(content.height), 0.0001)
        return min(max(min(horizontalZoom, verticalZoom), 0.5), 8)
    }

    private func sceneContentSize(sourceAspect: CGFloat, outputAspect: CGFloat, scene: SceneConfiguration) -> CGSize {
        let fit = sourceAspect > outputAspect
            ? CGSize(width: 1, height: outputAspect / sourceAspect)
            : CGSize(width: sourceAspect / outputAspect, height: 1)
        let fill = sourceAspect > outputAspect
            ? CGSize(width: sourceAspect / outputAspect, height: 1)
            : CGSize(width: 1, height: outputAspect / sourceAspect)
        let fitMode = scene.sceneMode == .screen && scene.camera.mode == .fullScreen ? FitMode.fit : scene.fitMode
        switch fitMode {
        case .fit:
            return fit
        case .fill:
            return fill
        case .smart:
            let cropFraction = sourceAspect > outputAspect
                ? 1 - outputAspect / sourceAspect
                : 1 - sourceAspect / outputAspect
            return cropFraction <= 0.12 ? fill : fit
        case .custom:
            let scale = CGFloat(scene.placementScale)
            return CGSize(width: fit.width * scale, height: fit.height * scale)
        }
    }

    private func sceneContentOrigin(contentSize: CGSize, scene: SceneConfiguration) -> CGPoint {
        guard !(scene.sceneMode == .screen && scene.camera.mode == .fullScreen), scene.fitMode == .custom else {
            return CGPoint(x: (1 - contentSize.width) * 0.5, y: (1 - contentSize.height) * 0.5)
        }
        return CGPoint(
            x: (1 - contentSize.width) * CGFloat(scene.placementPositionX),
            y: (1 - contentSize.height) * CGFloat(scene.placementPositionY)
        )
    }

    deinit {
        screenPermissionRecheckTask?.cancel()
        performanceMonitoringTask?.cancel()
        windowRefreshTask?.cancel()
        cameraTrackingTask?.cancel()
        syphonClientMonitorTask?.cancel()
        syphonRecoveryTask?.cancel()
        syphonSafeFrameResumeTask?.cancel()
        virtualCameraRecoveryTask?.cancel()
        audioRouteRefreshTask?.cancel()
        obsSystemAudioRecoveryTask?.cancel()
        obsSystemAudioTapRefreshTask?.cancel()
        wakeRecoveryTask?.cancel()
        captureRecoveryTask?.cancel()
        mouseClickMonitor?.stop()
        virtualCameraOutput?.stop()
        if let virtualCameraFrameObserverID {
            outputFrameBuffer.removeFrameObserver(virtualCameraFrameObserverID)
        }
        if let outputFrameAvailabilityObserverID {
            outputFrameBuffer.removeAvailabilityObserver(outputFrameAvailabilityObserverID)
        }
        if let displayConfigurationObserver { NotificationCenter.default.removeObserver(displayConfigurationObserver) }
        if let applicationActivationObserver { NotificationCenter.default.removeObserver(applicationActivationObserver) }
        workspaceLifecycleObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        audioDeviceObservers.forEach { NotificationCenter.default.removeObserver($0) }
        for registration in audioHardwareListenerRegistrations {
            var address = registration.0
            _ = AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                audioHardwareListenerQueue,
                registration.1
            )
        }
    }
}

private final class MouseClickMonitor {
    var onClick: ((CGPoint, Float) -> Void)?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    func start() -> Bool {
        guard CGPreflightListenEventAccess() else { return false }
        guard eventTap == nil else { return true }
        let mask = (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.rightMouseDown.rawValue)
        let userData = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<MouseClickMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = monitor.eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
                } else if type == .leftMouseDown || type == .rightMouseDown {
                    let count = event.getIntegerValueField(.mouseEventClickState)
                    let kind: Float = type == .rightMouseDown ? 3 : (count >= 2 ? 2 : 1)
                    monitor.onClick?(event.location, kind)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: userData
        ) else {
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let eventTap { CFMachPortInvalidate(eventTap) }
        runLoopSource = nil
        eventTap = nil
    }

    deinit { stop() }
}

private final class GlobalHotkeyManager {
    var onAction: ((ShortcutAction) -> Void)?
    private var hotKeyReferences: [EventHotKeyRef] = []
    private var actionByID: [UInt32: ShortcutAction] = [:]
    private var handlerReference: EventHandlerRef?
    private var handlerInstalled = false

    init() {
        installHandler()
    }

    func register(_ shortcuts: [GlobalShortcut]) -> [ShortcutAction: ShortcutRegistrationStatus] {
        unregisterAll()
        guard handlerInstalled else {
            return Dictionary(uniqueKeysWithValues: ShortcutAction.allCases.map { ($0, .unavailable) })
        }

        var statuses: [ShortcutAction: ShortcutRegistrationStatus] = [:]
        var seen = Set<String>()
        for shortcut in shortcuts {
            guard shortcut.isEnabled else {
                statuses[shortcut.action] = .disabled
                continue
            }
            guard GlobalShortcut.canRegister(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers) else {
                statuses[shortcut.action] = .unavailable
                continue
            }
            let signature = "\(shortcut.keyCode):\(shortcut.modifiers)"
            guard seen.insert(signature).inserted else {
                statuses[shortcut.action] = .conflict
                continue
            }
            let modifiers = carbonModifiers(from: shortcut.modifiers)
            let id = UInt32((ShortcutAction.allCases.firstIndex(of: shortcut.action) ?? 0) + 1)
            let identifier = EventHotKeyID(signature: OSType(0x534D4C42), id: id)
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(
                shortcut.keyCode,
                modifiers,
                identifier,
                GetApplicationEventTarget(),
                0,
                &reference
            )
            guard status == noErr, let reference else {
                statuses[shortcut.action] = .unavailable
                continue
            }
            hotKeyReferences.append(reference)
            actionByID[id] = shortcut.action
            statuses[shortcut.action] = .registered
        }
        return statuses
    }

    func unregisterAll() {
        hotKeyReferences.forEach { UnregisterEventHotKey($0) }
        hotKeyReferences.removeAll(keepingCapacity: true)
        actionByID.removeAll(keepingCapacity: true)
    }

    private func installHandler() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let event, let userData else { return noErr }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &identifier
                )
                guard status == noErr else { return noErr }
                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                guard let action = manager.actionByID[identifier.id] else { return noErr }
                DispatchQueue.main.async { manager.onAction?(action) }
                return noErr
            },
            1,
            &eventType,
            userData,
            &handlerReference
        )
        handlerInstalled = handlerStatus == noErr
    }

    private func carbonModifiers(from modifiers: UInt32) -> UInt32 {
        var flags: UInt32 = 0
        if modifiers & ShortcutModifier.control != 0 { flags |= UInt32(controlKey) }
        if modifiers & ShortcutModifier.option != 0 { flags |= UInt32(optionKey) }
        if modifiers & ShortcutModifier.shift != 0 { flags |= UInt32(shiftKey) }
        if modifiers & ShortcutModifier.command != 0 { flags |= UInt32(cmdKey) }
        return flags
    }

    deinit {
        unregisterAll()
        if let handlerReference { RemoveEventHandler(handlerReference) }
    }
}

final class SharingPickerObserver: NSObject, SCContentSharingPickerObserver {
    weak var model: AppModel?

    init(model: AppModel) {
        self.model = model
    }

    func contentSharingPicker(
        _ picker: SCContentSharingPicker,
        didUpdateWith filter: SCContentFilter,
        for stream: SCStream?
    ) {
        Task { @MainActor [weak model] in
            await model?.pickerSelected(filter)
        }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak model] in
            model?.pickerCancelled()
        }
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor [weak model] in
            model?.pickerFailed(error)
        }
    }
}

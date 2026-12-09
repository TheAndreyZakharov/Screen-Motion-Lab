import AppKit
import SwiftUI

private enum ScreenDeckPreferences {
    static let actionsKey = "screenMotionLab.screenDeck.actions"
    static let pinKey = "screenMotionLab.screenDeck.alwaysOnTop"
    static let defaultActions: [ShortcutAction] = [
        .toggleBroadcastMicrophoneMute, .toggleBroadcastSystemAudioMute, .toggleEntireFrameBlur,
        .toggleWebcam, .privacyShield, .freezeFrame, .saveReplay
    ]

    static func decode(_ value: String) -> [ShortcutAction] {
        var seen = Set<ShortcutAction>()
        return value.split(separator: ",").compactMap {
            guard let action = ShortcutAction(rawValue: String($0)), seen.insert(action).inserted else { return nil }
            return action
        }
    }

    static func encode(_ actions: [ShortcutAction]) -> String {
        actions.map(\.rawValue).joined(separator: ",")
    }
}

struct ScreenDeckGrid {
    static let spacing: CGFloat = 5
    let columns: Int
    let tile: CGFloat

    init(width: CGFloat, height: CGFloat, actionCount: Int) {
        let availableWidth = max(1, width)
        columns = max(1, min(actionCount, Int((availableWidth + Self.spacing) / (34 + Self.spacing))))
        let columnWidth = (availableWidth - CGFloat(columns - 1) * Self.spacing) / CGFloat(columns)
        tile = min(50, max(28, height - 4), columnWidth)
    }
}

@MainActor
final class ScreenDeckPanelController {
    private var panel: NSPanel?

    func show(model: AppModel) {
        if panel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 305, height: 96),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.title = "Screen Deck"
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.level = UserDefaults.standard.bool(forKey: ScreenDeckPreferences.pinKey) ? .floating : .normal
            panel.contentViewController = NSHostingController(
                rootView: ScreenDeckView(model: model, configuration: model.configurationStore,
                                         audioBridge: model.obsSystemAudioBridge, obs: model.obsWebSocketClient,
                                         monitor: model.microphoneMonitor, replay: model.replayBuffer)
            )
            panel.contentMinSize = NSSize(width: 68, height: 83)
            if !panel.setFrameUsingName("ScreenMotionLab.ScreenDeck") { panel.center() }
            panel.setFrameAutosaveName("ScreenMotionLab.ScreenDeck")
            self.panel = panel
        }
        panel?.orderFrontRegardless()
    }

    func close() {
        panel?.close()
        panel = nil
    }
}

struct ScreenDeckView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var configuration: ConfigurationStore
    @ObservedObject var audioBridge: OBSSystemAudioBridge
    @ObservedObject var obs: OBSWebSocketClient
    @ObservedObject var monitor: MicrophoneMonitor
    @ObservedObject var replay: ReplayBuffer
    @AppStorage(ScreenDeckPreferences.actionsKey) private var selected = ScreenDeckPreferences.encode(ScreenDeckPreferences.defaultActions)
    @AppStorage(ScreenDeckPreferences.pinKey) private var alwaysOnTop = false
    @AppStorage("screenMotionLab.interfaceAppearance") private var appearance = InterfaceAppearance.system.rawValue

    private var actions: [ShortcutAction] { ScreenDeckPreferences.decode(selected) }

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { geometry in
                let grid = ScreenDeckGrid(width: geometry.size.width - 10, height: geometry.size.height,
                                          actionCount: actions.count)
                ScrollView(.vertical) {
                    if actions.isEmpty {
                        Text("Choose buttons in Advanced Settings.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(5)
                    } else {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.fixed(grid.tile), spacing: ScreenDeckGrid.spacing), count: grid.columns),
                            alignment: .center, spacing: ScreenDeckGrid.spacing
                        ) {
                            ForEach(actions) { action in
                                deckButton(action, size: grid.tile)
                            }
                        }
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity)
                    }
                }
                .scrollIndicators(.never)
            }

            WindowPinToggle(isPinned: $alwaysOnTop)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 5)
                .padding(.bottom, 3)
        }
        .padding(.top, 23)
        .frame(minWidth: 68, minHeight: 83)
        .preferredColorScheme(InterfaceAppearance(rawValue: appearance)?.colorScheme)
        .background { PreviewWindowLevel(isOnTop: alwaysOnTop).frame(width: 0, height: 0) }
    }

    private func deckButton(_ action: ShortcutAction, size: CGFloat) -> some View {
        let engaged = engagedState(action)
        let active = engaged == true
        let accent: Color = action == .privacyShield || action == .toggleBroadcastMicrophoneMute
            || action == .toggleBroadcastSystemAudioMute ? .labRed : .labBlue
        let pending = (action == .toggleBroadcastMicrophoneMute && obs.isChangingMicrophoneMute)
            || (action == .saveReplay && replay.isSaving)
        return Button {
            model.performShortcut(action)
        } label: {
            Group {
                if pending {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: symbol(action, active: active))
                        .font(.system(size: size * 0.42, weight: .semibold))
                }
            }
            .foregroundStyle(active ? accent : .primary)
            .frame(width: size, height: size)
            .background(active ? accent.opacity(0.17) : .labControlSurface,
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(active ? accent.opacity(0.72) : .labSeparator, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(pending || !isAvailable(action))
        .help(helpText(action, engaged: engaged))
        .accessibilityLabel(action.title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func engagedState(_ action: ShortcutAction) -> Bool? {
        if let target = action.privacyCoverTarget { return model.activePrivacyCovers.contains(target) }
        return switch action {
        case .toggleMicrophoneMonitoring: monitor.isRunning || monitor.isStarting
        case .toggleBroadcastMicrophoneMute: obs.microphoneIsMuted
        case .toggleBroadcastSystemAudioMute: audioBridge.isMuted
        case .privacyShield: model.isEmergencyPrivacyShieldActive
        case .freezeFrame: model.isFrameFrozen
        case .toggleAllDisplays: configuration.scene.capturesAllDisplays
        case .toggleCursorFollowing: configuration.scene.cursorFollowOverlayEnabled
        case .toggleBackgroundBlur: configuration.scene.blurMode == .background
        case .toggleEntireFrameBlur: configuration.scene.blurMode == .entireFrame
        case .toggleWebcam: configuration.scene.webcam.enabled
        case .toggleWebcamBlur: configuration.scene.webcam.isBlurred
        case .toggleCameraMode: configuration.scene.camera.mode != .manual
        default: nil
        }
    }

    private func isAvailable(_ action: ShortcutAction) -> Bool {
        switch action {
        case .toggleBroadcastMicrophoneMute: model.canMuteBroadcastMicrophone
        case .toggleBroadcastSystemAudioMute: !model.isCaptureOutputStopped
        case .saveReplay: replay.isEnabled
        case .startCapture: !model.isCapturing
        case .stopCapture: model.canStopCaptureOutput
        case .freezeFrame: model.isCapturing || model.isFrameFrozen
        case .privacyShield: !model.isEmergencyPrivacyShieldActive || model.privacyProtectionAvailable
        default: true
        }
    }

    private func helpText(_ action: ShortcutAction, engaged: Bool?) -> String {
        if action == .toggleBroadcastMicrophoneMute, !model.canMuteBroadcastMicrophone {
            return "Mute broadcast microphone · Connect OBS and add the Screen Motion Lab microphone source."
        }
        if action == .saveReplay, !replay.isEnabled { return "Save replay clip · Enable Replay clips in Advanced Settings." }
        if let engaged { return "\(action.title) · \(engaged ? "On" : "Off")" }
        return action.title
    }

    private func symbol(_ action: ShortcutAction, active: Bool) -> String {
        switch action {
        case .startCapture: "record.circle"
        case .stopCapture: "stop.fill"
        case .pauseCamera: "pause.fill"
        case .resumeCamera: "play.fill"
        case .lockCamera: "lock.fill"
        case .unlockCamera: "lock.open"
        case .zoomIn: "plus.magnifyingglass"
        case .zoomOut: "minus.magnifyingglass"
        case .showFullScreen: "arrow.up.left.and.arrow.down.right"
        case .focusActiveWindow: "macwindow"
        case .toggleCameraMode: "viewfinder"
        case .nextProfile: "chevron.right"
        case .previousProfile: "chevron.left"
        case .privacyShield: active ? "eye.slash.fill" : "eye"
        case .freezeFrame: "snowflake"
        case .resetCamera: "arrow.counterclockwise"
        case .toggleAllDisplays: "rectangle.on.rectangle"
        case .toggleCursorFollowing: "cursorarrow"
        case .toggleBackgroundBlur: "circle.lefthalf.filled"
        case .toggleEntireFrameBlur: "drop.halffull"
        case .toggleWebcam: active ? "video.fill" : "video.slash"
        case .toggleWebcamBlur: "person.crop.square"
        case .toggleScreenCover: "display.trianglebadge.exclamationmark"
        case .toggleCameraCover: "video.slash"
        case .toggleOutputCover: "rectangle.slash"
        case .saveReplay: "film"
        case .toggleMicrophoneMonitoring: "headphones"
        case .toggleBroadcastMicrophoneMute: active ? "mic.slash.fill" : "mic"
        case .toggleBroadcastSystemAudioMute: active ? "speaker.slash.fill" : "speaker.wave.2"
        }
    }
}

struct ScreenDeckSettings: View {
    @ObservedObject var model: AppModel
    @AppStorage(ScreenDeckPreferences.actionsKey) private var selected = ScreenDeckPreferences.encode(ScreenDeckPreferences.defaultActions)
    @AppStorage(ScreenDeckPreferences.pinKey) private var alwaysOnTop = false

    private var actions: [ShortcutAction] { ScreenDeckPreferences.decode(selected) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Open Screen Deck", systemImage: "square.grid.2x2") { model.openScreenDeck() }
                Toggle("Always on top", isOn: $alwaysOnTop).toggleStyle(.checkbox)
                Spacer()
                Button("Restore defaults") { selected = ScreenDeckPreferences.encode(ScreenDeckPreferences.defaultActions) }
            }

            ForEach(actions + ShortcutAction.allCases.filter { !actions.contains($0) }) { action in
                let index = actions.firstIndex(of: action)
                HStack(spacing: 8) {
                    Toggle(action.title, isOn: Binding(
                        get: { actions.contains(action) },
                        set: { enabled in
                            selected = ScreenDeckPreferences.encode(enabled ? actions + [action] : actions.filter { $0 != action })
                        }
                    ))
                    .toggleStyle(.checkbox)
                    Spacer(minLength: 10)
                    if let shortcut = model.shortcuts.first(where: { $0.action == action && $0.isEnabled }) {
                        Text(shortcut.combinationLabel)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    if let index {
                        moveButton(index: index, offset: -1)
                        moveButton(index: index, offset: 1)
                    }
                }
            }
        }
    }

    private func moveButton(index: Int, offset: Int) -> some View {
        Button {
            var order = actions
            guard order.indices.contains(index), order.indices.contains(index + offset) else { return }
            order.swapAt(index, index + offset)
            selected = ScreenDeckPreferences.encode(order)
        } label: {
            Image(systemName: offset < 0 ? "chevron.up" : "chevron.down")
        }
        .buttonStyle(.bordered)
        .controlSize(.mini)
        .disabled(!actions.indices.contains(index + offset))
        .help(offset < 0 ? "Move earlier" : "Move later")
        .accessibilityLabel(offset < 0 ? "Move earlier" : "Move later")
    }
}

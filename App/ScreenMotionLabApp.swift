import AppKit
import SwiftUI

enum InterfaceAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@main
struct ScreenMotionLabApp: App {
    @NSApplicationDelegateAdaptor(ScreenMotionLabApplicationDelegate.self) private var applicationDelegate
    @StateObject private var model = AppModel()
    @AppStorage("screenMotionLab.hasCompletedOnboarding") private var hasCompletedOnboarding = false
    @AppStorage("screenMotionLab.interfaceAppearance") private var interfaceAppearanceRawValue = InterfaceAppearance.system.rawValue

    private var interfaceColorScheme: ColorScheme? {
        InterfaceAppearance(rawValue: interfaceAppearanceRawValue)?.colorScheme
    }

    var body: some Scene {
        WindowGroup("Screen Motion Lab", id: "dashboard") {
            DashboardView(model: model, configuration: model.configurationStore)
                .background(DashboardCloseButton(applicationDelegate: applicationDelegate))
                .onAppear { applicationDelegate.model = model }
                .task {
                    if hasCompletedOnboarding {
                        await model.handleApplicationStartupAfterOnboarding()
                    }
                }
                .onChange(of: hasCompletedOnboarding) { _, completed in
                    guard completed else { return }
                    Task { await model.handleApplicationStartupAfterOnboarding() }
                }
                .sheet(isPresented: Binding(
                    get: { !hasCompletedOnboarding },
                    set: { if !$0 { hasCompletedOnboarding = true } }
                )) {
                    FirstRunWizard(model: model) { chooseSource in
                        hasCompletedOnboarding = true
                        model.markOnboardingCompletedDuringCurrentLaunch()
                        guard chooseSource else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            model.chooseSource()
                        }
                    }
                }
                .preferredColorScheme(interfaceColorScheme)
        }
        .defaultSize(width: 1260, height: 820)
        .windowResizability(.contentMinSize)

        Window("Live Preview", id: "live-preview") {
            PreviewWindowView(model: model, configuration: model.configurationStore, applicationDelegate: applicationDelegate)
                .preferredColorScheme(interfaceColorScheme)
        }
        .defaultSize(width: 1120, height: 630)

        Window("Live Checks", id: "live-checks") {
            LiveChecksWindow(model: model)
                .preferredColorScheme(interfaceColorScheme)
        }
        .defaultSize(width: 245, height: 200)
        .windowResizability(.contentMinSize)

        MenuBarExtra("Screen Motion Lab", systemImage: "viewfinder") {
            MenuBarControls(model: model, configuration: model.configurationStore, applicationDelegate: applicationDelegate)
                .onAppear { applicationDelegate.model = model }
                .preferredColorScheme(interfaceColorScheme)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class ScreenMotionLabApplicationDelegate: NSObject, NSApplicationDelegate {
    static let hidesDockIconOnCloseKey = "screenMotionLab.hidesDockIconOnClose"
    weak var model: AppModel?
    weak var dashboardWindow: NSWindow?
    private weak var hiddenDashboardWindow: NSWindow?
    private var restartRequested = false
    private var terminationReplyPending = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
              let icon = NSImage(contentsOf: iconURL) else { return }
        NSApp.applicationIconImage = icon
    }

    func restartApplication() {
        guard !restartRequested else { return }
        restartRequested = true
        NSApp.terminate(nil)
    }

    func dismissDashboard(_ window: NSWindow) {
        dashboardWindow = window
        if UserDefaults.standard.bool(forKey: Self.hidesDockIconOnCloseKey),
           NSApp.setActivationPolicy(.accessory) {
            hiddenDashboardWindow = window
            window.orderOut(nil)
        } else {
            window.miniaturize(nil)
        }
    }

    func openDashboard(orOpenWindow openWindow: () -> Void) {
        guard !terminationReplyPending, !showExistingDashboard() else { return }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        openWindow()
    }

    private func showExistingDashboard() -> Bool {
        guard !terminationReplyPending, let window = dashboardWindow,
              window.isVisible || window.isMiniaturized || window === hiddenDashboardWindow else { return false }
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        hiddenDashboardWindow = nil
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // During a permission change, closing the window must actually end the
        // process so reopening the bundle picks up the new macOS TCC decision.
        // Keep the normal menu-bar/background behavior while capture is live.
        model?.screenCapturePermissionRestartNeeded == true && model?.hasActiveStream == false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if terminationReplyPending {
            // A reopen from System Settings can reach this process while outputs are still closing.
            restartRequested = true
            return false
        }
        model?.recheckPrivacyPermissions()
        return !showExistingDashboard()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminationReplyPending { return .terminateLater }
        guard let model else { return .terminateNow }
        // System Settings can reopen the bundle as soon as termination starts.
        // When no recording or audio route needs asynchronous cleanup, exit now so
        // its Quit & Reopen action cannot reactivate the still-running process.
        if !model.isRecording,
           !model.isVirtualCameraPublishing,
           !model.isOBSVirtualCameraPublishing,
           !model.isOBSVirtualCameraStarting,
           !model.obsSystemAudioBridge.isActive {
            model.configurationStore.flushPendingSave()
            return .terminateNow
        }
        terminationReplyPending = true
        Task { @MainActor in
            await model.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard restartRequested else { return }
        do {
            try scheduleRelaunchAfterExit()
        } catch {
            NSLog("Screen Motion Lab could not schedule a relaunch after permission changes: %@", error.localizedDescription)
        }
    }

    private func scheduleRelaunchAfterExit() throws {
        let relauncher = Process()
        relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
        relauncher.arguments = [
            "-c",
            """
            attempt=0
            while /bin/kill -0 "$1" 2>/dev/null; do
                [ "$attempt" -lt 150 ] || exit 1
                /bin/sleep 0.2
                attempt=$((attempt + 1))
            done
            /bin/sleep 0.5
            exec /usr/bin/open -a "$2"
            """,
            "sml-relaunch", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path
        ]
        try relauncher.run()
    }
}

/// Overrides only the dashboard's red button, leaving window delegates and the quit flow intact.
private struct DashboardCloseButton: NSViewRepresentable {
    let applicationDelegate: ScreenMotionLabApplicationDelegate

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.applicationDelegate = applicationDelegate
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.installCloseButton()
    }

    static func dismantleNSView(_ view: ObserverView, coordinator: ()) {
        view.detachFromDashboard()
    }

    final class ObserverView: NSView {
        weak var applicationDelegate: ScreenMotionLabApplicationDelegate?
        private weak var button: NSButton?
        private weak var originalTarget: AnyObject?
        private var originalAction: Selector?
        private var waitingForFullScreenExit = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detachFromDashboard()
            installCloseButton()
        }

        func installCloseButton() {
            guard let window, let button = window.standardWindowButton(.closeButton) else { return }
            guard button.target !== self || button.action != #selector(dismissDashboard(_:)) else { return }
            if let previous = self.button, previous !== button { restoreCloseButton() }
            applicationDelegate?.dashboardWindow = window
            self.button = button
            originalTarget = button.target
            originalAction = button.action
            button.target = self
            button.action = #selector(dismissDashboard(_:))
        }

        func detachFromDashboard() {
            stopWaitingForFullScreenExit()
            restoreCloseButton()
        }

        private func restoreCloseButton() {
            if let button, button.target === self, button.action == #selector(dismissDashboard(_:)) {
                button.target = originalTarget
                button.action = originalAction
            }
            button = nil
        }

        @objc private func dismissDashboard(_ sender: NSButton) {
            guard let window else { return }
            guard let applicationDelegate else {
                if let originalAction { NSApp.sendAction(originalAction, to: originalTarget, from: sender) }
                return
            }
            guard !waitingForFullScreenExit else { return }
            if window.styleMask.contains(.fullScreen) {
                waitingForFullScreenExit = true
                NotificationCenter.default.addObserver(self, selector: #selector(finishedFullScreenExit(_:)),
                    name: NSWindow.didExitFullScreenNotification, object: window)
                window.toggleFullScreen(nil)
                return
            }
            applicationDelegate.dismissDashboard(window)
        }

        @objc private func finishedFullScreenExit(_ notification: Notification) {
            stopWaitingForFullScreenExit()
            guard let window, notification.object as? NSWindow === window else { return }
            applicationDelegate?.dismissDashboard(window)
        }

        private func stopWaitingForFullScreenExit() {
            guard waitingForFullScreenExit else { return }
            waitingForFullScreenExit = false
            NotificationCenter.default.removeObserver(self, name: NSWindow.didExitFullScreenNotification, object: nil)
        }
    }
}

private struct FirstRunWizard: View {
    @ObservedObject var model: AppModel
    let onFinish: (Bool) -> Void
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "viewfinder")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(LinearGradient(colors: [Color.labBlue, Color.labViolet], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    Text("SCREEN MOTION LAB").font(.system(size: 12, weight: .bold, design: .rounded)).tracking(0.8)
                    Text("First run setup").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Set up later") { onFinish(false) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            .padding(24)

            TabView(selection: $page) {
                wizardPage(
                    title: "A clean, controlled output",
                    description: "Choose a screen, application or window, then shape the scene with blur, framing, a neutral background and a live preview.",
                    symbol: "rectangle.inset.filled.and.person.filled"
                ) {
                    Label("All processing stays on this Mac", systemImage: "lock.shield")
                    Label("Only the finished frame goes to enabled outputs", systemImage: "point.3.connected.trianglepath.dotted")
                }
                .tag(0)

                wizardPage(
                    title: "Review macOS permissions",
                    description: "The macOS picker grants access to a selected source. Full Screen Recording access can enable all-monitor capture and automatic restoration. Input Monitoring is optional for cursor effects.",
                    symbol: "hand.raised.square.on.square"
                ) {
                    permissionRow("Screen Recording", available: model.fullScreenRecordingPermissionGranted)
                    permissionRow("Input Monitoring (optional)", available: model.inputMonitoringPermissionGranted)
                    Button("Open Privacy & Security Settings") {
                        model.openScreenRecordingSettings()
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                }
                .tag(1)

                wizardPage(
                    title: "Choose your first source",
                    description: "The macOS sharing picker lets you choose one display, application or window. You can change it at any time from the dashboard.",
                    symbol: "rectangle.dashed.badge.record"
                ) {
                    Label("Start with the source picker", systemImage: "macwindow")
                    Label("Open Preview to inspect the actual output", systemImage: "play.rectangle")
                    Label("Configure OBS, Syphon, recording or the virtual camera in Output", systemImage: "video.badge.waveform")
                }
                .tag(2)
            }
            .tabViewStyle(.automatic)
            .padding(.horizontal, 20)
            .frame(height: 340)

            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule().fill(page == index ? Color.labBlue : Color.labSeparator).frame(width: page == index ? 22 : 7, height: 7)
                    }
                }
                Spacer()
                if page > 0 {
                    Button("Back") { changePage(by: -1) }
                        .buttonStyle(.bordered)
                }
                Button(page == 2 ? "Choose source" : "Continue") {
                    if page < 2 {
                        changePage(by: 1)
                    } else {
                        model.refreshScreenCapturePermission()
                        onFinish(true)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.labBlue)
            }
            .padding(24)
        }
        .frame(width: 540, height: 500)
        .background(Color.labBackground)
    }

    private func changePage(by offset: Int) {
        let nextPage = min(max(page + offset, 0), 2)
        if model.systemReduceMotionEnabled {
            page = nextPage
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { page = nextPage }
        }
    }

    private func wizardPage<Content: View>(title: String, description: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Color.labBlue)
                .frame(width: 64, height: 64)
                .background(Color.labBlue.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
            Text(title).font(.system(size: 25, weight: .semibold, design: .rounded))
            Text(description).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12, content: content)
                .font(.system(size: 12, weight: .medium))
                .padding(.top, 2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(Color.labPanel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.labSeparator, lineWidth: 1) }
        .padding(.horizontal, 8)
    }

    private func permissionRow(_ title: String, available: Bool) -> some View {
        Label(title, systemImage: available ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(available ? Color.labGreen : Color.secondary)
    }
}

private struct MenuBarControls: View {
    @ObservedObject var model: AppModel
    @ObservedObject var configuration: ConfigurationStore
    let applicationDelegate: ScreenMotionLabApplicationDelegate
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "viewfinder")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Screen Motion Lab").font(.headline)
                    Text(model.isRecording ? "Recording output" : model.status.title)
                        .font(.caption)
                        .foregroundStyle(model.isRecording ? Color.red : Color.secondary)
                }
            }

            Divider()

            Button {
                model.startCaptureFromMenu()
            } label: {
                Label("Start capture", systemImage: "record.circle")
            }
            .disabled(model.isCapturing || model.status == .choosingSource)

            if model.isCapturing {
                Button(role: .destructive) {
                    Task { await model.stopCapture() }
                } label: {
                    Label("Stop capture", systemImage: "stop.fill")
                }
            }

            Button {
                model.chooseSource()
            } label: {
                Label("Choose a different source…", systemImage: "rectangle.dashed.badge.record")
            }
            .disabled(model.isCapturing && model.status == .choosingSource)

            Divider()

            Button {
                model.setCameraPaused(!model.isCameraPaused)
            } label: {
                Label(model.isCameraPaused ? "Resume camera movement" : "Pause camera movement", systemImage: model.isCameraPaused ? "play.fill" : "pause.fill")
            }
            .disabled(!model.isCapturing)

            Button {
                model.toggleFrameFreeze()
            } label: {
                Label(model.isFrameFrozen ? "Resume live output" : "Freeze output frame", systemImage: model.isFrameFrozen ? "play.fill" : "snowflake")
            }
            .disabled(!model.isCapturing)

            Button {
                model.toggleEmergencyPrivacyShield()
            } label: {
                Label(
                    model.isEmergencyPrivacyShieldActive ? "Show output" : "Hide output immediately",
                    systemImage: model.isEmergencyPrivacyShieldActive ? "play.fill" : "eye.slash.fill"
                )
            }
            .disabled(model.isEmergencyPrivacyShieldActive && !model.privacyProtectionAvailable)
            .help("Global shortcut: Control–Option–Command–P")

            Button {
                model.setCameraLocked(!model.isCameraLocked)
            } label: {
                Label(model.isCameraLocked ? "Unlock camera" : "Lock camera", systemImage: model.isCameraLocked ? "lock.open" : "lock.fill")
            }
            .disabled(!model.isCapturing)

            Button {
                model.showFullFrame()
            } label: {
                Label("Full Screen View", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .disabled(!model.isCapturing || configuration.scene.sceneMode != .screen)

            Menu {
                ForEach(configuration.profiles) { profile in
                    Button {
                        configuration.selectProfile(profile.id)
                    } label: {
                        if profile.id == configuration.selectedProfileID {
                            Label(profile.name, systemImage: "checkmark")
                        } else {
                            Text(profile.name)
                        }
                    }
                }
            } label: {
                Label("Profile: \(selectedProfileName)", systemImage: "square.stack.3d.up")
            }

            Button("Open Screen Deck", systemImage: "square.grid.2x2") {
                model.openScreenDeck()
            }

            Button {
                openWindow(id: "live-preview")
            } label: {
                Label("Show live preview", systemImage: "rectangle.inset.filled")
            }

            Button {
                dismissWindow(id: "live-preview")
            } label: {
                Label("Hide live preview", systemImage: "rectangle.slash")
            }

            Button {
                applicationDelegate.openDashboard { openWindow(id: "dashboard") }
            } label: {
                Label("Open Screen Motion Lab", systemImage: "slider.horizontal.3")
            }

            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit Screen Motion Lab", systemImage: "power")
            }

            if let message = model.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private var selectedProfileName: String {
        configuration.profiles.first(where: { $0.id == configuration.selectedProfileID })?.name ?? "Default"
    }
}

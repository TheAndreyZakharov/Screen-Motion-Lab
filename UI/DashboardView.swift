import AppKit
import AVFoundation
import CoreImage
import Darwin
import SwiftUI
import UniformTypeIdentifiers

private enum LabSection: String, CaseIterable {
    case dashboard = "Capture"
    case checks = "Live Checks"
    case scene = "Scene"
    case camera = "Camera"
    case appearance = "Appearance"
    case output = "Output"
    case audio = "Audio"
    case webcam = "Webcam"
    case integrations = "Integrations"
    case privacy = "Privacy"
    case hotkeys = "Hotkeys"
    case screenDeck = "Screen Deck"
    case performance = "Performance"
    case diagnostics = "Diagnostics"
    case general = "General"

    static let workspace: [Self] = [.dashboard, .checks, .output, .audio, .webcam, .integrations]
    static let advanced: [Self] = [.scene, .camera, .appearance, .privacy, .hotkeys, .screenDeck, .performance, .diagnostics, .general]

    var symbol: String {
        switch self {
        case .dashboard: "square.grid.2x2.fill"
        case .checks: "checkmark.circle"
        case .scene: "rectangle.on.rectangle"
        case .camera: "viewfinder"
        case .appearance: "sparkles"
        case .output: "dot.radiowaves.left.and.right"
        case .audio: "speaker.wave.2.fill"
        case .webcam: "web.camera.fill"
        case .integrations: "point.3.connected.trianglepath.dotted"
        case .privacy: "hand.raised.fill"
        case .hotkeys: "keyboard"
        case .screenDeck: "square.grid.2x2"
        case .performance: "gauge.with.dots.needle.67percent"
        case .diagnostics: "waveform.path.ecg.rectangle"
        case .general: "gearshape"
        }
    }
}

private enum QuickCaptureMode: String, CaseIterable, Identifiable {
    case smart
    case fullScreen
    case selectedWindow
    case webcamOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: "Active app"
        case .fullScreen: "Entire screen"
        case .selectedWindow: "Specific window"
        case .webcamOnly: "Webcam only"
        }
    }

    var subtitle: String {
        switch self {
        case .smart: "Follows the window you switch to"
        case .fullScreen: "Shows the full display"
        case .selectedWindow: "Places one app over a clean background"
        case .webcamOnly: "Shows the full camera frame"
        }
    }

    var symbol: String {
        switch self {
        case .smart: "macwindow.on.rectangle"
        case .fullScreen: "display"
        case .selectedWindow: "rectangle.inset.filled"
        case .webcamOnly: "web.camera.fill"
        }
    }
}

private struct WindowSelectionControl: View {
    let title: String
    let placeholder: String
    let windows: [WindowDescriptor]
    @Binding var selection: UInt32?
    @State private var isPresented = false

    private var selectedWindow: WindowDescriptor? {
        windows.first(where: { $0.id == selection })
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 10) {
                Text(title)
                    .foregroundStyle(.secondary)
                Text(selectedWindow.map { "\($0.applicationName) — \($0.title)" } ?? placeholder)
                    .foregroundStyle(selectedWindow == nil ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(Color.labControlSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.labSeparator, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            ScrollView {
                VStack(spacing: 4) {
                    if windows.isEmpty {
                        Text("No available windows. Refresh the window list or choose a display source.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                            .padding(.horizontal, 12)
                    }
                    ForEach(windows) { window in
                        Button {
                            selection = window.id
                            isPresented = false
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "macwindow")
                                    .foregroundStyle(Color.labBlue)
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(window.title).lineLimit(1)
                                    Text("\(window.applicationName) · \(window.width) × \(window.height)")
                                        .font(.system(size: 11)).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                if selection == window.id {
                                    Image(systemName: "checkmark").foregroundStyle(Color.labBlue)
                                }
                            }
                            .font(.system(size: 12, weight: selection == window.id ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .background(selection == window.id ? Color.labBlue.opacity(0.12) : .clear,
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
            .frame(width: 400, height: min(max(CGFloat(windows.count) * 52 + 16, 84), 380))
        }
    }
}

struct DashboardView: View {
    private static let minimumWidth: CGFloat = 540
    private static let sidebarWidth: CGFloat = 218
    private static let sidebarBreakpoint: CGFloat = 860

    private static let hardwareSummary: String = {
        var chip = "Apple Silicon"
        var length = 0
        let key = "machdep.cpu.brand_string"
        if sysctlbyname(key, nil, &length, nil, 0) == 0, length > 0 {
            var bytes = [UInt8](repeating: 0, count: length)
            if bytes.withUnsafeMutableBytes({ sysctlbyname(key, $0.baseAddress, &length, nil, 0) }) == 0 {
                let name = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { chip = name }
            }
        }
        let memoryGB = Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824).rounded())
        return memoryGB > 0 ? "\(chip) · \(memoryGB) GB" : chip
    }()

    @ObservedObject var model: AppModel
    @ObservedObject var configuration: ConfigurationStore
    @ObservedObject private var obsClient: OBSWebSocketClient
    @ObservedObject private var cameraExtension: CameraExtensionManager
    @ObservedObject private var obsSystemAudioBridge: OBSSystemAudioBridge
    @Environment(\.openWindow) private var openWindow
    @AppStorage("screenMotionLab.advancedSettingsEnabled") private var advancedSettingsEnabled = false
    @AppStorage("screenMotionLab.interfaceAppearance") private var interfaceAppearanceRawValue = InterfaceAppearance.system.rawValue
    @AppStorage(ScreenMotionLabApplicationDelegate.hidesDockIconOnCloseKey) private var hidesDockIconOnClose = false
    @AppStorage("screenMotionLab.sidebarCollapsed") private var sidebarCollapsed = false
    @State private var selection: LabSection = .dashboard
    @State private var advancedNavigationExpanded = false
    @State private var renameProfilePresented = false
    @State private var deleteProfilePresented = false
    @State private var resetProfilePresented = false
    @State private var profileName = ""
    @State private var profileError: String?
    @State private var didShowProfileRecoveryNotice = false
    @State private var pendingProfileImport: Data?
    @State private var recordingShortcutAction: ShortcutAction?
    @State private var obsPassword = ""
    @State private var showEnableLocalOBSConfirmation = false
    @State private var selectedApplicationRuleBundleIdentifier = ""
    @State private var webcamPlacementShowsMinimum = false
    @State private var selectedCameraLayerID: UUID?
    @State private var availableCameraDevices: [AVCaptureDevice] = []
    @State private var selectedWebOverlayID: UUID?

    init(model: AppModel, configuration: ConfigurationStore) {
        self.model = model
        self.configuration = configuration
        self.obsClient = model.obsWebSocketClient
        self.cameraExtension = model.cameraExtensionManager
        self.obsSystemAudioBridge = model.obsSystemAudioBridge
    }

    var body: some View {
        GeometryReader { geometry in
            let narrowWindow = geometry.size.width < Self.sidebarBreakpoint
            let showsSidebar = !narrowWindow && !sidebarCollapsed
            let contentWidth = geometry.size.width - (showsSidebar ? Self.sidebarWidth + 1 : 0)

            VStack(spacing: 0) {
                if !showsSidebar {
                    sidebarHeader(inSidebar: false, narrowWindow: narrowWindow)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(Color.labSidebar)
                    Divider()
                }
                HStack(spacing: 0) {
                    if showsSidebar {
                        sidebar
                        Rectangle().fill(Color.labSeparator).frame(width: 1)
                    }
                    dashboard(compact: contentWidth < 740)
                }
                if !showsSidebar {
                    Divider()
                    sidebarStatus(inSidebar: false)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.labSidebar)
                }
            }
        }
        .frame(minWidth: Self.minimumWidth, minHeight: 440)
        .background(Color.labBackground)
        .sheet(isPresented: Binding(
            get: { model.manualSourcePickerPresented },
            set: { if !$0 { model.dismissManualSourcePicker() } }
        )) {
            ManualCaptureSourcePicker(model: model)
                .frame(minWidth: 500, minHeight: 400)
        }
        .task {
            await model.refreshAvailableWindows()
            model.refreshAvailableDisplays()
            obsPassword = model.obsWebSocketClient.savedPassword
            if !didShowProfileRecoveryNotice, let recoveryNotice = configuration.recoveryNotice {
                didShowProfileRecoveryNotice = true
                profileError = recoveryNotice
            } else if let persistenceError = configuration.persistenceError {
                profileError = persistenceError
            }
        }
        .onChange(of: selection) { _, newValue in
            if LabSection.advanced.contains(newValue) {
                advancedNavigationExpanded = true
            }
        }
        .onChange(of: configuration.persistenceError) { _, error in
            if let error { profileError = error }
        }
        .alert("Rename profile", isPresented: $renameProfilePresented) {
            TextField("Profile name", text: $profileName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                guard !profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    profileError = "Enter a profile name."
                    return
                }
                configuration.renameSelectedProfile(profileName)
            }
        } message: {
            Text("Choose a name for the active profile.")
        }
        .confirmationDialog("Delete this profile?", isPresented: $deleteProfilePresented, titleVisibility: .visible) {
            Button("Delete Profile", role: .destructive) { configuration.deleteSelectedProfile() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The active profile and its settings will be removed.")
        }
        .confirmationDialog("Reset this profile?", isPresented: $resetProfilePresented, titleVisibility: .visible) {
            Button("Reset Profile", role: .destructive) { configuration.resetSelectedProfile() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All settings in the active profile will return to their defaults.")
        }
        .alert("Could not complete action", isPresented: Binding(
            get: { profileError != nil },
            set: { if !$0 { profileError = nil } }
        )) {
            Button("OK", role: .cancel) { profileError = nil }
        } message: {
            Text(profileError ?? "Unknown error")
        }
        .confirmationDialog("Import profiles", isPresented: Binding(
            get: { pendingProfileImport != nil },
            set: { if !$0 { pendingProfileImport = nil } }
        ), titleVisibility: .visible) {
            Button("Add to existing profiles") { applyProfileImport(replacing: false) }
            Button("Replace all profiles", role: .destructive) { applyProfileImport(replacing: true) }
            Button("Cancel", role: .cancel) { pendingProfileImport = nil }
        } message: {
            Text("Choose whether to merge profiles from the selected file or replace the current profile library.")
        }
        .confirmationDialog("Enable local OBS audio controls?", isPresented: $showEnableLocalOBSConfirmation, titleVisibility: .visible) {
            Button("Quit OBS, enable server and reconnect") {
                Task { await obsClient.enableLocalOBSIntegration() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("OBS will close, so finish any recording or stream first. Screen Motion Lab will enable its password-protected WebSocket server, keep the current password and port, then reopen OBS. The server may be reachable from your local network and stays enabled until you turn it off in OBS.")
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            sidebarHeader(inSidebar: true)
                .padding(.horizontal, 13)
                .padding(.top, 14)
                .fixedSize(horizontal: false, vertical: true)

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    sidebarNavigation
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                .onChange(of: selection) { _, section in
                    withAnimation(.easeOut(duration: 0.16)) { proxy.scrollTo(section) }
                }
                .frame(maxHeight: .infinity)
            }

            sidebarStatus(inSidebar: true)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: Self.sidebarWidth)
        .background(Color.labSidebar)
    }

    private func sidebarHeader(inSidebar: Bool, narrowWindow: Bool = false) -> some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(LinearGradient(colors: [.labBlue, .labViolet], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "viewfinder")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 35, height: 35)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("SCREEN MOTION")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.7)
                    .fixedSize()
                Text("LAB")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .tracking(2)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Screen Motion Lab")

            if narrowWindow {
                Spacer(minLength: 0)
                compactNavigation
            } else {
                if inSidebar { Spacer(minLength: 0) }
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { sidebarCollapsed.toggle() }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color.labControlSurface, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(sidebarCollapsed ? "Show sidebar" : "Hide sidebar")
                .accessibilityLabel(sidebarCollapsed ? "Show sidebar" : "Hide sidebar")
                if !inSidebar { Spacer(minLength: 0) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var compactNavigation: some View {
        Menu {
            Section("Workspace") {
                ForEach(LabSection.workspace, id: \.self) { section in
                    navigationItem(section)
                }
            }
            Section("Advanced settings") {
                ForEach(LabSection.advanced, id: \.self) { section in
                    navigationItem(section)
                }
            }
        } label: {
            Label(selection.rawValue, systemImage: selection.symbol)
        }
        .menuStyle(.borderedButton)
        .help("Switch workspace sections")
    }

    private func navigationItem(_ section: LabSection) -> some View {
        Button {
            selection = section
        } label: {
            Label(section.rawValue, systemImage: section == selection ? "checkmark" : section.symbol)
        }
    }

    private var sidebarNavigation: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("WORKSPACE")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(1.2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 12)
                .padding(.bottom, 5)

            ForEach(LabSection.workspace, id: \.self) { section in
                sectionButton(section)
            }

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    advancedNavigationExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(advancedNavigationExpanded ? 90 : 0))
                        .frame(width: 12)
                    Image(systemName: "slider.horizontal.3")
                        .frame(width: 19)
                    Text("Advanced settings")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if advancedNavigationExpanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(LabSection.advanced, id: \.self) { section in
                        sectionButton(section, isNested: true)
                    }
                }
                .padding(.leading, 8)
                .padding(.top, 5)
            }
        }
    }

    private func sidebarStatus(inSidebar: Bool) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.isCapturing ? Color.labGreen : Color.labMuted)
                .frame(width: 7, height: 7)
            if !inSidebar {
                Text(Self.hardwareSummary)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.isCapturing ? "OUTPUT ACTIVE" : "OUTPUT STOPPED")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(0.6)
                    Text(Self.hardwareSummary)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, inSidebar ? 12 : 9)
        .padding(.vertical, inSidebar ? 10 : 4)
        .background(Color.labControlSurface, in: RoundedRectangle(cornerRadius: 9))
        .help("Chip and installed memory")
        .accessibilityElement(children: .combine)
    }

    private func sectionButton(_ section: LabSection, isNested: Bool = false) -> some View {
        Button {
            selection = section
        } label: {
            HStack(spacing: 12) {
                Image(systemName: section.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 19)
                Text(section.rawValue).font(.system(size: 13, weight: selection == section ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(selection == section ? Color.primary : Color.secondary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .background(selection == section ? Color.labSelection : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, isNested ? 2 : 0)
        .id(section)
    }

    private func dashboard(compact: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if selection == .dashboard {
                    quickCaptureControls(compact: compact)
                    liveOutput
                    metrics
                    sourceCard
                } else {
                    sectionSummary(selection, compact: compact)
                }
            }
            .padding(.horizontal, compact ? 16 : 34)
            .padding(.top, 28)
            .padding(.bottom, 32)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Color.labBackground)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(selection.rawValue)
                        .font(.system(size: 25, weight: .semibold, design: .rounded))
                    Text(selection == .dashboard ? "Inspect the selected source and live output." : "Configure your complete live composition.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    Circle().fill(model.isRecording ? Color.labRed : (model.isCapturing ? Color.labGreen : Color.labMuted)).frame(width: 7, height: 7)
                    Text(model.isRecording ? "Recording" : model.status.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.labControlSurface, in: Capsule())
                Button {
                    model.toggleEmergencyPrivacyShield()
                } label: {
                    Label(
                        model.isEmergencyPrivacyShieldActive ? "Resume output" : "Hide output",
                        systemImage: model.isEmergencyPrivacyShieldActive ? "play.fill" : "eye.slash.fill"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(model.isEmergencyPrivacyShieldActive ? Color.labGreen : Color.labRed)
                .disabled(model.isEmergencyPrivacyShieldActive && !model.privacyProtectionAvailable)
                .help(model.isEmergencyShortcutRegistered
                    ? "Emergency privacy shield · Control–Option–Command–P"
                    : "Global shortcut unavailable. Use this button to hide the output.")
            }
            HStack {
                profilePicker
                Spacer(minLength: 0)
            }
        }
    }

    private var profilePicker: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(BuiltInScenePreset.allCases) { preset in
                        Button {
                            configuration.scene = preset.applying(to: configuration.scene)
                        } label: { Text(preset.title) }
                        .help(preset.description)
                    }
                } label: {
                    Label("Presets", systemImage: "slider.horizontal.3")
                        .frame(minWidth: 90, minHeight: 30)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderedButton)
                .help("Apply a built-in scene preset to the active profile")

                Picker("Profile", selection: Binding(
                    get: { configuration.selectedProfileID },
                    set: { configuration.selectProfile($0) }
                )) {
                    ForEach(configuration.profiles) { profile in
                        Text(profile.name).tag(profile.id)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
                .help("Active profile")
            }

            Spacer(minLength: 12)

            HStack(spacing: 6) {
                Button {
                    configuration.createProfile(named: "Profile")
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.bordered)
                .frame(minWidth: 36, minHeight: 34)
                .help("Create profile from current settings")

                Button {
                    configuration.duplicateSelectedProfile()
                } label: {
                    Image(systemName: "plus.square.on.square")
                }
                .buttonStyle(.bordered)
                .frame(minWidth: 36, minHeight: 34)
                .help("Duplicate active profile")

                Menu {
                    Button("Rename…", systemImage: "pencil") {
                        profileName = configuration.profiles.first(where: { $0.id == configuration.selectedProfileID })?.name ?? ""
                        renameProfilePresented = true
                    }
                    Button("Reset to defaults…", systemImage: "arrow.counterclockwise") {
                        resetProfilePresented = true
                    }
                    Divider()
                    Button("Import profiles…", systemImage: "square.and.arrow.down", action: importProfiles)
                    Button("Export profiles…", systemImage: "square.and.arrow.up", action: exportProfiles)
                    Divider()
                    Button("Delete profile…", systemImage: "trash", role: .destructive) {
                        deleteProfilePresented = true
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuStyle(.borderedButton)
                .frame(minWidth: 36, minHeight: 34)
                .help("Profile actions")
            }
        }
    }

    private func importProfiles() {
        let panel = NSOpenPanel()
        panel.title = "Import Screen Motion Lab Profiles"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            do {
                pendingProfileImport = try Data(contentsOf: url)
            } catch {
                profileError = error.localizedDescription
            }
        }
    }

    private func exportProfiles() {
        let panel = NSSavePanel()
        panel.title = "Export Screen Motion Lab Profiles"
        panel.nameFieldStringValue = "Screen Motion Lab Profiles.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try configuration.exportProfiles().write(to: url, options: .atomic)
            } catch {
                profileError = error.localizedDescription
            }
        }
    }

    private func chooseBackgroundImage(forMissingSource: Bool = false) {
        chooseVisualMedia(title: forMissingSource ? "Choose a Source Fallback" : "Choose a Background Photo, GIF, or Video") { bookmark in
            if forMissingSource {
                configuration.scene.sourceFallbackBookmark = bookmark
            } else {
                configuration.scene.backgroundImageBookmark = bookmark
            }
        }
    }

    private func chooseVisualMedia(title: String, save: @escaping (Data) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
                save(bookmark)
            } catch {
                profileError = error.localizedDescription
            }
        }
    }

    private func chooseCursorImage() {
        let panel = NSOpenPanel()
        panel.title = "Choose Custom Cursor Image"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                var settings = configuration.scene.cursor
                settings.imageBookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
                configuration.scene.cursorConfiguration = settings
            } catch {
                profileError = error.localizedDescription
            }
        }
    }

    private var cursorSettings: CursorConfiguration { configuration.scene.cursor }

    private func cursorBinding<Value>(_ keyPath: WritableKeyPath<CursorConfiguration, Value>) -> Binding<Value> {
        Binding(
            get: { configuration.scene.cursor[keyPath: keyPath] },
            set: { value in
                var settings = configuration.scene.cursor
                settings[keyPath: keyPath] = value
                settings.normalize()
                configuration.scene.cursorConfiguration = settings
            }
        )
    }

    private func cursorColorBinding(_ keyPath: WritableKeyPath<CursorConfiguration, RGBAColor>) -> Binding<Color> {
        Binding(
            get: {
                let color = configuration.scene.cursor[keyPath: keyPath]
                return Color(red: Double(color.red), green: Double(color.green), blue: Double(color.blue), opacity: Double(color.alpha))
            },
            set: { color in
                let nsColor = NSColor(color).usingColorSpace(.deviceRGB) ?? .white
                var settings = configuration.scene.cursor
                settings[keyPath: keyPath] = RGBAColor(
                    red: Float(nsColor.redComponent),
                    green: Float(nsColor.greenComponent),
                    blue: Float(nsColor.blueComponent),
                    alpha: Float(nsColor.alphaComponent)
                )
                configuration.scene.cursorConfiguration = settings
            }
        )
    }

    private func applyProfileImport(replacing: Bool) {
        guard let data = pendingProfileImport else { return }
        pendingProfileImport = nil
        do {
            try configuration.importProfiles(from: data, replacing: replacing)
        } catch {
            profileError = error.localizedDescription
        }
    }

    private var liveOutput: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.isRecording {
                Label("RECORDING PROCESSED VIDEO", systemImage: "record.circle.fill")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.7)
                    .foregroundStyle(Color.labRed)
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("CAPTURE PREVIEW")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(.secondary)
                    Text(model.isCaptureOutputStopped ? "Output stopped" : model.isPreviewPaused ? "Preview paused" : model.sourceName)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    openWindow(id: "live-preview")
                } label: {
                    Label("Open preview", systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                Button {
                    model.isPreviewPaused.toggle()
                } label: {
                    Label(model.isPreviewPaused ? "Resume preview" : "Pause preview",
                          systemImage: model.isPreviewPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.bordered)
                .disabled(!model.isPreviewPaused && !model.isCapturing && !model.isShowingSourcePlaceholder)
                .help("Pause or resume the preview in Screen Motion Lab. Live output continues.")
            }

            Color.black
                .aspectRatio(
                    CGFloat(configuration.scene.outputWidth) / CGFloat(max(configuration.scene.outputHeight, 1)),
                    contentMode: .fit
                )
                .overlay {
                    if !model.isPreviewPaused && !model.isCaptureOutputStopped {
                        ZStack {
                            MetalPreviewView(
                                frameBuffer: model.outputFrameBuffer,
                                colorSpace: configuration.scene.activeOutputColorSpace,
                                maximumFrameRate: configuration.scene.previewFrameRate,
                                quality: configuration.scene.previewQuality
                            )

                            if !model.hasFrame {
                                VStack(spacing: 13) {
                                    ZStack {
                                        Circle().fill(Color.white.opacity(0.06)).frame(width: 58, height: 58)
                                        Image(systemName: model.isCapturing ? "viewfinder" : "rectangle.dashed.badge.record")
                                            .font(.system(size: 22, weight: .medium))
                                            .foregroundStyle(Color.white.opacity(0.78))
                                    }
                                    VStack(spacing: 5) {
                                        Text(model.isCapturing ? "Waiting for the first frame" : "Your live output appears here")
                                            .font(.system(size: 14, weight: .semibold))
                                        Text("Choose a display or a window to preview the composition.")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    if !model.isCapturing {
                                        Button("Choose source") { model.chooseSource() }
                                            .buttonStyle(.borderedProminent)
                                            .tint(Color.labBlue)
                                            .padding(.top, 3)
                                    }
                                }
                                .padding(12)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color.black)
                            }
                        }
                    }
                }
                .clipped()
                .overlay {
                    Rectangle().strokeBorder(Color.labSeparator, lineWidth: 1)
                }

            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.labRed)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !model.privacyProtectionAvailable {
                Label("Output is hidden until all privacy masks are available.", systemImage: "hand.raised.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.labOrange)
            }
            if model.isEmergencyPrivacyShieldActive {
                Label("Emergency privacy shield is active. Resume explicitly when it is safe.", systemImage: "eye.slash.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.labRed)
            }
            if !model.isEmergencyShortcutRegistered {
                Label("Global emergency shortcut is unavailable; use Hide output here.", systemImage: "keyboard.badge.ellipsis")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.labOrange)
            }

            HStack(spacing: 9) {
                Button {
                    model.chooseSource()
                } label: {
                    Label(model.isCapturing ? "Change source" : "Select source", systemImage: "rectangle.dashed.badge.record")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.labBlue)
                .disabled(model.status == .choosingSource || model.status == .starting)

                if model.status == .choosingSource && !model.isLoadingManualSources {
                    Button("Choose manually") { model.switchToManualSourcePicker() }
                        .buttonStyle(.bordered)
                }

                Button(role: .destructive) {
                    Task { await model.stopCapture() }
                } label: {
                    Label("Stop output", systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canStopCaptureOutput)
                .help("Stop the broadcast and send black video with no audio to OBS.")
                Spacer()
                Text(model.outputSize)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .background(Color.labPanel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.labSeparator, lineWidth: 1)
        }
    }

    private var quickCaptureMode: QuickCaptureMode {
        if configuration.scene.webcamOnly { return .webcamOnly }
        if configuration.scene.sceneMode == .selectedWindowOnBackground { return .selectedWindow }
        switch configuration.scene.camera.mode {
        case .fullScreen: return .fullScreen
        default: return .smart
        }
    }

    private func quickCaptureControls(compact: Bool) -> some View {
        SettingsCard(title: "What should the stream show?", subtitle: "Choose a simple mode. Smart follows the app window you switch to.") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: compact ? 2 : 4), spacing: 10) {
                ForEach(QuickCaptureMode.allCases) { mode in
                    Button {
                        setQuickCaptureMode(mode)
                    } label: {
                        VStack(alignment: .leading, spacing: 9) {
                            Image(systemName: mode.symbol)
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(quickCaptureMode == mode ? Color.labBlue : Color.secondary)
                            Text(mode.title)
                                .font(.system(size: 13, weight: .semibold))
                            Text(mode.subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
                        .padding(12)
                        .background(quickCaptureMode == mode ? Color.labBlue.opacity(0.12) : Color.labControlSurface,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(quickCaptureMode == mode ? Color.labBlue.opacity(0.55) : Color.labSeparator, lineWidth: 1)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            if quickCaptureMode != .webcamOnly {
            HStack(spacing: 12) {
                Image(systemName: "square.on.square")
                    .foregroundStyle(Color.labBlue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("All monitors as one canvas")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Uses their arrangement in macOS. All capture modes can reach every display.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("All monitors as one canvas", isOn: $configuration.scene.capturesAllDisplays)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            .padding(.top, 6)
            }

            if quickCaptureMode != .webcamOnly {
            HStack(spacing: 12) {
                Label("Follow cursor", systemImage: "cursorarrow.motionlines")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Toggle("Follow cursor", isOn: Binding(
                    get: { configuration.scene.cursorFollowOverlayEnabled },
                    set: { enabled in
                        if configuration.scene.camera.mode == .cursorFollow {
                            configuration.scene.camera.mode = .fullScreen
                        }
                        configuration.scene.cursorFollowOverlayEnabled = enabled
                        if enabled {
                            configuration.scene.camera.minimumZoom = 1
                            configuration.scene.camera.maximumZoom = max(configuration.scene.camera.maximumZoom, 4)
                            configuration.scene.camera.transitionStrategy = .smooth
                            configuration.scene.camera.animationModel = .criticallyDampedSpring
                            configuration.scene.camera.animationDuration = 0.24
                            configuration.scene.camera.deadZone = 0.075
                            configuration.scene.camera.hysteresis = 0.012
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
            }
            .padding(.top, 5)
            }

            if configuration.scene.cursorFollowOverlayEnabled && quickCaptureMode != .webcamOnly {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Label("Cursor zoom", systemImage: "plus.magnifyingglass")
                            .font(.system(size: 12, weight: .medium))
                        Slider(value: Binding(
                            get: { Double(configuration.scene.cursorFollowZoom) },
                            set: { configuration.scene.cursorFollowZoom = Float($0) }
                        ), in: 1 ... 4, step: 0.1)
                        .accessibilityLabel("Cursor zoom")
                        Text(String(format: "%.1f×", configuration.scene.cursorFollowZoom))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .frame(width: 44, alignment: .trailing)
                    }
                    Text("Move the pointer freely inside a small area; the view follows smoothly when it leaves that area.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
            if quickCaptureMode != .selectedWindow && quickCaptureMode != .webcamOnly {
                HStack(spacing: 8) {
                    Image(systemName: "macwindow.on.rectangle")
                        .foregroundStyle(Color.labGreen)
                    Text("\(quickCaptureMode == .smart ? "Following" : "Sharp area") · \(model.activeTargetWindowName)")
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                    Toggle("Blur other windows", isOn: Binding(
                        get: { configuration.scene.blurMode == .background },
                        set: { setBackgroundBlur($0) }
                    ))
                    .toggleStyle(.switch)
                }
                .padding(.top, 4)
            } else if quickCaptureMode == .selectedWindow {
                if model.isDisplayCaptureSource {
                    WindowSelectionControl(
                        title: "Window",
                        placeholder: "Choose an app window",
                        windows: model.availableWindows,
                        selection: Binding(
                        get: { configuration.scene.selectedWindowID },
                        set: { selectedID in
                            configuration.scene.selectedWindowID = selectedID
                            configuration.scene.selectedWindowBundleIdentifier = selectedID
                                .flatMap { id in model.availableWindows.first(where: { $0.id == id })?.bundleIdentifier }
                        }
                    ))
                    .frame(maxWidth: 520)
                } else {
                    HStack {
                        Label("Choose a display first, then select the app window.", systemImage: "display")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Choose display") { model.chooseSource() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.labBlue)
                    }
                }
            }
        }
    }

    private func setQuickCaptureMode(_ mode: QuickCaptureMode) {
        if mode == .webcamOnly {
            Task { await model.startWebcamOnlyCapture() }
            return
        }
        var scene = configuration.scene
        let wasWebcamOnly = scene.webcamOnly
        if scene.webcamOnly {
            scene.webcamOnly = false
        }
        switch mode {
        case .smart:
            scene.sceneMode = .screen
            scene.camera.mode = .smart
            scene.blurMode = .background
            scene.selectedWindowID = nil
            scene.selectedWindowBundleIdentifier = nil
        case .fullScreen:
            scene.sceneMode = .screen
            scene.camera.mode = .fullScreen
            scene.selectedWindowID = nil
            scene.selectedWindowBundleIdentifier = nil
        case .selectedWindow:
            scene.sceneMode = .selectedWindowOnBackground
            scene.camera.mode = .manual
            scene.fitMode = .fit
            scene.blurMode = .off
            if let activeWindowID = model.activeTargetWindowID {
                scene.selectedWindowID = activeWindowID
                scene.selectedWindowBundleIdentifier = model.availableWindows.first(where: { $0.id == activeWindowID })?.bundleIdentifier
            }
        case .webcamOnly:
            break
        }
        configuration.scene = scene
        if wasWebcamOnly {
            Task { await model.resumeScreenCaptureAfterWebcamOnly() }
        } else if !model.isCapturing {
            model.startCaptureFromMenu()
        }
    }

    private func setBackgroundBlur(_ enabled: Bool) {
        var scene = configuration.scene
        scene.blurMode = enabled ? .background : .off
        if enabled {
            scene.selectedWindowID = nil
            scene.selectedWindowBundleIdentifier = nil
        }
        configuration.scene = scene
    }

    private var metrics: some View {
        HStack(spacing: 12) {
            MetricCard(title: "CAPTURE RATE", value: "\(model.frameRate) FPS", symbol: "waveform.path", accent: .labBlue)
            MetricCard(title: "SOURCE SIZE", value: model.sourceSize, symbol: "rectangle.expand.vertical", accent: .labViolet)
            MetricCard(title: "CAPTURE", value: model.isCapturing ? "Streaming" : "Standby", symbol: "record.circle", accent: model.isCapturing ? .labGreen : Color.labMuted)
        }
    }

    private var sourceCard: some View {
        HStack(spacing: 16) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 18))
                .foregroundStyle(Color.labGreen)
                .frame(width: 42, height: 42)
                .background(Color.labGreen.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text("Private by design").font(.system(size: 13, weight: .semibold))
                Text("Screen frames are processed locally on this Mac.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.labGreen)
        }
        .padding(16)
        .background(Color.labPanel, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.labSeparator, lineWidth: 1) }
    }

    private func sectionSummary(_ section: LabSection, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: section.symbol)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(Color.labBlue)
                    .frame(width: 52, height: 52)
                    .background(Color.labBlue.opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
                VStack(alignment: .leading, spacing: 4) {
                    Text(section.rawValue).font(.system(size: 19, weight: .semibold))
                    Text(sectionDescription(section)).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            switch section {
            case .scene:
                sceneControls
            case .camera:
                cameraControls
            case .appearance:
                appearanceControls
            case .output:
                outputControls
            case .audio:
                audioControls(compact: compact)
            case .webcam:
                webcamControls
            case .integrations:
                integrationsPanel
            case .privacy:
                privacyPanel
            case .hotkeys:
                hotkeyControls
            case .screenDeck:
                SettingsCard(title: "Deck buttons", subtitle: "Choose which actions appear and set their order.") {
                    ScreenDeckSettings(model: model)
                }
            case .performance:
                performancePanel
            case .diagnostics:
                diagnosticsPanel
            case .general:
                generalPanel
            case .checks:
                liveChecksPanel
            case .dashboard:
                liveOutput
            }
        }
    }

    private var sceneControls: some View {
        VStack(spacing: 14) {
            SettingsCard(title: "Scene source", subtitle: "Compose a display or a single selected window.") {
                Picker("Scene mode", selection: $configuration.scene.sceneMode) {
                    ForEach(SceneMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                if configuration.scene.sceneMode == .selectedWindowOnBackground {
                    WindowSelectionControl(
                        title: "Foreground window",
                        placeholder: "Choose a window",
                        windows: model.availableWindows,
                        selection: Binding(
                        get: { configuration.scene.selectedWindowID },
                        set: { windowID in
                            configuration.scene.selectedWindowID = windowID
                            configuration.scene.selectedWindowBundleIdentifier = windowID
                                .flatMap { selectedID in model.availableWindows.first(where: { $0.id == selectedID })?.bundleIdentifier }
                        }
                    ))
                    if configuration.scene.selectedWindowID.map({ selectedID in
                        model.availableWindows.contains(where: { $0.id == selectedID })
                    }) != true {
                        Label("Choose the intended window. Screen content stays hidden until capture is verified.", systemImage: "hand.raised.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.labOrange)
                    }
                    Text("Select a display as the base source. Screen Motion Lab captures only the chosen window and places it over the neutral background.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Picker("Image placement", selection: $configuration.scene.fitMode) {
                    ForEach(FitMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                if configuration.scene.fitMode == .smart {
                    Text("Smart Fit uses Fill when it crops no more than 12% of the source; larger crops use Fit. Automatic framing follows the active window or cursor.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if configuration.scene.fitMode == .custom {
                    LabeledSlider(title: "Placement scale", value: $configuration.scene.placementScale, range: 0.5 ... 2, suffix: "×")
                    LabeledSlider(title: "Horizontal position", value: $configuration.scene.placementPositionX, range: 0 ... 1, suffix: "")
                    LabeledSlider(title: "Vertical position", value: $configuration.scene.placementPositionY, range: 0 ... 1, suffix: "")
                }
            }
            SettingsCard(title: "Blur", subtitle: "The selected effect is rendered on the GPU.") {
                Picker("Blur mode", selection: $configuration.scene.blurMode) {
                    ForEach(BlurMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                if configuration.scene.blurMode != .off {
                    LabeledSlider(title: "Strength", value: $configuration.scene.blurRadius,
                                  range: 1 ... SceneConfiguration.maximumBlurRadius, suffix: " px")
                }
                if configuration.scene.blurMode == .selectedWindows || configuration.scene.blurMode == .background {
                    if configuration.scene.sceneMode == .screen {
                        LabeledSlider(title: "Mask padding", value: $configuration.scene.blurMaskPadding, range: 0 ... 64, suffix: " pt")
                    }
                    if configuration.scene.blurMode == .background && configuration.scene.sceneMode == .screen {
                        WindowSelectionControl(
                            title: "Keep sharp",
                            placeholder: "Choose a window",
                            windows: model.availableWindows,
                            selection: Binding(
                            get: { configuration.scene.selectedWindowID },
                            set: { windowID in
                                configuration.scene.selectedWindowID = windowID
                                configuration.scene.selectedWindowBundleIdentifier = windowID
                                    .flatMap { selectedID in model.availableWindows.first(where: { $0.id == selectedID })?.bundleIdentifier }
                            }
                        ))
                        if configuration.scene.selectedWindowID.map({ selectedID in
                            model.availableWindows.contains(where: { $0.id == selectedID })
                        }) != true {
                            Label("Choose the intended focus window. Until then, the entire frame stays blurred.", systemImage: "eye.slash.fill")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.labOrange)
                        }
                        Text("The selected window stays sharp while the rest of the captured screen is blurred.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    if configuration.scene.blurMode == .background
                        && configuration.scene.sceneMode == .selectedWindowOnBackground {
                        Text("The foreground window stays sharp. Blur is visible on a custom background image; flat and gradient backgrounds remain unchanged.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                if configuration.scene.blurMode == .selectedWindows
                    || configuration.scene.blurMode == .background
                    || configuration.scene.trackedWindows.contains(where: \.isPrivate) {
                    windowMaskList
                }
            }
            SettingsCard(title: "Always blur applications", subtitle: "These application windows stay blurred in every capture and blur mode.") {
                HStack {
                    Text("Passwords is protected by default. Add other applications from your Mac.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        chooseAlwaysBlurredApplication()
                    } label: {
                        Label("Add application…", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                }
                ForEach(model.alwaysBlurredApplications) { application in
                    HStack(spacing: 10) {
                        Image(systemName: "eye.slash.fill")
                            .foregroundStyle(Color.labBlue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(application.name).font(.system(size: 12, weight: .medium))
                            Text(application.bundleIdentifier)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if application.bundleIdentifier == AlwaysBlurredApplication.passwords.bundleIdentifier {
                            Text("Default")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        } else {
                            Button("Remove") {
                                model.removeAlwaysBlurredApplication(application.bundleIdentifier)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Text("Includes popups and dialogs when macOS exposes them as windows of the same application.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func chooseAlwaysBlurredApplication() {
        let panel = NSOpenPanel()
        panel.title = "Choose an Application to Always Blur"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.addAlwaysBlurredApplication(at: url)
        }
    }

    private var generalPanel: some View {
        VStack(spacing: 14) {
            SettingsCard(title: "Replay clips", subtitle: "Save recent live output as an MP4 using the recording audio settings in Output.") {
                ReplaySettingsControls(replay: model.replayBuffer) { selection = .hotkeys }
            }
            SettingsCard(title: "Missing source", subtitle: "Keep the source in place with a loading indicator while it reconnects.") {
                HStack {
                    Button(configuration.scene.sourceFallbackBookmark == nil ? "Choose photo, GIF or video…" : "Replace media…") {
                        chooseBackgroundImage(forMissingSource: true)
                    }
                    if configuration.scene.sourceFallbackBookmark != nil {
                        Button("Use default") { configuration.scene.sourceFallbackBookmark = nil }
                    }
                }
            }
            SettingsCard(title: "Window behavior", subtitle: "Keep Screen Motion Lab running when you click the red close button.") {
                Toggle("Hide Dock icon when closing the main window", isOn: $hidesDockIconOnClose)
                Text("When off, the button minimizes the window to the Dock. When on, reopen the window from the Screen Motion Lab menu bar icon.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            SettingsCard(title: "Launch at login", subtitle: "Register Screen Motion Lab as a macOS Login Item.") {
                Toggle("Open Screen Motion Lab when I sign in", isOn: Binding(
                    get: { model.launchAtLoginRequested },
                    set: { model.setLaunchAtLogin($0) }
                ))
                Text(model.loginItemStatusDescription)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                if model.loginItemStatus == .requiresApproval || model.loginItemStatus == .notFound {
                    Button("Open Login Items Settings") { model.openLoginItemsSettings() }
                        .buttonStyle(.bordered)
                }
            }
            SettingsCard(title: "Capture at launch", subtitle: "Restore the last selected display, app or window when the app starts.") {
                Toggle("Automatically start capture when the app opens", isOn: $model.automaticallyStartCapture)
                Text("This setting is independent from launch at login. If macOS no longer offers the saved source, Screen Motion Lab opens the source picker.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            SettingsCard(title: "Appearance", subtitle: "Choose how Screen Motion Lab follows or overrides the macOS interface theme.") {
                Picker("Interface theme", selection: $interfaceAppearanceRawValue) {
                    ForEach(InterfaceAppearance.allCases) { appearance in
                        Text(appearance.title).tag(appearance.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
            }
        }
    }

    private var windowMaskList: some View {
        let availableIDs = Set(model.availableWindows.map(\.id))
        let visibleWindows = configuration.scene.sceneMode == .selectedWindowOnBackground
            ? model.availableWindows.filter { $0.id == configuration.scene.selectedWindowID }
            : model.availableWindows
        let relevantPrivateIDs = configuration.scene.sceneMode == .selectedWindowOnBackground
            ? Set(configuration.scene.selectedWindowID.map { [$0] } ?? [])
            : Set(configuration.scene.trackedWindows.filter(\.isPrivate).map(\.id))
        let unavailablePrivateWindows = configuration.scene.trackedWindows.filter {
            relevantPrivateIDs.contains($0.id) && $0.isPrivate && !availableIDs.contains($0.id)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Windows on screen").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    Task { await model.refreshAvailableWindows() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            if visibleWindows.isEmpty {
                Text(configuration.scene.sceneMode == .selectedWindowOnBackground
                    ? "The selected foreground window is unavailable. Choose another window above."
                    : "No windows are available. Start screen recording permission and refresh the list.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                ForEach(visibleWindows) { window in
                    let isAlwaysBlurred = model.alwaysBlurredApplications.contains {
                        $0.bundleIdentifier == window.bundleIdentifier
                    }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(window.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Text(window.applicationName).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if isAlwaysBlurred {
                            Text("Always blurred")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.labBlue)
                        }
                        Toggle("Blur", isOn: Binding(
                            get: { isAlwaysBlurred || (configuration.scene.trackedWindows.first(where: { $0.id == window.id })?.shouldBlur ?? false) },
                            set: { setTrackedWindow(window.id, blur: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(isAlwaysBlurred)
                        .help(isAlwaysBlurred ? "This application is always blurred" : "Blur this window")
                        Toggle("Private", isOn: Binding(
                            get: { configuration.scene.trackedWindows.first(where: { $0.id == window.id })?.isPrivate ?? false },
                            set: { setTrackedWindow(window.id, isPrivate: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .help("Cover this window with an opaque privacy mask")
                    }
                    .padding(.vertical, 5)
                    if window.id != visibleWindows.last?.id {
                        Divider().opacity(0.5)
                    }
                }
            }
            if !unavailablePrivateWindows.isEmpty {
                Divider()
                Label("Private window masks are unavailable. Output stays hidden until each stale rule is removed or its window returns.", systemImage: "hand.raised.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.labOrange)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(unavailablePrivateWindows) { window in
                    HStack {
                        Text("Unavailable private window · \(window.id)")
                            .font(.system(size: 11, design: .monospaced))
                        Spacer()
                        Button("Remove privacy rule") {
                            setTrackedWindow(window.id, isPrivate: false)
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    private func setTrackedWindow(_ id: UInt32, blur: Bool? = nil, isPrivate: Bool? = nil) {
        var tracked = configuration.scene.trackedWindows
        if let index = tracked.firstIndex(where: { $0.id == id }) {
            if let blur { tracked[index].shouldBlur = blur }
            if let isPrivate { tracked[index].isPrivate = isPrivate }
            if !tracked[index].shouldBlur && !tracked[index].isPrivate {
                tracked.remove(at: index)
            }
        } else {
            tracked.append(TrackedWindow(id: id, shouldBlur: blur ?? false, isPrivate: isPrivate ?? false))
        }
        configuration.scene.trackedWindows = tracked
    }

    private var cameraControls: some View {
        VStack(spacing: 14) {
            SettingsCard(title: "Framing", subtitle: "Tune the virtual camera position and zoom.") {
                Toggle("Show expert camera controls", isOn: $advancedSettingsEnabled)
                Picker("Camera mode", selection: Binding(
                    get: { configuration.scene.camera.mode },
                    set: { model.setCameraMode($0) }
                )) {
                    ForEach(CameraBehaviorMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .frame(maxWidth: 320)
                .disabled(configuration.scene.sceneMode != .screen)
                Toggle("Reduce camera motion", isOn: $configuration.scene.camera.reducesMotion)
                    .disabled(configuration.scene.sceneMode != .screen)
                Text("Camera targets switch instantly when this option or macOS Reduce Motion is enabled.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                if model.systemReduceMotionEnabled {
                    Label("macOS Reduce Motion is enabled and always takes effect.", systemImage: "figure.walk.motion")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.labBlue)
                }
                if configuration.scene.sceneMode != .screen {
                    Text("Camera modes apply to screen composition. The selected-window scene has independent framing controls.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if configuration.scene.sceneMode == .screen && configuration.scene.camera.mode == .regionFocus {
                    LabeledSlider(title: "Region left", value: $configuration.scene.camera.regionX, range: 0 ... 0.95, suffix: "")
                    LabeledSlider(title: "Region top", value: $configuration.scene.camera.regionY, range: 0 ... 0.95, suffix: "")
                    LabeledSlider(title: "Region width", value: $configuration.scene.camera.regionWidth, range: 0.05 ... (1 - configuration.scene.camera.regionX), suffix: "")
                    LabeledSlider(title: "Region height", value: $configuration.scene.camera.regionHeight, range: 0.05 ... (1 - configuration.scene.camera.regionY), suffix: "")
                    Text("Region coordinates are normalized to the selected display.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if configuration.scene.sceneMode == .screen
                    && configuration.scene.camera.mode == .clickFocus
                    && !model.inputMonitoringPermissionGranted {
                    HStack(spacing: 10) {
                        Label("Input Monitoring is required for click focus.", systemImage: "hand.raised.fill")
                            .font(.system(size: 11)).foregroundStyle(.orange)
                        Button("Open Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                }
                LabeledSlider(title: "Fallback zoom", value: $configuration.scene.camera.defaultZoom, range: configuration.scene.camera.minimumZoom ... configuration.scene.camera.maximumZoom, suffix: "×")
                if advancedSettingsEnabled {
                    LabeledSlider(title: "Minimum zoom", value: $configuration.scene.camera.minimumZoom, range: 0.5 ... configuration.scene.camera.maximumZoom, suffix: "×")
                    LabeledSlider(title: "Maximum zoom", value: $configuration.scene.camera.maximumZoom, range: configuration.scene.camera.minimumZoom ... 8, suffix: "×")
                    LabeledSlider(title: "Horizontal focus", value: $configuration.scene.camera.centerX, range: 0 ... 1, suffix: "")
                        .disabled(configuration.scene.camera.isAutomatic)
                    LabeledSlider(title: "Vertical focus", value: $configuration.scene.camera.centerY, range: 0 ... 1, suffix: "")
                        .disabled(configuration.scene.camera.isAutomatic)
                    LabeledSlider(title: "Window padding", value: $configuration.scene.camera.windowPadding, range: 0 ... 0.35, suffix: "")
                }
            }
            if advancedSettingsEnabled {
            SettingsCard(title: "Motion", subtitle: "Control how the camera follows changes in context.") {
                Picker("Animation model", selection: $configuration.scene.camera.animationModel) {
                    ForEach(CameraAnimationModel.allCases) { model in Text(model.title).tag(model) }
                }
                .frame(maxWidth: 320)
                LabeledSlider(title: "Animation duration", value: $configuration.scene.camera.animationDuration, range: 0.05 ... 3, suffix: " s")
                LabeledSlider(title: "Movement speed", value: $configuration.scene.camera.movementSpeed, range: 0.1 ... 4, suffix: "×")
                LabeledSlider(title: "Zoom speed", value: $configuration.scene.camera.zoomSpeed, range: 0.1 ... 4, suffix: "×")
                LabeledSlider(title: "Acceleration", value: $configuration.scene.camera.acceleration, range: 0.1 ... 100, suffix: "")
                LabeledSlider(title: "Deceleration", value: $configuration.scene.camera.deceleration, range: 0.1 ... 100, suffix: "")
                LabeledSlider(title: "Maximum velocity", value: $configuration.scene.camera.maximumVelocity, range: 0.1 ... 10, suffix: "")
                LabeledSlider(title: "Motion sensitivity", value: $configuration.scene.camera.motionSensitivity, range: 0.1 ... 3, suffix: "×")
                if configuration.scene.camera.animationModel == .spring || configuration.scene.camera.animationModel == .criticallyDampedSpring {
                    LabeledSlider(title: "Spring stiffness", value: $configuration.scene.camera.springStiffness, range: 1 ... 500, suffix: "")
                    if configuration.scene.camera.animationModel == .spring {
                        LabeledSlider(title: "Damping", value: $configuration.scene.camera.damping, range: 0 ... 100, suffix: "")
                        LabeledSlider(title: "Overshoot", value: $configuration.scene.camera.overshoot, range: 0 ... 0.5, suffix: "")
                    }
                }
                if configuration.scene.camera.animationModel == .custom {
                    LabeledSlider(title: "Curve control 1 X", value: $configuration.scene.camera.customCurveControl1X, range: 0 ... 1, suffix: "")
                    LabeledSlider(title: "Curve control 1 Y", value: $configuration.scene.camera.customCurveControl1Y, range: 0 ... 1, suffix: "")
                    LabeledSlider(title: "Curve control 2 X", value: $configuration.scene.camera.customCurveControl2X, range: 0 ... 1, suffix: "")
                    LabeledSlider(title: "Curve control 2 Y", value: $configuration.scene.camera.customCurveControl2Y, range: 0 ... 1, suffix: "")
                }
                if configuration.scene.camera.animationModel != .spring
                    && configuration.scene.camera.animationModel != .criticallyDampedSpring {
                    LabeledSlider(title: "Pan smoothing", value: $configuration.scene.camera.panSmoothing, range: 0 ... 0.98, suffix: "")
                    LabeledSlider(title: "Zoom smoothing", value: $configuration.scene.camera.zoomSmoothing, range: 0 ... 0.98, suffix: "")
                }
                LabeledSlider(title: "Dead zone", value: $configuration.scene.camera.deadZone, range: 0 ... 0.45, suffix: "")
                Picker("Dead zone shape", selection: $configuration.scene.camera.deadZoneShape) {
                    ForEach(DeadZoneShape.allCases) { shape in Text(shape.title).tag(shape) }
                }
                LabeledSlider(title: "Dead zone horizontal offset", value: $configuration.scene.camera.deadZoneOffsetX, range: -0.4 ... 0.4, suffix: "")
                LabeledSlider(title: "Dead zone vertical offset", value: $configuration.scene.camera.deadZoneOffsetY, range: -0.4 ... 0.4, suffix: "")
                LabeledSlider(title: "Hysteresis", value: $configuration.scene.camera.hysteresis, range: 0 ... 0.2, suffix: "")
                LabeledSlider(title: "Movement debounce", value: $configuration.scene.camera.movementDebounce, range: 0 ... 0.5, suffix: " s")
                LabeledSlider(title: "Look ahead", value: $configuration.scene.camera.lookAheadSeconds, range: 0 ... 0.5, suffix: " s")
                LabeledSlider(title: "Maximum look ahead", value: $configuration.scene.camera.lookAheadLimit, range: 0 ... 0.35, suffix: "")
                Picker("Long-distance transition", selection: $configuration.scene.camera.transitionStrategy) {
                    ForEach(CameraTransitionStrategy.allCases) { strategy in
                        Text(strategy.title).tag(strategy)
                    }
                }
                .frame(maxWidth: 300)
                if configuration.scene.camera.transitionStrategy != .smooth
                    && configuration.scene.camera.transitionStrategy != .instant {
                    LabeledSlider(title: "Transition duration", value: $configuration.scene.camera.transitionDuration, range: 0.2 ... 3, suffix: " s")
                }
                if configuration.scene.camera.transitionStrategy == .custom {
                    LabeledSlider(title: "Custom midpoint zoom", value: $configuration.scene.camera.transitionMidpointZoom, range: 0.5 ... 1, suffix: "×")
                }
            }
            SettingsCard(title: "Multi-monitor director", subtitle: "Choose a display or let the output follow your work across displays.") {
                Picker("Captured display", selection: Binding(
                    get: { model.sourceDisplayID },
                    set: { displayID in
                        guard let displayID else { return }
                        Task { await model.switchCaptureDisplay(to: displayID) }
                    }
                )) {
                    Text(model.isDisplayCaptureSource ? "Select a display" : "Choose a display source first")
                        .tag(nil as CGDirectDisplayID?)
                    ForEach(model.availableDisplays) { display in
                        Text(display.name + (display.isMain ? " · Main" : ""))
                            .tag(Optional(display.id))
                    }
                }
                .controlSize(.large)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
                .disabled(configuration.scene.capturesAllDisplays || !model.isDisplayCaptureSource || configuration.scene.sceneMode != .screen || !model.hasActiveStream || model.availableDisplays.isEmpty)
                Picker("Switching behavior", selection: Binding(
                    get: { configuration.scene.monitorSwitchingBehavior },
                    set: { configuration.scene.monitorSwitchingBehavior = $0 }
                )) {
                    ForEach(MonitorSwitchingBehavior.allCases) { behavior in
                        Text(behavior.title).tag(behavior)
                    }
                }
                .controlSize(.large)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
                .disabled(!model.isDisplayCaptureSource || configuration.scene.sceneMode != .screen)
                Text(model.monitorSwitchStatus)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            SettingsCard(title: "Application rules", subtitle: "Use a different camera behavior for applications identified by Bundle ID.") {
                HStack(spacing: 10) {
                    Picker("Application", selection: $selectedApplicationRuleBundleIdentifier) {
                        Text("Choose an application…").tag("")
                        ForEach(applicationRuleChoices) { application in
                            Text(application.applicationName).tag(application.bundleIdentifier ?? "")
                        }
                    }
                    .frame(maxWidth: 360)
                    Button("Add rule") {
                        model.addApplicationCameraRule(bundleIdentifier: selectedApplicationRuleBundleIdentifier)
                    }
                    .buttonStyle(.bordered)
                    .disabled(selectedApplicationRuleBundleIdentifier.isEmpty || configuration.scene.applicationRules.contains(where: {
                        $0.bundleIdentifier == selectedApplicationRuleBundleIdentifier
                    }))
                }
                if configuration.scene.applicationRules.isEmpty {
                    Text("Rules override the active profile only for the matching application. Unset values inherit the global camera settings.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    ForEach(configuration.scene.applicationRules) { rule in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Toggle(isOn: applicationRuleBinding(rule.id, keyPath: \.isEnabled, fallback: true)) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(rule.applicationName).font(.system(size: 12, weight: .medium))
                                        Text(rule.bundleIdentifier).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Picker("Camera behavior", selection: applicationRuleBinding(rule.id, keyPath: \.mode, fallback: .inherit)) {
                                    ForEach(ApplicationCameraRuleMode.allCases) { mode in
                                        Text(mode.title).tag(mode)
                                    }
                                }
                                .frame(maxWidth: 210)
                                Button(role: .destructive) {
                                    configuration.scene.applicationRules.removeAll { $0.id == rule.id }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("Remove application rule")
                            }
                            Toggle("Override maximum zoom", isOn: Binding(
                                get: { rule.maximumZoom != nil },
                                set: { enabled in
                                    updateApplicationRule(rule.id) { $0.maximumZoom = enabled ? configuration.scene.camera.maximumZoom : nil }
                                }
                            ))
                            .font(.system(size: 11))
                            if rule.maximumZoom != nil {
                                LabeledSlider(title: "Maximum zoom", value: Binding(
                                    get: { rule.maximumZoom ?? configuration.scene.camera.maximumZoom },
                                    set: { value in updateApplicationRule(rule.id) { $0.maximumZoom = value } }
                                ), range: configuration.scene.camera.minimumZoom ... 8, suffix: "×")
                            }
                            Toggle("Override fallback zoom", isOn: Binding(
                                get: { rule.defaultZoom != nil },
                                set: { enabled in
                                    updateApplicationRule(rule.id) { $0.defaultZoom = enabled ? configuration.scene.camera.defaultZoom : nil }
                                }
                            ))
                            .font(.system(size: 11))
                            if rule.defaultZoom != nil {
                                LabeledSlider(title: "Fallback zoom", value: Binding(
                                    get: { rule.defaultZoom ?? configuration.scene.camera.defaultZoom },
                                    set: { value in updateApplicationRule(rule.id) { $0.defaultZoom = value } }
                                ), range: configuration.scene.camera.minimumZoom ... (rule.maximumZoom ?? configuration.scene.camera.maximumZoom), suffix: "×")
                            }
                            Toggle("Override window padding", isOn: Binding(
                                get: { rule.windowPadding != nil },
                                set: { enabled in
                                    updateApplicationRule(rule.id) { $0.windowPadding = enabled ? configuration.scene.camera.windowPadding : nil }
                                }
                            ))
                            .font(.system(size: 11))
                            if rule.windowPadding != nil {
                                LabeledSlider(title: "Window padding", value: Binding(
                                    get: { rule.windowPadding ?? configuration.scene.camera.windowPadding },
                                    set: { value in updateApplicationRule(rule.id) { $0.windowPadding = value } }
                                ), range: 0 ... 0.5, suffix: "")
                            }
                            Divider().opacity(0.5)
                        }
                    }
                }
            }
            }
        }
    }

    private var applicationRuleChoices: [WindowDescriptor] {
        var seen = Set<String>()
        return model.availableWindows.filter { window in
            guard let bundleIdentifier = window.bundleIdentifier,
                  bundleIdentifier != Bundle.main.bundleIdentifier else { return false }
            return seen.insert(bundleIdentifier).inserted
        }
    }

    private func applicationRuleBinding<Value>(
        _ id: UUID,
        keyPath: WritableKeyPath<ApplicationCameraRule, Value>,
        fallback: Value
    ) -> Binding<Value> {
        Binding(
            get: { configuration.scene.applicationRules.first(where: { $0.id == id })?[keyPath: keyPath] ?? fallback },
            set: { value in updateApplicationRule(id) { $0[keyPath: keyPath] = value } }
        )
    }

    private func updateApplicationRule(_ id: UUID, mutate: (inout ApplicationCameraRule) -> Void) {
        var rules = configuration.scene.applicationRules
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return }
        mutate(&rules[index])
        configuration.scene.applicationRules = rules
    }

    private var appearanceControls: some View {
        VStack(spacing: 14) {
            SettingsCard(title: "Background", subtitle: "The background fills empty space around the composed scene.") {
                HStack(spacing: 10) {
                    Button {
                        chooseBackgroundImage()
                    } label: {
                        Label("Choose photo, GIF, or video…", systemImage: "photo.on.rectangle.angled")
                    }
                    .buttonStyle(.bordered)
                    if configuration.scene.backgroundImageBookmark != nil {
                        Label("Custom background", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.labGreen)
                        Button("Remove") {
                            configuration.scene.backgroundImageBookmark = nil
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Button {
                    configuration.scene.backgroundImageBookmark = nil
                    configuration.scene.backgroundColor = RGBAColor(
                        red: 0.055, green: 0.13, blue: 0.42, alpha: 1
                    )
                    configuration.scene.backgroundGradient = .screenMotion
                } label: {
                    Label("Restore Screen Motion background", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.bordered)
                Toggle("Gradient background", isOn: Binding(
                    get: { configuration.scene.backgroundGradient != nil },
                    set: { enabled in
                        configuration.scene.backgroundGradient = enabled ? .screenMotion : nil
                    }
                ))
                HStack(spacing: 10) {
                    backgroundSwatch("Graphite", color: .graphite)
                    backgroundSwatch("Ink", color: RGBAColor(red: 0.018, green: 0.023, blue: 0.04, alpha: 1))
                    backgroundSwatch("Slate", color: RGBAColor(red: 0.16, green: 0.19, blue: 0.24, alpha: 1))
                    backgroundSwatch("Warm", color: RGBAColor(red: 0.25, green: 0.19, blue: 0.16, alpha: 1))
                }
                if configuration.scene.backgroundGradient != nil {
                    Toggle("Animate blue, violet, and lilac background", isOn: Binding(
                        get: { configuration.scene.backgroundGradient?.animationEnabled ?? true },
                        set: { enabled in
                            guard var gradient = configuration.scene.backgroundGradient else { return }
                            gradient.animationEnabled = enabled
                            configuration.scene.backgroundGradient = gradient
                        }
                    ))
                    .toggleStyle(.switch)
                    LabeledSlider(title: "Gradient angle", value: Binding(
                        get: { configuration.scene.backgroundGradient?.angleDegrees ?? 135 },
                        set: { angle in
                            guard var gradient = configuration.scene.backgroundGradient else { return }
                            gradient.angleDegrees = angle
                            configuration.scene.backgroundGradient = gradient
                        }
                    ), range: 0 ... 360, suffix: "°")
                    HStack(spacing: 10) {
                        backgroundGradientSwatch("Ink", color: RGBAColor(red: 0.018, green: 0.023, blue: 0.04, alpha: 1))
                        backgroundGradientSwatch("Slate", color: RGBAColor(red: 0.16, green: 0.19, blue: 0.24, alpha: 1))
                        backgroundGradientSwatch("Violet", color: RGBAColor(red: 0.20, green: 0.11, blue: 0.36, alpha: 1))
                        backgroundGradientSwatch("Warm", color: RGBAColor(red: 0.25, green: 0.19, blue: 0.16, alpha: 1))
                    }
                }
                if configuration.scene.sceneMode == .selectedWindowOnBackground {
                    LabeledSlider(title: "Window scale", value: Binding(
                        get: { configuration.scene.windowCompositionScale },
                        set: { configuration.scene.windowCompositionScale = $0 }
                    ), range: 0.25 ... 1, suffix: "×")
                    LabeledSlider(title: "Horizontal placement", value: Binding(
                        get: { configuration.scene.windowCompositionPositionX },
                        set: { configuration.scene.windowCompositionPositionX = $0 }
                    ), range: 0 ... 1, suffix: "%", multiplier: 100)
                    LabeledSlider(title: "Vertical placement", value: Binding(
                        get: { configuration.scene.windowCompositionPositionY },
                        set: { configuration.scene.windowCompositionPositionY = $0 }
                    ), range: 0 ... 1, suffix: "%", multiplier: 100)
                    LabeledSlider(title: "Window margin", value: Binding(
                        get: { configuration.scene.windowCompositionPadding },
                        set: { configuration.scene.windowCompositionPadding = $0 }
                    ), range: 0 ... 0.4, suffix: "%", multiplier: 100)
                    LabeledSlider(title: "Window opacity", value: Binding(
                        get: { configuration.scene.windowOpacity },
                        set: { configuration.scene.windowOpacity = $0 }
                    ), range: 0 ... 1, suffix: "%", multiplier: 100)
                }
                if configuration.scene.sceneMode == .screen {
                    Toggle("Highlight active window", isOn: Binding(
                        get: { configuration.scene.highlightsActiveWindow },
                        set: { configuration.scene.highlightsActiveWindow = $0 }
                    ))
                }
                LabeledSlider(title: "Window corner radius", value: $configuration.scene.windowCornerRadius, range: 0 ... 48, suffix: " px")
                LabeledSlider(title: "Window shadow", value: $configuration.scene.windowShadowRadius, range: 0 ... 64, suffix: " px")
                LabeledSlider(title: "Border", value: $configuration.scene.windowBorderWidth, range: 0 ... 8, suffix: " px")
            }
            SettingsCard(title: "Output frame corners", subtitle: "Round all four corners of the final output. The area outside the frame is black in preview, recordings and OBS.") {
                Toggle("Round output corners", isOn: Binding(
                    get: { configuration.scene.frameCornerRadius > 0 },
                    set: { configuration.scene.frameCornerRadius = $0 ? 28 : 0 }
                ))
                .toggleStyle(.switch)
                if configuration.scene.frameCornerRadius > 0 {
                    LabeledSlider(title: "Corner radius", value: Binding(
                        get: { configuration.scene.frameCornerRadius },
                        set: { configuration.scene.frameCornerRadius = $0 }
                    ), range: 4 ... 120, suffix: " px")
                }
            }
            SettingsCard(title: "Cursor", subtitle: "Choose native capture or a GPU rendered virtual cursor, then tune motion and click effects.") {
                Picker("Display mode", selection: cursorBinding(\.mode)) {
                    ForEach(CursorDisplayMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                if cursorSettings.mode == .custom {
                    Picker("Style", selection: cursorBinding(\.style)) {
                        ForEach(CustomCursorStyle.allCases) { style in Text(style.title).tag(style) }
                    }
                    if cursorSettings.style == .image {
                        Button(cursorSettings.imageBookmark == nil ? "Choose cursor image…" : "Replace cursor image…") {
                            chooseCursorImage()
                        }
                        if cursorSettings.imageBookmark != nil {
                            Button("Clear cursor image", role: .destructive) {
                                var settings = configuration.scene.cursor
                                settings.imageBookmark = nil
                                configuration.scene.cursorConfiguration = settings
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                if cursorSettings.mode == .custom || cursorSettings.mode == .smooth {
                    LabeledSlider(title: "Size", value: cursorBinding(\.size), range: 0.5 ... 3, suffix: "×")
                    LabeledSlider(title: "Smoothing", value: cursorBinding(\.smoothing), range: 0 ... 0.97, suffix: "")
                    LabeledSlider(title: "Responsiveness", value: cursorBinding(\.responsiveness), range: 0.05 ... 1, suffix: "")
                    ColorPicker("Cursor color", selection: cursorColorBinding(\.color))
                    Toggle("Cursor shadow", isOn: cursorBinding(\.shadowEnabled))
                    Toggle("Cursor highlight", isOn: cursorBinding(\.highlightEnabled))
                }
                Divider()
                Text("CLICK EFFECTS")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Toggle("Click ring", isOn: cursorBinding(\.clickRingEnabled))
                Toggle("Ripple effect", isOn: cursorBinding(\.rippleEnabled))
                Toggle("Scale virtual cursor on click", isOn: cursorBinding(\.scaleOnClickEnabled))
                Toggle("Click highlight", isOn: cursorBinding(\.clickHighlightEnabled))
                Toggle("Emphasize double click", isOn: cursorBinding(\.doubleClickEnabled))
                Toggle("Emphasize right click", isOn: cursorBinding(\.rightClickEnabled))
                LabeledSlider(title: "Effect duration", value: cursorBinding(\.clickDuration), range: 0.15 ... 2, suffix: " s")
                LabeledSlider(title: "Effect radius", value: cursorBinding(\.clickRadius), range: 12 ... 120, suffix: " px")
                ColorPicker("Effect color", selection: cursorColorBinding(\.clickColor))
                if !model.clickMonitoringActive {
                    if model.inputMonitoringPermissionGranted {
                        Label(
                            model.isCapturing
                                ? "Input Monitoring is allowed, but macOS did not start the click listener."
                                : "Input Monitoring is allowed. Click monitoring starts only while capture is active.",
                            systemImage: model.isCapturing ? "exclamationmark.triangle" : "checkmark.circle"
                        )
                            .font(.system(size: 11))
                            .foregroundStyle(model.isCapturing ? Color.labOrange : Color.labGreen)
                    } else if cursorSettings.hasClickEffect {
                        Button("Enable click effects…") { model.requestClickEffectsPermission() }
                            .buttonStyle(.bordered)
                        Text("macOS will ask for Input Monitoring so the app can detect mouse clicks. Click positions stay local and are never logged.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Enable at least one click effect above to request Input Monitoring.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Label("Click listener active", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.labGreen)
                }
            }
        }
    }

    private var outputControls: some View {
        VStack(spacing: 14) {
            SettingsCard(title: "Live output", subtitle: "Publish the processed GPU frame to other local Syphon compatible apps.") {
                Toggle("Publish to Syphon", isOn: Binding(
                    get: { model.isSyphonPublishingRequested },
                    set: { model.setSyphonPublishing($0) }
                ))
                .toggleStyle(.switch)
                Toggle("Start publishing when Screen Motion Lab opens", isOn: Binding(
                    get: { model.automaticallyPublishSyphon },
                    set: { model.setAutomaticallyPublishSyphon($0) }
                ))
                .toggleStyle(.checkbox)
                if model.isSyphonRecoveryInProgress {
                    Label("Recovering Syphon output…", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                        .font(.system(size: 11)).foregroundStyle(Color.labOrange)
                } else if model.isSyphonPublishingRequested && !model.isSyphonPublishing {
                    HStack {
                        Label("Syphon did not start.", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11)).foregroundStyle(Color.labOrange)
                        Spacer()
                        Button("Retry") { model.restartSyphonPublishing() }
                            .buttonStyle(.bordered)
                    }
                }
                if model.isSyphonPublishing {
                    Label(
                        model.syphonClientConnected ? "An application is connected to the Syphon server." : "Server is active and waiting for a Syphon client.",
                        systemImage: model.syphonClientConnected ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right"
                    )
                        .font(.system(size: 12))
                        .foregroundStyle(model.syphonClientConnected ? Color.labGreen : Color.secondary)
                    Text("In OBS, add a Syphon Client source and choose Screen Motion Lab.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            SettingsCard(title: "Audio to OBS", subtitle: "Syphon carries video; computer sound reaches OBS through a separate local audio input.") {
                Toggle("Send computer audio to OBS", isOn: Binding(
                    get: { model.outputsSystemAudioToOBS },
                    set: { model.setOBSSystemAudioOutputEnabled($0) }
                ))
                .toggleStyle(.checkbox)
                Text(model.outputsSystemAudioToOBS
                     ? (obsClient.isConnected ? obsSystemAudioBridge.status : "Audio is enabled. Connect OBS WebSocket to attach it to the selected scene.")
                     : "Audio output is off. The Audio section is unavailable.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            SettingsCard(title: "Video output", subtitle: "Capture resolution and cadence update while streaming.") {
                HStack(spacing: 8) {
                    outputPreset("720p", width: 1280, height: 720)
                    outputPreset("1080p", width: 1920, height: 1080)
                    outputPreset("1440p", width: 2560, height: 1440)
                    outputPreset("4K", width: 3840, height: 2160)
                }
                Picker("Frame rate", selection: $configuration.scene.outputFramesPerSecond) {
                    ForEach([24, 25, 30, 50, 60, 120], id: \.self) { fps in Text("\(fps) FPS").tag(fps) }
                }
                .frame(maxWidth: 220)
                Picker("Recording codec", selection: $configuration.scene.outputCodec) {
                    ForEach(OutputVideoCodec.allCases) { codec in
                        Text(codec.title).tag(codec)
                            .disabled(configuration.scene.activeOutputColorSpace.isHDR && codec != .hevc)
                    }
                }
                .frame(maxWidth: 220)
                Picker("Color space", selection: Binding(
                    get: { configuration.scene.activeOutputColorSpace },
                    set: { colorSpace in
                        configuration.scene.outputColorSpace = colorSpace.rawValue
                        if colorSpace.isHDR { configuration.scene.outputCodec = .hevc }
                    }
                )) {
                    ForEach(OutputColorSpace.allCases) { colorSpace in
                        Text(colorSpace.title).tag(colorSpace)
                    }
                }
                .frame(maxWidth: 260)
                if configuration.scene.activeOutputColorSpace.isHDR {
                    Text("Capture and preview use Display P3 with PQ transfer. Recordings use HEVC Main 10 with P3-D65 primaries and PQ transfer; the virtual camera and Syphon convert to SDR for broad compatibility.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                } else if configuration.scene.activeOutputColorSpace == .displayP3 {
                    Text("Display P3 is preserved in recordings and preview. Syphon converts the frame to sRGB because its shared surface uses 8-bit BGRA.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Toggle("Include system audio in recordings", isOn: $configuration.scene.capturesSystemAudio)
                Toggle("Include microphone in recordings", isOn: $configuration.scene.capturesMicrophone)
                if configuration.scene.capturesMicrophone {
                    HStack(spacing: 10) {
                        Picker("Microphone", selection: $configuration.scene.microphoneDeviceID) {
                            Text("System default").tag(nil as String?)
                            ForEach(model.availableMicrophones) { microphone in
                                Text(microphone.name).tag(Optional(microphone.id))
                            }
                        }
                        .frame(maxWidth: 360)
                        Button {
                            model.refreshAudioInputs()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .help("Refresh audio input devices")
                    }
                    Text("Microphone audio is written as a separate synchronized track.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                if let audioRouteStatus = model.audioRouteStatus {
                    Label(audioRouteStatus, systemImage: "waveform")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.labOrange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(model.isRecording)
            SettingsCard(title: "Destinations", subtitle: "The same rendered frame feeds each enabled destination.") {
                HStack {
                    Label(model.isRecording ? "Recording video" : "Record processed output", systemImage: "record.circle")
                    Spacer()
                    if model.isRecording {
                        Button("Stop recording") { Task { await model.stopRecording() } }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.labRed)
                    } else {
                        Button("Start recording…") { model.startRecording() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.labBlue)
                            .disabled(!model.isCapturing)
                    }
                }
                LabeledContent("Recorder", value: model.recordingStatus.title)
                if let url = model.lastRecordingURL {
                    Label(url.lastPathComponent, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12)).foregroundStyle(Color.labGreen)
                }
                Text("Recording consumes the same composited GPU frames shown in the preview.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private func audioControls(compact: Bool) -> some View {
        let statusLayout = compact
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout())
        let actionsLayout = compact
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 8))

        return VStack(spacing: 14) {
            if !model.outputsSystemAudioToOBS {
                Label("Turn on computer audio in Output to use the OBS audio controls.", systemImage: "speaker.slash")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else if model.isCaptureOutputStopped {
                Label("Start capture to resume broadcast audio.", systemImage: "speaker.slash")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            SettingsCard(title: "Computer audio", subtitle: "System and application playback is mixed into a separate OBS audio input next to the Syphon video source.") {
                statusLayout {
                    Label(
                        obsSystemAudioBridge.isActive
                            ? (obsClient.isConnected ? "Managed OBS audio is ready" : "Local audio device is ready")
                            : "Local audio device is stopped",
                        systemImage: obsSystemAudioBridge.isActive ? "waveform.circle.fill" : "waveform.circle"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(obsSystemAudioBridge.isActive ? Color.labGreen : Color.secondary)
                    if !compact { Spacer(minLength: 8) }
                    actionsLayout {
                        HStack {
                            Button(obsSystemAudioBridge.isActive ? "Repair audio" : "Start audio device") {
                                Task { await model.configureSystemAudioForOBS(rebuildRoute: true) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.isCaptureOutputStopped)
                            if !obsSystemAudioBridge.isActive && !model.isCaptureOutputStopped {
                                Button("Restart after granting access") { model.restartApplicationToApplyPermission() }
                                    .buttonStyle(.bordered)
                            }
                        }
                        HStack {
                            Button(obsSystemAudioBridge.isMuted ? "Unmute app audio" : "Mute app audio",
                                   systemImage: obsSystemAudioBridge.isMuted ? "speaker.slash" : "speaker.wave.2") {
                                model.performShortcut(.toggleBroadcastSystemAudioMute)
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.isCaptureOutputStopped)
                            Button("Connection settings") { selection = .integrations }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                Text(obsSystemAudioBridge.status)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                if let error = obsClient.lastError, !obsClient.isConnected {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.labOrange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !obsClient.isConnected {
                    Text("Without WebSocket: in OBS add Audio Input Capture, choose \(obsSystemAudioBridge.publishedDeviceName), and adjust its mixer fader there. Syphon carries video only.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(obsClient.isPreparingLocalOBS ? "Setting up OBS…" : "Enable full OBS controls from this app") {
                        showEnableLocalOBSConfirmation = true
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(obsClient.isPreparingLocalOBS)
                    if let message = obsClient.localOBSSetupMessage {
                        Text(message).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Divider()
                HStack(spacing: 14) {
                    Text("Output volume")
                        .font(.system(size: 12, weight: .medium))
                    Slider(value: Binding(
                        get: { Double(model.obsSystemAudioVolumePercent) },
                        set: { model.setOBSSystemAudioVolumePercent(Int($0.rounded())) }
                    ), in: 0...200, step: 1)
                    Text("\(model.obsSystemAudioVolumePercent)%")
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 48, alignment: .trailing)
                    Button("Reset") { model.setOBSSystemAudioVolumePercent(100) }
                        .buttonStyle(.bordered)
                }
                .disabled(!obsClient.isConnected)
                .opacity(obsClient.isConnected ? 1 : 0.42)
                Text(obsClient.isConnected
                     ? "Changes the Screen Motion Lab System Audio source in OBS, without changing Mac speaker volume."
                     : "In direct mode, use the OBS mixer to change the broadcast volume.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                obsAudioLevelMeter(
                    obsSystemAudioBridge.systemAudioLevelDB,
                    connected: obsSystemAudioBridge.isActive
                )
                if obsClient.isConnected {
                    obsAudioLevelMeter(obsClient.systemAudioLevelDB, connected: obsSystemAudioBridge.isActive, title: "OBS")
                }
            }
            .disabled(!model.outputsSystemAudioToOBS)
            .opacity(model.outputsSystemAudioToOBS ? 1 : 0.55)
            SettingsCard(title: "Microphone", subtitle: "Choose an input for OBS and local monitoring.") {
                Picker("Microphone input", selection: $configuration.scene.microphoneDeviceID) {
                    Text("System default").tag(String?.none)
                    ForEach(model.availableMicrophones) { microphone in
                        Text(microphone.name).tag(Optional(microphone.id))
                    }
                    if let id = configuration.scene.microphoneDeviceID,
                       !model.availableMicrophones.contains(where: { $0.id == id }) {
                        Text("Previously selected microphone is unavailable").tag(Optional(id))
                    }
                }
                .frame(maxWidth: 340)

                VStack(alignment: .leading, spacing: 10) {
                    Button(obsClient.microphoneIsMuted == true ? "Unmute broadcast microphone" : "Mute broadcast microphone",
                           systemImage: obsClient.microphoneIsMuted == true ? "mic.slash" : "mic") {
                        model.performShortcut(.toggleBroadcastMicrophoneMute)
                    }
                    .disabled(!model.canMuteBroadcastMicrophone || obsClient.isChangingMicrophoneMute)
                    Toggle("Add microphone automatically to OBS", isOn: Binding(
                        get: { obsSystemAudioBridge.includesMicrophone },
                        set: { enabled in Task { await model.setOBSIncludesMicrophone(enabled) } }
                    ))
                    .toggleStyle(.switch)
                    .disabled(!obsClient.isConnected)
                    Picker("Broadcast channels", selection: Binding(
                        get: { model.obsMicrophoneChannelMode },
                        set: { model.setOBSMicrophoneChannelMode($0) }
                    )) {
                        ForEach(OBSMicrophoneChannelMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .frame(maxWidth: 340)
                    .disabled(!obsSystemAudioBridge.includesMicrophone || !obsClient.isConnected)
                    .opacity(obsSystemAudioBridge.includesMicrophone && obsClient.isConnected ? 1 : 0.42)
                    Text("Use Mono to send the microphone to both left and right in OBS.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        Text("Microphone volume")
                            .font(.system(size: 12, weight: .medium))
                        Slider(value: Binding(
                            get: { Double(model.obsMicrophoneVolumePercent) },
                            set: { model.setOBSMicrophoneVolumePercent(Int($0.rounded())) }
                        ), in: 0...200, step: 1)
                        Text("\(model.obsMicrophoneVolumePercent)%")
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 48, alignment: .trailing)
                        Button("Reset") { model.setOBSMicrophoneVolumePercent(100) }
                            .buttonStyle(.bordered)
                    }
                    .disabled(!obsSystemAudioBridge.includesMicrophone || !obsClient.isConnected)
                    .opacity(obsSystemAudioBridge.includesMicrophone && obsClient.isConnected ? 1 : 0.42)
                    obsAudioLevelMeter(obsClient.microphoneIsMuted == true ? -60 : obsClient.microphoneLevelDB, connected: obsClient.isConnected && obsSystemAudioBridge.isActive && obsSystemAudioBridge.includesMicrophone)
                    Text(obsClient.isConnected
                         ? "The microphone is a separate OBS source. macOS may request microphone access."
                         : "In direct mode, add your microphone as another Audio Input Capture in OBS. To fix sound in one ear, use OBS Audio Mixer → Advanced Audio Properties → Downmix to Mono. Its volume is adjusted in OBS.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .disabled(!model.outputsSystemAudioToOBS)
                .opacity(model.outputsSystemAudioToOBS ? 1 : 0.55)

                Divider()
                Text("Local monitoring").font(.system(size: 13, weight: .semibold))
                MicrophoneMonitorControls(model: model, monitor: model.microphoneMonitor, configuration: configuration)
            }
        }
    }

    private var webcamControls: some View {
        let layers = configuration.scene.additionalCameras
        let selectedLayer = layers.first { $0.id == selectedCameraLayerID }
        let selectedLayout = selectedLayer.map { cameraLayoutBinding($0.id) } ?? $configuration.scene.webcam
        let outputAspect = CGFloat(configuration.scene.outputWidth) / CGFloat(max(configuration.scene.outputHeight, 1))
        return VStack(spacing: 14) {
            SettingsCard(title: "Camera sources", subtitle: "Add local cameras, virtual cameras or separate regions of an app window.") {
                HStack {
                    Menu("Add source") {
                        Section("Camera devices") {
                            ForEach(availableCameraDevices, id: \.uniqueID) { device in
                                Button(device.localizedName) {
                                    addCameraLayer(source: .device(device.uniqueID), name: device.localizedName)
                                }
                            }
                            if availableCameraDevices.isEmpty { Text("No cameras found") }
                        }
                        Section("App window") {
                            cameraWindowChoices { window, source in
                                addCameraLayer(source: .window(source), name: window.applicationName)
                            }
                        }
                    }
                    .disabled(layers.count >= CameraOverlayLayer.maximumCount)
                    Button("Refresh sources") { Task { await refreshCameraSourceList() } }
                    if !model.fullScreenRecordingPermissionGranted {
                        Button("Allow window capture") {
                            model.requestScreenCapturePermission()
                            Task { await refreshCameraSourceList() }
                        }
                    }
                }
                Text("For OBS Virtual Camera, start it in OBS and refresh the device list here.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                cameraSourceRow(number: 1, name: "Main camera", id: nil, enabled: $configuration.scene.webcam.enabled)
                ForEach(Array(layers.enumerated()), id: \.element.id) { index, layer in
                    let binding = cameraLayoutBinding(layer.id)
                    cameraSourceRow(number: index + 2, name: layer.name, id: layer.id, enabled: binding.enabled)
                }
            }

            CameraSourcePreview(sources: model.liveOverlaySources, source: selectedLayer?.source) { image, status in
                let cameraCovered = model.activePrivacyCovers.contains(.cameras)
                let previewImage = cameraCovered ? nil : image
                SettingsCard(title: selectedLayer == nil ? "Main camera" : "Selected source",
                             subtitle: "Drag the white edges to crop. Drag inside the box to move it.") {
                    cameraSourceDetails(selectedLayer)
                    if selectedLayout.wrappedValue.enabled || (selectedLayer == nil && configuration.scene.webcamOnly) {
                        if cameraCovered {
                            Text("Camera cover is active.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        } else {
                            WebcamCropEditor(image: previewImage, webcam: selectedLayout, centerCropFocus: selectedLayer != nil)
                                .id(selectedLayer?.id)
                            if image == nil {
                                Text(status ?? "Waiting for a frame from this source.")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    cameraCropControls(selectedLayout, isMain: selectedLayer == nil)
                }
                SettingsCard(title: "Placement and shape", subtitle: "Drag a numbered layer to position it. The numbers are shown only in this editor.") {
                    Picker("Shape", selection: selectedLayout.shape) {
                        ForEach(WebcamShape.allCases) { shape in Text(shape.title).tag(shape) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Preview size", selection: $webcamPlacementShowsMinimum) {
                        Text("Maximum").tag(false)
                        Text("Minimum").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 270)
                    cameraPlacementCanvas(outputAspect: outputAspect, image: previewImage)
                    cameraSizeControls(selectedLayout, outputAspect: outputAspect)
                }
            }
        }
        .task { await refreshCameraSourceList() }
    }

    private func refreshCameraSourceList() async {
        availableCameraDevices = LiveOverlaySources.cameras
        await model.refreshCameraSources()
    }

    private func cameraWindowChoices(_ choose: @escaping (WindowDescriptor, CameraWindowSource) -> Void) -> some View {
        let blocked = Set(model.alwaysBlurredApplications.map(\.bundleIdentifier))
        let privateIDs = Set(configuration.scene.trackedWindows.filter(\.isPrivate).map(\.id))
        let windows = model.availableWindows.filter {
            guard let source = $0.cameraSource else { return false }
            return source.bundleIdentifier != Bundle.main.bundleIdentifier
                && !blocked.contains(source.bundleIdentifier) && !privateIDs.contains(source.windowID)
        }
        return Group {
            if windows.isEmpty { Text("Open a window and refresh sources") }
            ForEach(windows) { window in
                if let source = window.cameraSource {
                    Button("\(window.applicationName) — \(window.title)") { choose(window, source) }
                }
            }
        }
    }

    private func cameraSourceRow(number: Int, name: String, id: UUID?, enabled: Binding<Bool>) -> some View {
        HStack {
            Button { selectedCameraLayerID = id } label: {
                HStack(spacing: 8) {
                    Text("\(number)").monospacedDigit().fontWeight(.semibold)
                        .frame(width: 24, height: 24)
                        .background(cameraLayerColor(number).opacity(0.24), in: Circle())
                    Text(name.isEmpty ? "Camera \(number)" : name).lineLimit(1)
                    Spacer()
                }
                .padding(6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(selectedCameraLayerID == id ? Color.labBlue.opacity(0.12) : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
            Toggle("Show \(name)", isOn: enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(id == nil && configuration.scene.webcamOnly)
        }
    }

    @ViewBuilder
    private func cameraSourceDetails(_ layer: CameraOverlayLayer?) -> some View {
        if let layer {
            HStack {
                TextField("Layer name", text: Binding(
                    get: { configuration.scene.additionalCameras.first { $0.id == layer.id }?.name ?? layer.name },
                    set: { name in
                        if let index = configuration.scene.additionalCameras.firstIndex(where: { $0.id == layer.id }) {
                            configuration.scene.additionalCameras[index].name = name
                        }
                    }
                ))
                Button("Remove", role: .destructive) {
                    configuration.scene.additionalCameras.removeAll { $0.id == layer.id }
                    selectedCameraLayerID = nil
                }
            }
            if case .window(let window) = layer.source {
                let count = configuration.scene.additionalCameras.filter { $0.source == layer.source }.count
                Text("\(count) regions share this window capture.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                HStack {
                    Button("Add region from this window") {
                        addCameraLayer(source: layer.source, name: layer.name)
                    }
                    .disabled(configuration.scene.additionalCameras.count >= CameraOverlayLayer.maximumCount)
                    Menu("Reconnect window") {
                        cameraWindowChoices { _, replacement in
                            var layers = configuration.scene.additionalCameras
                            for index in layers.indices where layers[index].source == .window(window) {
                                layers[index].source = .window(replacement)
                            }
                            configuration.scene.additionalCameras = layers
                            Task { await model.refreshCameraSources() }
                        }
                    }
                }
            }
        } else {
            Picker("Camera device", selection: Binding(
                get: { configuration.scene.webcam.deviceID ?? "" },
                set: { configuration.scene.webcam.deviceID = $0.isEmpty ? nil : $0 }
            )) {
                Text("System default").tag("")
                if let saved = configuration.scene.webcam.deviceID,
                   !availableCameraDevices.contains(where: { $0.uniqueID == saved }) {
                    Text("Unavailable camera").tag(saved)
                }
                ForEach(availableCameraDevices, id: \.uniqueID) { device in
                    Text(device.localizedName).tag(device.uniqueID)
                }
            }.frame(maxWidth: 430)
            Text("In Webcam Only mode, the main camera fills the frame and the additional layers stay on top.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func cameraCropControls(_ layout: Binding<WebcamConfiguration>, isMain: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Show portrait guide in the editor", isOn: layout.faceGuideEnabled)
            Toggle("Blur this layer", isOn: layout.isBlurred)
            HStack {
                Text("Zoom")
                Slider(value: Binding(get: { Double(layout.wrappedValue.zoom) },
                                      set: { layout.wrappedValue.zoom = Float($0) }), in: 1...4, step: 0.1)
                Text(String(format: "%.1f×", layout.wrappedValue.zoom)).monospacedDigit()
                Button("Reset crop") {
                    var value = layout.wrappedValue
                    value.cropLeft = 0; value.cropRight = 0; value.cropTop = 0; value.cropBottom = 0
                    if !isMain { value.focusX = 0.5; value.focusY = 0.5 }
                    layout.wrappedValue = value
                }
            }
        }
        .disabled(isMain && configuration.scene.webcamOnly)
    }

    private func cameraSizeControls(_ layout: Binding<WebcamConfiguration>, outputAspect: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Adapt this layer to the available space", isOn: layout.adaptsSize)
            HStack {
                Text("Minimum width")
                Slider(value: Binding(get: { Double(layout.wrappedValue.minimumWidth) },
                                      set: { layout.wrappedValue.minimumWidth = Float($0) }),
                       in: 0.05...max(0.08, Double(layout.wrappedValue.maximumWidth)), step: 0.01)
                Text("\(Int(layout.wrappedValue.minimumWidth * 100))%").monospacedDigit()
            }
            HStack {
                Text("Maximum width")
                Slider(value: Binding(get: { Double(layout.wrappedValue.maximumWidth) },
                                      set: { layout.wrappedValue.maximumWidth = Float($0) }),
                       in: 0.08...max(0.081, min(0.6, 0.82 / outputAspect)), step: 0.01)
                Text("\(Int(layout.wrappedValue.maximumWidth * 100))%").monospacedDigit()
            }
        }
    }

    private func cameraPlacementCanvas(outputAspect: CGFloat, image: CGImage?) -> some View {
        let layers = configuration.scene.additionalCameras
        let snapshot = model.liveOverlaySources.snapshot()
        return GeometryReader { geometry in
            ZStack {
                Rectangle().fill(Color.labControlSurface)
                CompositionGuides()
                cameraPlacementTile(layout: $configuration.scene.webcam, sourceFrame: snapshot.camera,
                                    number: 1, id: nil, image: image, canvasSize: geometry.size, outputAspect: outputAspect)
                ForEach(Array(layers.enumerated()), id: \.element.id) { index, layer in
                    cameraPlacementTile(layout: cameraLayoutBinding(layer.id), sourceFrame: snapshot.cameraFrames[layer.source],
                                        number: index + 2, id: layer.id, image: image, canvasSize: geometry.size, outputAspect: outputAspect)
                }
            }
            .coordinateSpace(name: "camera-placement")
            .clipped()
        }
        .aspectRatio(outputAspect, contentMode: .fit)
        .frame(maxWidth: 550, alignment: .leading)
        .accessibilityLabel("Placement canvas for all camera layers")
    }

    private func cameraPlacementTile(layout: Binding<WebcamConfiguration>, sourceFrame: CVPixelBuffer?,
                                     number: Int, id: UUID?, image: CGImage?, canvasSize: CGSize,
                                     outputAspect: CGFloat) -> some View {
        let selected = selectedCameraLayerID == id
        return CameraPlacementTile(layout: layout, canvasSize: canvasSize, outputAspect: outputAspect,
            sourceAspect: cameraFrameAspect(sourceFrame), image: selected ? image : nil,
            number: number, color: cameraLayerColor(number), isSelected: selected,
            showsMinimum: webcamPlacementShowsMinimum,
            blurStrength: layout.wrappedValue.isBlurred ? configuration.scene.webcamBlurStrength : 0
        ) { selectedCameraLayerID = id }
            .zIndex(selected ? 1 : 0)
    }

    private func cameraLayerColor(_ number: Int) -> Color {
        let colors: [Color] = [.blue, .mint, .orange, .pink, .purple, .teal, .indigo, .green]
        return colors[(number - 1) % colors.count]
    }

    private func cameraLayoutBinding(_ id: UUID) -> Binding<WebcamConfiguration> {
        Binding(get: { configuration.scene.additionalCameras.first { $0.id == id }?.layout ?? WebcamConfiguration() },
                set: { layout in
                    if let index = configuration.scene.additionalCameras.firstIndex(where: { $0.id == id }) {
                        configuration.scene.additionalCameras[index].layout = layout
                    }
                })
    }

    private func addCameraLayer(source: CameraOverlaySource, name: String) {
        let layers = configuration.scene.additionalCameras
        guard layers.count < CameraOverlayLayer.maximumCount else { return }
        let matching = layers.filter { $0.source == source }.count
        var layout = WebcamConfiguration()
        layout.enabled = true
        layout.adaptsSize = false
        layout.faceGuideEnabled = false
        layout.maximumWidth = 0.22
        layout.focusY = 0.5
        let number = layers.count
        layout.place(at: CGPoint(x: CGFloat(number % 4) / 3, y: number % 8 < 4 ? 0 : 1))
        let label = matching == 0 ? name : "\(name) · \(matching + 1)"
        let layer = CameraOverlayLayer(source: source, name: label, layout: layout)
        configuration.scene.additionalCameras.append(layer)
        selectedCameraLayerID = layer.id
    }

    private func obsAudioLevelMeter(_ decibels: Double, connected: Bool, title: String = "Signal") -> some View {
        let fraction = connected ? max(0, min(1, (decibels + 60) / 60)) : 0
        return HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.labSeparator)
                    Capsule()
                        .fill(LinearGradient(colors: [Color.labGreen, Color.labOrange, Color.labRed], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 9)
            Text(connected ? String(format: "%.0f dB", decibels) : "— dB")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .trailing)
        }
        .accessibilityLabel(connected ? "Audio signal \(Int(decibels.rounded())) decibels" : "Audio signal unavailable")
    }

    private var integrationsPanel: some View {
        let obs = obsClient
        let installedOBS = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.obsproject.obs-studio")
        return VStack(spacing: 14) {
            SettingsCard(title: "Chat, donations and web overlays", subtitle: "Paste a browser-source link, then drag and resize its fixed zone on the output canvas.") {
                Text("Each rectangle is a permanent area of the finished video. Switching windows, capture modes or displays never moves it.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                WebOverlayLayoutEditor(overlays: Binding(
                    get: { configuration.scene.webOverlays },
                    set: { configuration.scene.webOverlays = $0 }
                ), selectedID: $selectedWebOverlayID,
                    outputAspect: CGFloat(configuration.scene.outputWidth) / CGFloat(max(configuration.scene.outputHeight, 1)))
                ForEach(configuration.scene.webOverlays) { overlay in
                    let overlapsAnotherSource = configuration.scene.webOverlays.contains {
                        $0.id != overlay.id && $0.enabled && $0.frameRect.intersects(overlay.frameRect)
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Toggle("Show", isOn: webOverlayBinding(overlay, \.enabled)).labelsHidden()
                            TextField("Name, for example Chat or Donations", text: webOverlayBinding(overlay, \.name))
                                .textFieldStyle(.roundedBorder)
                            Button(role: .destructive) {
                                configuration.scene.webOverlays.removeAll(where: { $0.id == overlay.id })
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.bordered)
                        }
                        TextField("https://…", text: webOverlayBinding(overlay, \.url))
                            .textFieldStyle(.roundedBorder)
                            .textContentType(.URL)
                        if !overlay.url.isEmpty && overlay.sourceURL == nil {
                            Text("Use an HTTPS link or a local HTTP address.")
                                .font(.system(size: 11)).foregroundStyle(Color.labOrange)
                        }
                        HStack {
                            Menu("Snap zone to…") {
                                ForEach(OverlayAnchor.allCases) { anchor in
                                    Button(anchor.title) {
                                        var overlays = configuration.scene.webOverlays
                                        guard let index = overlays.firstIndex(where: { $0.id == overlay.id }) else { return }
                                        overlays[index].anchor = anchor
                                        overlays[index].positionXPreference = nil
                                        overlays[index].positionYPreference = nil
                                        configuration.scene.webOverlays = overlays
                                    }
                                }
                            }
                            Text("X \(Int(overlay.frameRect.minX * 100))%  ·  Y \(Int(overlay.frameRect.minY * 100))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Toggle("Allow overlap with other web sources", isOn: webOverlayBinding(overlay, \.allowsOverlap))
                            .toggleStyle(.switch)
                        if overlapsAnotherSource && !overlay.allowsOverlap {
                            Label("This fixed zone overlaps another source. Move or resize a zone on the canvas, or allow overlap.", systemImage: "exclamationmark.triangle")
                                .font(.system(size: 11)).foregroundStyle(Color.labOrange)
                        }
                        HStack {
                            Text("Width")
                            Slider(value: webOverlayFloatBinding(overlay, \.width), in: 0.08...0.8)
                            Text("\(Int(overlay.width * 100))%")
                            Text("Height")
                            Slider(value: webOverlayFloatBinding(overlay, \.height), in: 0.08...0.8)
                            Text("\(Int(overlay.height * 100))%")
                        }
                        .font(.system(size: 11))
                    }
                    .padding(12)
                    .background(Color.labControlSurface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(selectedWebOverlayID == overlay.id ? Color.labBlue : Color.clear, lineWidth: 2))
                }
                HStack {
                    Button("Add chat") {
                        addWebOverlay(name: "Chat", anchor: .topRight, width: 0.24, height: 0.52)
                    }
                    Button("Add donations") {
                        addWebOverlay(name: "Donations", anchor: .topCenter, width: 0.36, height: 0.18)
                    }
                    Button("Add web source") {
                        addWebOverlay(name: "Web source", anchor: .bottomRight, width: 0.24, height: 0.24)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(configuration.scene.webOverlays.count >= 8)
                Text("Sources use HTTPS links or local HTTP addresses and render inside Screen Motion Lab. Up to eight can be active.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            SettingsCard(title: "OBS Studio", subtitle: "Connect through OBS WebSocket to verify compatibility, inspect scenes and control scene items on demand.") {
                HStack(spacing: 10) {
                    Circle().fill(obs.isConnected ? Color.labGreen : Color.labMuted).frame(width: 8, height: 8)
                    Text(obs.status).font(.system(size: 12, weight: .medium))
                    if let version = obs.obsVersion {
                        Text("OBS \(version)").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let installedOBS {
                        Button("Open OBS Studio") {
                            NSWorkspace.shared.open(installedOBS)
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Label("OBS Studio not found", systemImage: "questionmark.circle")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                    GridRow {
                        Text("Host").foregroundStyle(.secondary)
                        TextField("127.0.0.1", text: $obsClient.host)
                            .textFieldStyle(.roundedBorder)
                        Text("Port").foregroundStyle(.secondary)
                        TextField("4455", value: $obsClient.port, format: .number)
                            .textFieldStyle(.roundedBorder).frame(width: 90)
                    }
                    GridRow {
                        Toggle("Use secure WebSocket (WSS)", isOn: $obsClient.usesTLS)
                            .gridCellColumns(4)
                    }
                    GridRow {
                        Toggle("Reconnect automatically after connection loss", isOn: $obsClient.automaticallyReconnects)
                            .gridCellColumns(4)
                    }
                    GridRow {
                        Text("Automatic retries use an increasing delay up to 30 seconds. Disconnect stops retries immediately.")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .gridCellColumns(4)
                    }
                    GridRow {
                        Text("Password").foregroundStyle(.secondary)
                        SecureField("OBS WebSocket password", text: $obsPassword)
                            .textFieldStyle(.roundedBorder)
                            .gridCellColumns(3)
                    }
                }
                Text("The password is saved in macOS Keychain. OBS WebSocket should be enabled in Tools → WebSocket Server Settings (OBS 28 or later includes it). Use WSS when connecting over an untrusted network.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                HStack {
                    if obs.isConnected {
                        Button("Disconnect") { obs.disconnect() }
                            .buttonStyle(.bordered)
                        Button("Refresh scenes") { Task { try? await obs.refreshScenes() } }
                            .buttonStyle(.bordered)
                    } else {
                        Button("Connect and check") { Task { await obs.connect(password: obsPassword) } }
                            .buttonStyle(.borderedProminent).tint(Color.labBlue)
                    }
                    Spacer()
                    if let error = obs.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11)).foregroundStyle(Color.labOrange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if obs.isConnected { Divider() }
                HStack {
                    Label("Computer audio is configured in Audio", systemImage: "speaker.wave.2")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Audio") { selection = .audio }
                        .buttonStyle(.bordered)
                        .disabled(!model.outputsSystemAudioToOBS)
                }
                if obs.isConnected {
                    Divider()
                    if obs.scenes.isEmpty {
                        Text("OBS has no scenes available.").font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 10) {
                            Picker("Inspect scene", selection: Binding(
                                get: { obs.selectedScene ?? obs.scenes.first?.name ?? "" },
                                set: { value in Task { await obs.selectScene(value) } }
                            )) {
                                ForEach(obs.scenes) { scene in Text(scene.name).tag(scene.name) }
                            }
                            .frame(maxWidth: 300)
                            Button("Make program scene") {
                                if let selected = obs.selectedScene { Task { await obs.switchProgramScene(selected) } }
                            }
                            .buttonStyle(.bordered)
                            .disabled(obs.selectedScene == obs.currentProgramScene)
                            Text("Program: \(obs.currentProgramScene ?? "—")")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        if obs.sceneItems.isEmpty {
                            Text("This scene has no sources.").font(.system(size: 12)).foregroundStyle(.secondary)
                        } else {
                            ForEach(obs.sceneItems) { item in
                                Toggle(isOn: Binding(
                                    get: { item.isEnabled },
                                    set: { enabled in Task { await obs.setSceneItem(item, enabled: enabled) } }
                                )) {
                                    Label(item.sourceName, systemImage: "rectangle.on.rectangle")
                                        .font(.system(size: 12))
                                }
                            }
                        }
                    }
                }
            }
            SettingsCard(title: "Syphon output", subtitle: "Screen Motion Lab publishes the processed image as a local Syphon server.") {
                Label(
                    model.isSyphonPublishing ? "Server is active" : (model.isSyphonRecoveryInProgress ? "Recovering Syphon server…" : "Server is stopped"),
                    systemImage: model.isSyphonPublishing ? "checkmark.circle.fill" : (model.isSyphonRecoveryInProgress ? "arrow.trianglehead.2.clockwise.rotate.90" : "circle")
                )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.isSyphonPublishing ? Color.labGreen : (model.isSyphonRecoveryInProgress ? Color.labOrange : Color.secondary))
                if model.isSyphonPublishing {
                    Label(model.syphonClientConnected ? "Connected client detected" : "No client connected", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 11)).foregroundStyle(model.syphonClientConnected ? Color.labGreen : Color.secondary)
                }
                Toggle("Publish processed frames", isOn: Binding(
                    get: { model.isSyphonPublishingRequested },
                    set: { model.setSyphonPublishing($0) }
                ))
                .toggleStyle(.switch)
                Toggle("Start publishing when Screen Motion Lab opens", isOn: Binding(
                    get: { model.automaticallyPublishSyphon },
                    set: { model.setAutomaticallyPublishSyphon($0) }
                ))
                .toggleStyle(.checkbox)
                HStack {
                    Text("Use this after changing OBS or Syphon source configuration.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Restart server") { model.restartSyphonPublishing() }
                        .buttonStyle(.bordered)
                        .disabled(!model.isSyphonPublishingRequested)
                }
                Text("In OBS, add a Syphon Client source and choose Screen Motion Lab. The first-time source is configured in OBS; later sessions can reuse it.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            SettingsCard(title: "Virtual camera", subtitle: "Expose the processed Screen Motion Lab output as a macOS camera for conferencing and streaming apps.") {
                Toggle("Use OBS Virtual Camera (local)", isOn: Binding(
                    get: { model.isOBSVirtualCameraPublishing || model.isOBSVirtualCameraStarting },
                    set: { model.setOBSVirtualCameraPublishing($0) }
                ))
                .disabled((!model.isOBSVirtualCameraPublishing && !model.isOBSVirtualCameraStarting)
                    && (!model.isCapturing || !model.obsWebSocketClient.isConnected))
                if model.isOBSVirtualCameraStarting {
                    Label("Connecting the processed Syphon output to OBS Virtual Camera…", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                        .font(.system(size: 11)).foregroundStyle(Color.labOrange)
                } else if model.isOBSVirtualCameraPublishing {
                    Label("OBS Virtual Camera is controlled through its WebSocket connection.", systemImage: "video.fill")
                        .font(.system(size: 11)).foregroundStyle(Color.labGreen)
                }
                Text("For a clean camera feed, configure OBS Virtual Camera to output the Screen Motion Lab Syphon source or a scene containing only that source. OBS stays responsible for its camera device; this local route does not require activating Screen Motion Lab’s system extension.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                if cameraExtension.isLocalPersonalBuild {
                    Label("The native Screen Motion Lab camera extension needs an Apple Developer Team. Use OBS Virtual Camera above for this personal build.", systemImage: "info.circle")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(
                        model.isVirtualCameraPublishing
                            ? "Processed frames are being published"
                            : (model.isVirtualCameraRecoveryInProgress ? "Recovering virtual camera…" : cameraExtension.status),
                        systemImage: model.isVirtualCameraPublishing
                            ? "video.fill"
                            : (model.isVirtualCameraRecoveryInProgress ? "arrow.trianglehead.2.clockwise.rotate.90" : "camera.macro")
                    )
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(model.isVirtualCameraPublishing ? Color.labGreen : (model.isVirtualCameraRecoveryInProgress ? Color.labOrange : Color.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                    if cameraExtension.needsUserApproval {
                        Label("Approve the extension in System Settings → General → Login Items & Extensions.", systemImage: "gearshape.2")
                            .font(.system(size: 11)).foregroundStyle(Color.labOrange)
                    }
                    if !cameraExtension.isInstalledInApplications {
                        Label("Move Screen Motion Lab to /Applications and relaunch before installing the camera extension.", systemImage: "folder.badge.gearshape")
                            .font(.system(size: 11)).foregroundStyle(Color.labOrange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button(cameraExtension.isRequesting ? "Working…" : "Install or activate camera") {
                            cameraExtension.activate()
                        }
                        .buttonStyle(.bordered)
                        .disabled(cameraExtension.isRequesting || !cameraExtension.isInstalledInApplications)
                        Spacer()
                        if cameraExtension.isActivated {
                            Button("Remove camera") { cameraExtension.deactivate() }
                                .buttonStyle(.bordered)
                                .disabled(cameraExtension.isRequesting || model.isVirtualCameraPublishing)
                        }
                    }
                    Toggle("Publish processed frames to the virtual camera", isOn: Binding(
                        get: { model.isVirtualCameraPublishingRequested },
                        set: { model.setVirtualCameraPublishing($0) }
                    ))
                    .disabled(!cameraExtension.isActivated || (!model.isVirtualCameraPublishingRequested && !model.isCapturing))
                    Text("Camera apps will list Screen Motion Lab Camera after macOS approves the system extension. The current camera input accepts 1920 × 1080 at up to 60 fps.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func addWebOverlay(name: String, anchor: OverlayAnchor, width: Float, height: Float) {
        var overlays = configuration.scene.webOverlays
        guard overlays.count < 8 else { return }
        var overlay = WebOverlayConfiguration(name: name)
        overlay.anchor = anchor
        overlay.width = width
        overlay.height = height
        overlays.append(overlay)
        configuration.scene.webOverlays = overlays
        selectedWebOverlayID = overlay.id
    }

    private func webOverlayBinding<Value>(_ overlay: WebOverlayConfiguration, _ keyPath: WritableKeyPath<WebOverlayConfiguration, Value>) -> Binding<Value> {
        Binding(
            get: { configuration.scene.webOverlays.first(where: { $0.id == overlay.id })?[keyPath: keyPath] ?? overlay[keyPath: keyPath] },
            set: { value in
                var overlays = configuration.scene.webOverlays
                guard let index = overlays.firstIndex(where: { $0.id == overlay.id }) else { return }
                overlays[index][keyPath: keyPath] = value
                configuration.scene.webOverlays = overlays
            }
        )
    }

    private func webOverlayFloatBinding(_ overlay: WebOverlayConfiguration, _ keyPath: WritableKeyPath<WebOverlayConfiguration, Float>) -> Binding<Double> {
        Binding(
            get: { Double(configuration.scene.webOverlays.first(where: { $0.id == overlay.id })?[keyPath: keyPath] ?? overlay[keyPath: keyPath]) },
            set: { value in
                var overlays = configuration.scene.webOverlays
                guard let index = overlays.firstIndex(where: { $0.id == overlay.id }) else { return }
                overlays[index][keyPath: keyPath] = Float(value)
                configuration.scene.webOverlays = overlays
            }
        )
    }

    private var privacyPanel: some View {
        VStack(spacing: 14) {
            SettingsCard(title: "Screen capture access", subtitle: "The macOS sharing picker grants access to the source you choose.") {
                HStack(spacing: 10) {
                    Image(systemName: model.screenCapturePermissionGranted ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(model.screenCapturePermissionGranted ? Color.labGreen : Color.labBlue)
                    Text(model.fullScreenRecordingPermissionGranted ? "Full Screen Recording access is available."
                         : model.screenCapturePermissionGranted ? "Access to the selected source is available."
                         : "Choose a source or grant full Screen Recording access.")
                        .font(.system(size: 12))
                    Spacer()
                    if model.fullScreenRecordingPermissionGranted {
                        Button("Recheck") { model.recheckPrivacyPermissions() }
                            .buttonStyle(.bordered)
                    } else if model.screenCapturePermissionRestartNeeded {
                        Button("Open Settings") { model.openScreenRecordingSettings() }
                        .buttonStyle(.bordered)
                    } else {
                        Button("Grant full access…") { model.requestScreenCapturePermission() }
                            .buttonStyle(.bordered)
                    }
                    if model.screenCapturePermissionRestartNeeded {
                        Button("Restart app") { model.restartApplicationToApplyPermission() }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("Choose source") { model.chooseSource() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isCapturing)
                }
                if !model.fullScreenRecordingPermissionGranted {
                    Text(model.screenCapturePermissionRestartNeeded
                         ? "Access is checked again when you return from System Settings. If macOS requests a restart, use Quit & Reopen or Restart app."
                         : "Full access lets the app list windows and displays for multi-monitor capture and automatic source restoration.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            SettingsCard(title: "Safe output", subtitle: "If a private window mask becomes unavailable, hide output rather than reveal the source.") {
                Toggle("Exclude Screen Motion Lab windows from capture", isOn: $configuration.scene.excludeOwnWindows)
                Text("Selected windows and privacy masks are managed alongside the active source.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                windowMaskList
            }
            SettingsCard(title: "Blur strength", subtitle: "Applies when you turn on screen or webcam blur.") {
                LabeledSlider(title: "Screen blur", value: $configuration.scene.blurRadius,
                              range: 1 ... SceneConfiguration.maximumBlurRadius, suffix: " px")
                LabeledSlider(title: "Webcam blur", value: $configuration.scene.webcamBlurStrength,
                              range: SceneConfiguration.webcamBlurRange, suffix: "%", multiplier: 100)
            }
            SettingsCard(title: "Privacy covers", subtitle: "Replace the screen, camera layers, or entire broadcast with a photo, GIF, or video. Missing media shows as black.") {
                ForEach(PrivacyCoverTarget.allCases) { target in
                    privacyCoverControls(target)
                }
                Button("Configure cover hotkeys") { selection = .hotkeys }
                    .buttonStyle(.bordered)
            }
        }
    }

    private func privacyCoverControls(_ target: PrivacyCoverTarget) -> some View {
        let hasMedia = configuration.scene.privacyCoverBookmarks?[target] != nil
        return VStack(alignment: .leading, spacing: 8) {
            Toggle(target.title, isOn: Binding(
                get: { model.activePrivacyCovers.contains(target) },
                set: { model.setPrivacyCover(target, enabled: $0) }
            ))
            .toggleStyle(.switch)
            HStack {
                Button(hasMedia ? "Replace media…" : "Choose photo, GIF or video…") {
                    chooseVisualMedia(title: "Choose Privacy Cover Media") { bookmark in
                        var covers = configuration.scene.privacyCoverBookmarks ?? [:]
                        covers[target] = bookmark
                        configuration.scene.privacyCoverBookmarks = covers
                    }
                }
                if hasMedia {
                    Button("Use black") {
                        configuration.scene.privacyCoverBookmarks?.removeValue(forKey: target)
                    }
                }
            }
        }
    }

    private var diagnosticsPanel: some View {
        VStack(spacing: 14) {
            SettingsCard(title: "Local event log", subtitle: "The log is kept in memory, capped at 300 entries, and never contains captured frames or window titles.") {
                HStack {
                    Text("\(model.diagnosticEntries.count) recent events")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") { model.clearDiagnostics() }
                        .buttonStyle(.bordered)
                        .disabled(model.diagnosticEntries.isEmpty)
                    Button("Export JSON…", action: exportDiagnostics)
                        .buttonStyle(.borderedProminent)
                        .disabled(model.diagnosticEntries.isEmpty)
                }
                if model.diagnosticEntries.isEmpty {
                    ContentUnavailableView("No events yet", systemImage: "waveform.path.ecg", description: Text("Capture, permission, sleep, recovery and output events will appear here."))
                        .frame(maxWidth: .infinity, minHeight: 150)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(model.diagnosticEntries.reversed()) { entry in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                                        Text(entry.event)
                                            .font(.system(size: 12, weight: .medium))
                                        Spacer()
                                        Text(entry.timestamp.formatted(date: .abbreviated, time: .standard))
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                    if let details = entry.details {
                                        Text(details)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                }
                                .padding(.vertical, 9)
                                if entry.id != model.diagnosticEntries.first?.id {
                                    Divider().opacity(0.45)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 430)
                }
            }
        }
    }

    private func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.title = "Export Screen Motion Lab Diagnostics"
        panel.nameFieldStringValue = "Screen Motion Lab Diagnostics.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                try encoder.encode(model.diagnosticEntries).write(to: url, options: .atomic)
            } catch {
                profileError = "Could not export diagnostics: \(error.localizedDescription)"
            }
        }
    }

    private var liveChecksPanel: some View {
        VStack(spacing: 14) {
            SettingsCard(title: "Live status", subtitle: "Green is ready, yellow needs attention, red indicates an error.") {
                Button("Open compact monitor", systemImage: "macwindow") { openWindow(id: "live-checks") }
                LiveChecksView(model: model, configuration: configuration, audioBridge: obsSystemAudioBridge,
                               microphone: model.microphoneMonitor, replay: model.replayBuffer)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 142), spacing: 12)], spacing: 12) {
                MetricCard(title: "SYSTEM CPU", value: model.systemCPUPercent.map { "\(Int($0))%" } ?? "—", symbol: "cpu", accent: .labViolet)
                MetricCard(title: "CAPTURE FPS", value: "\(model.frameRate)", symbol: "waveform.path", accent: .labBlue)
                MetricCard(title: "OUTPUT FPS", value: "\(model.outputFrameRate)", symbol: "display", accent: .labGreen)
                MetricCard(title: "RENDER SKIPS", value: "\(model.droppedRenderFrames)", symbol: "arrow.down.to.line", accent: .labOrange)
            }
        }
    }

    private var performancePanel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                MetricCard(title: "CAPTURE FPS", value: "\(model.frameRate)", symbol: "waveform.path", accent: .labBlue)
                MetricCard(title: "SOURCE SIZE", value: model.sourceSize, symbol: "rectangle.expand.vertical", accent: .labViolet)
                MetricCard(title: "QUEUE", value: "Latest frame", symbol: "arrow.trianglehead.2.clockwise.rotate.90", accent: .labGreen)
            }
            HStack(spacing: 12) {
                MetricCard(title: "OUTPUT FPS", value: "\(model.outputFrameRate)", symbol: "display", accent: .labBlue)
                MetricCard(title: "RENDER SKIPS", value: "\(model.droppedRenderFrames)", symbol: "arrow.down.to.line", accent: .labOrange)
                MetricCard(title: "FRAME LATENCY", value: model.frameLatencyMilliseconds.map { String(format: "%.1f ms", $0) } ?? "—", symbol: "timer", accent: .labViolet)
                MetricCard(title: "APP CPU", value: String(format: "%.1f%%", model.processCPUPercent), symbol: "cpu", accent: .labOrange)
                MetricCard(title: "APP MEMORY", value: String(format: "%.0f MB", model.processMemoryMegabytes), symbol: "memorychip", accent: .labGreen)
            }
            SettingsCard(title: "Quality and thermal behavior", subtitle: "Rendering uses bounded queues and reuses GPU resources.") {
                Picker("Performance profile", selection: $configuration.scene.performanceProfile) {
                    ForEach(RenderPerformanceProfile.allCases) { profile in
                        Text(profile.title).tag(profile)
                    }
                }
                .frame(maxWidth: 220)
                Picker("Maximum capture dimension", selection: $configuration.scene.captureResolutionLimit) {
                    ForEach(CaptureResolutionLimit.allCases) { limit in
                        Text(limit.title).tag(limit)
                    }
                }
                .frame(maxWidth: 260)
                Text("Lower limits reduce capture bandwidth and memory use on high-resolution displays. The output resolution is configured separately.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Picker("Preview frame rate", selection: $configuration.scene.previewFrameRate) {
                    ForEach([15, 24, 30, 60, 120], id: \.self) { rate in
                        Text("\(rate) FPS").tag(rate)
                    }
                }
                .frame(maxWidth: 220)
                Picker("Preview quality", selection: $configuration.scene.previewQuality) {
                    ForEach(PreviewQuality.allCases) { quality in
                        Text(quality.title).tag(quality)
                    }
                }
                .frame(maxWidth: 220)
                Text("Preview refresh is capped independently; the output frame resolution and effects are unchanged. Sharper text adds a lightweight display-only filter.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Toggle("Adapt quality to thermal state", isOn: $configuration.scene.adaptsQualityToThermalState)
                LabeledContent("Mac thermal state", value: thermalStateDescription)
            }
        }
    }

    private var hotkeyControls: some View {
        VStack(spacing: 14) {
            SettingsCard(title: "Global shortcuts", subtitle: "Shortcuts work while Screen Motion Lab is in the background. Click a combination and press the new keys.") {
                HStack {
                    Text("For a control deck, assign the same combination to a Hotkey action in its app. F13–F20 also work by themselves.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Restore defaults") { model.restoreDefaultShortcuts() }
                        .buttonStyle(.bordered)
                }
                ForEach(model.shortcuts) { shortcut in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(shortcut.action.title).font(.system(size: 12, weight: .medium))
                            Text(model.shortcutRegistration[shortcut.action]?.title ?? "Unavailable")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(shortcutStatusColor(model.shortcutRegistration[shortcut.action]))
                        }
                        Spacer(minLength: 8)
                        Toggle("Enabled", isOn: Binding(
                            get: { shortcut.isEnabled },
                            set: { model.setShortcutEnabled(shortcut.action, enabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .help("Enable or disable this global shortcut")
                        ShortcutRecorder(
                            shortcut: shortcut,
                            recordingAction: $recordingShortcutAction,
                            onCapture: { action, keyCode, modifiers in
                                model.updateShortcut(action, keyCode: keyCode, modifiers: modifiers, enabled: true)
                            },
                            onRecordingChanged: { model.setShortcutRecording($0) }
                        )
                        .frame(width: 168, height: 30)
                        Menu {
                            ForEach(GlobalShortcut.macroKeys, id: \.code) { key in
                                Button(key.label) {
                                    recordingShortcutAction = nil
                                    model.setShortcutRecording(false)
                                    model.updateShortcut(shortcut.action, keyCode: key.code, modifiers: 0, enabled: true)
                                }
                            }
                        } label: {
                            Image(systemName: "keyboard")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("Assign F13–F20")
                        .accessibilityLabel("Assign an extended function key")
                    }
                    .padding(.vertical, 5)
                    if shortcut.action != model.shortcuts.last?.action { Divider().opacity(0.5) }
                }
                if let error = model.shortcutError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11)).foregroundStyle(Color.labOrange)
                }
                if model.shortcuts.contains(where: { model.shortcutRegistration[$0.action] == .unavailable }) {
                    Label("macOS or another app is using one or more combinations. Assign a different key combination to those actions.", systemImage: "exclamationmark.triangle")
                        .font(.system(size: 11)).foregroundStyle(Color.labOrange)
                }
            }
        }
        .onDisappear {
            recordingShortcutAction = nil
            model.setShortcutRecording(false)
        }
    }

    private func shortcutStatusColor(_ status: ShortcutRegistrationStatus?) -> Color {
        switch status {
        case .some(.registered): Color.labGreen
        case .some(.disabled): Color.labMuted
        case .some(.conflict), .some(.unavailable), .none: Color.labOrange
        }
    }

    private var thermalStateDescription: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "Normal"
        case .fair: "Warm"
        case .serious: "Hot"
        case .critical: "Critical"
        @unknown default: "Unknown"
        }
    }

    private func backgroundSwatch(_ title: String, color: RGBAColor) -> some View {
        Button {
            configuration.scene.backgroundColor = color
            configuration.scene.backgroundGradient = nil
            configuration.scene.backgroundImageBookmark = nil
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color(red: Double(color.red), green: Double(color.green), blue: Double(color.blue)))
                    .frame(height: 34)
                    .overlay {
                        if configuration.scene.backgroundColor == color {
                            RoundedRectangle(cornerRadius: 9).stroke(Color.labBlue, lineWidth: 2)
                        }
                    }
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    private func backgroundGradientSwatch(_ title: String, color: RGBAColor) -> some View {
        Button {
            guard var gradient = configuration.scene.backgroundGradient else { return }
            gradient.endColor = color
            configuration.scene.backgroundGradient = gradient
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(Color(red: Double(color.red), green: Double(color.green), blue: Double(color.blue)))
                    .frame(height: 34)
                    .overlay {
                        if configuration.scene.backgroundGradient?.endColor == color {
                            RoundedRectangle(cornerRadius: 9).stroke(Color.labBlue, lineWidth: 2)
                        }
                    }
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }

    private func outputPreset(_ name: String, width: Int, height: Int) -> some View {
        let active = configuration.scene.outputWidth == width && configuration.scene.outputHeight == height
        return Button {
            configuration.scene.outputWidth = width
            configuration.scene.outputHeight = height
        } label: {
            Text(name)
                .font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(active ? Color.labBlue.opacity(0.16) : Color.labControlSurface, in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).stroke(active ? Color.labBlue.opacity(0.6) : Color.labSeparator, lineWidth: 1) }
        }
        .buttonStyle(.plain)
    }

    private func sectionDescription(_ section: LabSection) -> String {
        switch section {
        case .dashboard: "Live status and output"
        case .checks: "Check your sources, connections and frame delivery"
        case .scene: "Choose the source, background and blur layers"
        case .camera: "Control focus, zoom and motion behavior"
        case .appearance: "Style the final frame and window treatment"
        case .output: "Manage the destinations for your finished video"
        case .audio: "Control the sound sent alongside the OBS video source"
        case .webcam: "Place your camera alongside screens and applications"
        case .integrations: "Place chat, donation and other browser sources on the output"
        case .privacy: "Protect private windows and sensitive contexts"
        case .hotkeys: "Assign and validate global keyboard shortcuts"
        case .screenDeck: "Configure a floating panel for your shortcuts"
        case .performance: "Monitor frame rate, latency and resource use"
        case .diagnostics: "Inspect and export recent local events"
        case .general: "Set launch and capture behavior"
        }
    }
}

private struct CompositionGuides: View {
    var body: some View {
        ThirdsGrid().stroke(Color.labSeparator, lineWidth: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private struct ThirdsGrid: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                for fraction in [CGFloat(1) / 3, CGFloat(2) / 3] {
                    let x = rect.minX + rect.width * fraction
                    let y = rect.minY + rect.height * fraction
                    path.move(to: CGPoint(x: x, y: rect.minY))
                    path.addLine(to: CGPoint(x: x, y: rect.maxY))
                    path.move(to: CGPoint(x: rect.minX, y: y))
                    path.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
            }
        }
    }
}

private struct WebOverlayLayoutEditor: View {
    @Binding var overlays: [WebOverlayConfiguration]
    @Binding var selectedID: UUID?
    let outputAspect: CGFloat

    var body: some View {
        let maximumWidth = min(640, 420 * outputAspect)
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.labControlSurface)
                CompositionGuides()
                if overlays.isEmpty {
                    Text("Add a chat, donation or other web source to place it here")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ForEach($overlays) { $overlay in
                    WebOverlayCanvasItem(overlay: $overlay, canvasSize: geometry.size,
                        isSelected: selectedID == overlay.id,
                        hasConflict: overlays.contains {
                            $0.id != overlay.id && $0.enabled && $0.frameRect.intersects(overlay.frameRect)
                                && (!$0.allowsOverlap || !overlay.allowsOverlap)
                        },
                        onSelect: { selectedID = overlay.id })
                }
            }
            .overlay(Rectangle().stroke(Color.labSeparator, lineWidth: 1))
            .clipped()
        }
        .aspectRatio(outputAspect, contentMode: .fit)
        .frame(maxWidth: maximumWidth, alignment: .leading)
        .accessibilityLabel("Fixed browser source zones on output canvas")
    }
}

private struct WebOverlayCanvasItem: View {
    @Binding var overlay: WebOverlayConfiguration
    let canvasSize: CGSize
    let isSelected: Bool
    let hasConflict: Bool
    let onSelect: () -> Void
    @State private var moveStart: WebOverlayConfiguration?
    @State private var resizeStart: WebOverlayConfiguration?

    var body: some View {
        let rect = overlay.frameRect
        let width = rect.width * canvasSize.width
        let height = rect.height * canvasSize.height
        RoundedRectangle(cornerRadius: 5)
            .fill(hasConflict ? Color.labOrange.opacity(0.36) : Color.labBlue.opacity(overlay.enabled ? 0.34 : 0.14))
            .overlay {
                VStack(alignment: .leading, spacing: 2) {
                    Text(overlay.name.isEmpty ? "Web source" : overlay.name)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    if height > 38 {
                        Text("\(Int(overlay.width * 100)) × \(Int(overlay.height * 100))%")
                            .font(.system(size: 9, design: .monospaced))
                    }
                }
                .foregroundStyle(Color.primary)
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .overlay(RoundedRectangle(cornerRadius: 5)
                .strokeBorder(hasConflict ? Color.labOrange : (isSelected ? Color.labBlue : Color.labSeparator),
                              lineWidth: isSelected ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)
            .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                onSelect()
                let original = moveStart ?? overlay
                if moveStart == nil { moveStart = original }
                var next = original
                let originalRect = original.frameRect
                next.place(center: CGPoint(
                    x: originalRect.midX + value.translation.width / canvasSize.width,
                    y: originalRect.midY + value.translation.height / canvasSize.height))
                overlay = next
            }.onEnded { _ in moveStart = nil })
            .overlay(alignment: .bottomTrailing) {
                if isSelected {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Color.labBlue, in: RoundedRectangle(cornerRadius: 4))
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                            let original = resizeStart ?? overlay
                            if resizeStart == nil { resizeStart = original }
                            let originalRect = original.frameRect
                            var next = original
                            let newWidth = min(max(CGFloat(original.width) + value.translation.width / canvasSize.width, 0.08),
                                               min(0.8, 0.975 - originalRect.minX))
                            let newHeight = min(max(CGFloat(original.height) + value.translation.height / canvasSize.height, 0.08),
                                                min(0.8, 0.975 - originalRect.minY))
                            next.width = Float(newWidth)
                            next.height = Float(newHeight)
                            next.place(center: CGPoint(x: originalRect.minX + newWidth / 2,
                                                       y: originalRect.minY + newHeight / 2))
                            overlay = next
                        }.onEnded { _ in resizeStart = nil })
                        .accessibilityLabel("Resize \(overlay.name) zone")
                }
            }
            .frame(width: width, height: height)
            .position(x: rect.midX * canvasSize.width, y: rect.midY * canvasSize.height)
            .accessibilityLabel("\(overlay.name) fixed zone")
    }
}

private func cameraFrameAspect(_ frame: CVPixelBuffer?) -> CGFloat {
    guard let frame else { return 16.0 / 9.0 }
    return CGFloat(CVPixelBufferGetWidth(frame)) / CGFloat(max(CVPixelBufferGetHeight(frame), 1))
}

private struct CameraSourcePreview<Content: View>: View {
    let sources: LiveOverlaySources
    let source: CameraOverlaySource?
    @ViewBuilder let content: (CGImage?, String?) -> Content
    @State private var image: CGImage?
    @State private var status: String?

    var body: some View {
        content(image, status).task(id: source) {
            var previous: CVPixelBuffer?
            image = nil
            status = nil
            while !Task.isCancelled {
                let (frame, message) = sources.cameraPreview(for: source)
                if status != message { status = message }
                if let frame, frame !== previous {
                    let nextImage = await Task.detached(priority: .utility) { CameraPreviewImage.make(frame) }.value
                    guard !Task.isCancelled else { return }
                    if sources.cameraPreview(for: source).0 != nil {
                        image = nextImage
                        previous = frame
                    }
                } else if frame == nil, previous != nil {
                    image = nil
                    previous = nil
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}

private enum CameraPreviewImage {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func make(_ buffer: CVPixelBuffer) -> CGImage? {
        let input = CIImage(cvPixelBuffer: buffer)
        let factor = min(1, 720 / max(input.extent.width, input.extent.height, 1))
        let image = input.transformed(by: .init(scaleX: factor, y: factor))
        return context.createCGImage(image, from: image.extent.integral)
    }
}

private struct CameraPlacementTile: View {
    @Binding var layout: WebcamConfiguration
    let canvasSize: CGSize
    let outputAspect: CGFloat
    let sourceAspect: CGFloat
    let image: CGImage?
    let number: Int
    let color: Color
    let isSelected: Bool
    let showsMinimum: Bool
    let blurStrength: Float
    let onSelect: () -> Void
    @State private var dragOrigin: CGPoint?

    var body: some View {
        let width = CGFloat(showsMinimum ? layout.minimumWidth : layout.maximumWidth)
        let size = layout.presentationSize(width: width, outputAspect: outputAspect, sourceAspect: sourceAspect)
        let rect = layout.placementRect(size: size)
        let tileWidth = max(rect.width * canvasSize.width, 1)
        let tileHeight = max(rect.height * canvasSize.height, 1)
        let shape = WebcamPlacementShape(shape: layout.shape)
        let crop = layout.sourceCrop(cameraAspect: sourceAspect)
        ZStack {
            shape.fill(color.opacity(layout.enabled ? 0.45 : 0.22))
            if let image, layout.enabled {
                GeometryReader { proxy in
                    let fullWidth = proxy.size.width / max(crop.width, 0.0001)
                    let fullHeight = proxy.size.height / max(crop.height, 0.0001)
                    Image(decorative: image, scale: 1).resizable()
                        .frame(width: fullWidth, height: fullHeight)
                        .position(x: fullWidth * (0.5 - crop.minX), y: fullHeight * (0.5 - crop.minY))
                        .blur(radius: min(proxy.size.width, proxy.size.height) * CGFloat(blurStrength) / 3)
                }
                .clipShape(shape)
            }
            shape.stroke(color.opacity(isSelected ? 1 : 0.75), lineWidth: isSelected ? 3 : 1)
            Text("\(number)")
                .font(.system(size: min(13, max(8, min(tileWidth, tileHeight) * 0.25)), weight: .semibold, design: .monospaced))
                .padding(3).background(.black.opacity(0.7), in: Capsule()).foregroundStyle(.white)
        }
        .frame(width: tileWidth, height: tileHeight)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("camera-placement"))
            .onChanged { value in
                onSelect()
                let start = dragOrigin ?? CGPoint(x: rect.midX, y: rect.midY)
                if dragOrigin == nil { dragOrigin = start }
                layout.place(at: CGPoint(x: start.x + value.translation.width / max(canvasSize.width, 1),
                                         y: start.y + value.translation.height / max(canvasSize.height, 1)))
            }
            .onEnded { _ in dragOrigin = nil })
        .onTapGesture(perform: onSelect)
        .position(x: rect.midX * canvasSize.width, y: rect.midY * canvasSize.height)
        .accessibilityLabel("Camera layer \(number)")
    }
}

private struct WebcamCropEditor: View {
    enum Edge: CaseIterable { case left, right, top, bottom }

    let image: CGImage?
    @Binding var webcam: WebcamConfiguration
    let centerCropFocus: Bool
    @State private var dragStart: WebcamConfiguration?
    @State private var moveStart: WebcamConfiguration?

    private var cameraAspect: CGFloat {
        image.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? (16.0 / 9.0)
    }

    var body: some View {
        let aspect = max(cameraAspect, 0.01)
        GeometryReader { geometry in
            let imageHeight = min(geometry.size.height, geometry.size.width / aspect)
            let imageWidth = imageHeight * aspect
            let left = CGFloat(webcam.cropLeft) * imageWidth
            let right = CGFloat(webcam.cropRight) * imageWidth
            let top = CGFloat(webcam.cropTop) * imageHeight
            let bottom = CGFloat(webcam.cropBottom) * imageHeight
            let cropWidth = imageWidth - left - right
            let cropHeight = imageHeight - top - bottom
            ZStack(alignment: .topLeading) {
                if let image {
                    Image(decorative: image, scale: 1).resizable()
                        .frame(width: imageWidth, height: imageHeight)
                }
                if webcam.faceGuideEnabled {
                    let radius = min(imageWidth * 0.27, imageHeight * 0.4)
                    Circle().stroke(Color.green, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        .frame(width: radius * 2, height: radius * 2)
                        .position(x: imageWidth / 2, y: imageHeight / 2)
                        .allowsHitTesting(false)
                }
                Color.black.opacity(0.62).frame(width: left, height: imageHeight)
                    .position(x: left / 2, y: imageHeight / 2)
                Color.black.opacity(0.62).frame(width: right, height: imageHeight)
                    .position(x: imageWidth - right / 2, y: imageHeight / 2)
                Color.black.opacity(0.62).frame(width: cropWidth, height: top)
                    .position(x: left + cropWidth / 2, y: top / 2)
                Color.black.opacity(0.62).frame(width: cropWidth, height: bottom)
                    .position(x: left + cropWidth / 2, y: imageHeight - bottom / 2)
                Rectangle().stroke(Color.white, lineWidth: 2)
                    .frame(width: cropWidth, height: cropHeight)
                    .position(x: left + cropWidth / 2, y: top + cropHeight / 2)
                Color.clear
                    .frame(width: max(cropWidth - 16, 1), height: max(cropHeight - 16, 1))
                    .contentShape(Rectangle())
                    .position(x: left + cropWidth / 2, y: top + cropHeight / 2)
                    .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                        let original = moveStart ?? webcam
                        if moveStart == nil { moveStart = original }
                        var next = original
                        let requestedX = Float(value.translation.width / imageWidth)
                        let requestedY = Float(value.translation.height / imageHeight)
                        let horizontal = min(max(requestedX, -original.cropLeft), original.cropRight)
                        let vertical = min(max(requestedY, -original.cropTop), original.cropBottom)
                        next.cropLeft = original.cropLeft + horizontal
                        next.cropRight = original.cropRight - horizontal
                        next.cropTop = original.cropTop + vertical
                        next.cropBottom = original.cropBottom - vertical
                        applyCrop(next)
                    }.onEnded { _ in moveStart = nil })
                    .accessibilityLabel("Drag selected camera area")
                ForEach(Edge.allCases, id: \.self) { edge in
                    cropHandle(edge, imageWidth: imageWidth, imageHeight: imageHeight,
                               left: left, right: right, top: top, bottom: bottom)
                }
            }
            .frame(width: imageWidth, height: imageHeight)
            .background(Color.black)
            .clipShape(Rectangle())
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: 330 * aspect)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Camera crop editor. Drag a white edge to resize or drag inside the frame to move the crop.")
    }

    private func applyCrop(_ value: WebcamConfiguration) {
        var next = value
        if centerCropFocus {
            next.focusX = (1 + next.cropLeft - next.cropRight) / 2
            next.focusY = (1 + next.cropTop - next.cropBottom) / 2
        }
        webcam = next
    }

    private func cropHandle(_ edge: Edge, imageWidth: CGFloat, imageHeight: CGFloat,
                            left: CGFloat, right: CGFloat, top: CGFloat, bottom: CGFloat) -> some View {
        let x: CGFloat = switch edge {
        case .left: left
        case .right: imageWidth - right
        case .top, .bottom: left + (imageWidth - left - right) / 2
        }
        let y: CGFloat = switch edge {
        case .top: top
        case .bottom: imageHeight - bottom
        case .left, .right: top + (imageHeight - top - bottom) / 2
        }
        return Capsule()
            .fill(Color.white)
            .frame(width: edge == .left || edge == .right ? 6 : 38,
                   height: edge == .left || edge == .right ? 38 : 6)
            .frame(width: 42, height: 42)
            .contentShape(Rectangle())
            .position(x: x, y: y)
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let original = dragStart ?? webcam
                if dragStart == nil { dragStart = original }
                var next = original
                switch edge {
                case .left:
                    next.cropLeft = min(max(original.cropLeft + Float(value.translation.width / imageWidth), 0), 1 - WebcamConfiguration.minimumCropSpan - original.cropRight)
                case .right:
                    next.cropRight = min(max(original.cropRight - Float(value.translation.width / imageWidth), 0), 1 - WebcamConfiguration.minimumCropSpan - original.cropLeft)
                case .top:
                    next.cropTop = min(max(original.cropTop + Float(value.translation.height / imageHeight), 0), 1 - WebcamConfiguration.minimumCropSpan - original.cropBottom)
                case .bottom:
                    next.cropBottom = min(max(original.cropBottom - Float(value.translation.height / imageHeight), 0), 1 - WebcamConfiguration.minimumCropSpan - original.cropTop)
                }
                applyCrop(next)
            }.onEnded { _ in dragStart = nil })
            .accessibilityLabel("Drag \(String(describing: edge)) crop edge")
    }
}

private struct WebcamPlacementShape: Shape {
    let shape: WebcamShape

    func path(in rect: CGRect) -> Path {
        switch shape {
        case .original, .square:
            return Path(rect)
        case .rounded:
            return Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) * 0.16)
        case .circle:
            return Path(ellipseIn: rect)
        case .star:
            var path = Path()
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let radius = min(rect.width, rect.height) / 2
            for index in 0..<10 {
                let angle = -CGFloat.pi / 2 + CGFloat(index) * CGFloat.pi / 5
                let length = radius * (index.isMultiple(of: 2) ? 1 : 0.46)
                let point = CGPoint(x: center.x + cos(angle) * length, y: center.y + sin(angle) * length)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
            return path
        }
    }
}


private struct ManualCaptureSourcePicker: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var displays: [ManualCaptureSource] { model.manualCaptureSources.filter { $0.kind == .display } }
    private var windows: [ManualCaptureSource] { model.manualCaptureSources.filter { $0.kind == .window } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Choose capture source")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                    Text("Select a display or an individual window for the live composition.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") {
                    model.dismissManualSourcePicker()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            if model.isLoadingManualSources {
                ProgressView("Loading displays and windows…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.manualCaptureSources.isEmpty {
                ContentUnavailableView(
                    "No capture sources found",
                    systemImage: "rectangle.slash",
                    description: Text("Check Screen Recording permission in System Settings and try again.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !displays.isEmpty {
                        Section("Displays") {
                            ForEach(displays) { source in sourceRow(source) }
                        }
                    }
                    if !windows.isEmpty {
                        Section("Windows") {
                            ForEach(windows) { source in sourceRow(source) }
                        }
                    }
                }
                .listStyle(.inset)
            }
            HStack {
                Label("Screen Motion Lab only reads the source you select.", systemImage: "hand.raised")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") { model.refreshManualSources() }
                    .buttonStyle(.bordered)
            }
        }
        .padding(22)
        .background(Color.labBackground)
    }

    private func sourceRow(_ source: ManualCaptureSource) -> some View {
        Button {
            model.selectManualCaptureSource(source)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: source.kind == .display ? "display" : "macwindow")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 30, height: 30)
                    .background(Color.labBlue.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(Color.labBlue)
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Text(source.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.right.circle")
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    let subtitle: String
    let content: Content

    init(title: String, subtitle: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.labPanel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.labSeparator, lineWidth: 1) }
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    let shortcut: GlobalShortcut
    @Binding var recordingAction: ShortcutAction?
    let onCapture: (ShortcutAction, UInt32, UInt32) -> Void
    let onRecordingChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ShortcutCaptureTextField {
        let field = ShortcutCaptureTextField()
        field.onCaptured = { keyCode, modifiers in context.coordinator.onCaptured?(keyCode, modifiers) }
        field.onCancelled = { context.coordinator.onCancelled?() }
        field.onRecordingChanged = { active in context.coordinator.onRecordingChanged?(active) }
        return field
    }

    func updateNSView(_ field: ShortcutCaptureTextField, context: Context) {
        let action = shortcut.action
        let recordingBinding = $recordingAction
        context.coordinator.onCaptured = { keyCode, modifiers in
            onCapture(action, keyCode, modifiers)
            recordingBinding.wrappedValue = nil
        }
        context.coordinator.onCancelled = {
            if recordingBinding.wrappedValue == action { recordingBinding.wrappedValue = nil }
        }
        context.coordinator.onRecordingChanged = { active in
            if active {
                recordingBinding.wrappedValue = action
            } else if recordingBinding.wrappedValue == action {
                recordingBinding.wrappedValue = nil
            }
            onRecordingChanged(recordingBinding.wrappedValue != nil)
        }
        field.displayLabel = shortcut.combinationLabel
        let shouldRecord = recordingAction == action
        if shouldRecord && !field.isRecording { field.beginRecording() }
        else if !shouldRecord && field.isRecording { field.cancelRecording() }
    }

    static func dismantleNSView(_ field: ShortcutCaptureTextField, coordinator: Coordinator) {
        field.onRecordingChanged = nil
        field.cancelRecording()
    }

    final class Coordinator {
        var onCaptured: ((UInt32, UInt32) -> Void)?
        var onCancelled: (() -> Void)?
        var onRecordingChanged: ((Bool) -> Void)?
    }
}

private final class ShortcutCaptureTextField: NSTextField {
    var displayLabel = "" {
        didSet { if !isRecording { stringValue = displayLabel } }
    }
    var onCaptured: ((UInt32, UInt32) -> Void)?
    var onCancelled: (() -> Void)?
    var onRecordingChanged: ((Bool) -> Void)?
    private(set) var isRecording = false
    private var localKeyMonitor: Any?

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isEditable = false
        isSelectable = false
        isBordered = true
        bezelStyle = .roundedBezel
        alignment = .center
        font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        focusRingType = .default
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func mouseDown(with event: NSEvent) {
        beginRecording()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { return super.keyDown(with: event) }
        capture(event)
    }

    private func capture(_ event: NSEvent) {
        if event.keyCode == 53 {
            onCancelled?()
            cancelRecording()
            return
        }
        let modifierKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62]
        guard !modifierKeyCodes.contains(event.keyCode) else {
            stringValue = "Add a non-modifier key"
            return
        }
        let modifiers = ShortcutModifier.from(event.modifierFlags)
        guard GlobalShortcut.canRegister(keyCode: UInt32(event.keyCode), modifiers: modifiers) else {
            stringValue = "Use a modifier or F13–F20"
            return
        }
        onCaptured?(UInt32(event.keyCode), modifiers)
        finishRecording()
    }

    func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        stringValue = "Press shortcut…"
        window?.makeFirstResponder(self)
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording, event.window === self.window else { return event }
            self.capture(event)
            return nil
        }
        onRecordingChanged?(true)
    }

    func cancelRecording() {
        guard isRecording else { return }
        finishRecording()
    }

    private func finishRecording() {
        isRecording = false
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor) }
        localKeyMonitor = nil
        stringValue = displayLabel
        onRecordingChanged?(false)
    }
}

private struct LabeledSlider: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let suffix: String
    var multiplier: Float = 1

    var body: some View {
        HStack(spacing: 14) {
            Text(title).font(.system(size: 12)).frame(width: 145, alignment: .leading)
            Slider(
                value: Binding(get: { Double(value) }, set: { value = Float($0) }),
                in: Double(range.lowerBound) ... Double(range.upperBound)
            )
            Group {
                if multiplier == 1 {
                    Text("\(value, specifier: "%.2f")\(suffix)")
                } else {
                    Text("\(value * multiplier, specifier: "%.0f")\(suffix)")
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
            .frame(width: 62, alignment: .trailing)
        }
    }
}

private struct MetricCard: View {
    let title: String
    let value: String
    let symbol: String
    let accent: Color

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 34, height: 34)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 9, weight: .bold, design: .rounded)).tracking(0.7).foregroundStyle(.tertiary)
                Text(value).font(.system(size: 12, weight: .semibold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.labPanel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.labSeparator, lineWidth: 1) }
    }
}

extension Color {
    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }

    static let labBackground = adaptive(
        light: NSColor(srgbRed: 0.953, green: 0.963, blue: 0.979, alpha: 1),
        dark: NSColor(srgbRed: 0.055, green: 0.063, blue: 0.082, alpha: 1)
    )
    static let labSidebar = adaptive(
        light: NSColor(srgbRed: 0.925, green: 0.938, blue: 0.959, alpha: 1),
        dark: NSColor(srgbRed: 0.071, green: 0.078, blue: 0.098, alpha: 1)
    )
    static let labPanel = adaptive(
        light: NSColor(srgbRed: 0.99, green: 0.993, blue: 0.999, alpha: 1),
        dark: NSColor(srgbRed: 0.091, green: 0.101, blue: 0.125, alpha: 1)
    )
    static let labSeparator = adaptive(
        light: NSColor.black.withAlphaComponent(0.09),
        dark: NSColor.white.withAlphaComponent(0.08)
    )
    static let labSelection = adaptive(
        light: NSColor(srgbRed: 0.29, green: 0.56, blue: 1, alpha: 0.14),
        dark: NSColor.white.withAlphaComponent(0.09)
    )
    static let labControlSurface = adaptive(
        light: NSColor.black.withAlphaComponent(0.035),
        dark: NSColor.white.withAlphaComponent(0.05)
    )
    static let labMuted = adaptive(
        light: NSColor(srgbRed: 0.55, green: 0.58, blue: 0.64, alpha: 1),
        dark: NSColor.white.withAlphaComponent(0.3)
    )
    static let labBlue = Color(red: 0.29, green: 0.56, blue: 1.0)
    static let labViolet = Color(red: 0.52, green: 0.39, blue: 0.98)
    static let labGreen = Color(red: 0.24, green: 0.82, blue: 0.56)
    static let labRed = Color(red: 1.0, green: 0.35, blue: 0.39)
    static let labOrange = Color(red: 1.0, green: 0.66, blue: 0.28)
}

import AppKit
import SwiftUI

struct LiveChecksView: View {
    let model: AppModel
    let configuration: ConfigurationStore
    let audioBridge: OBSSystemAudioBridge
    let microphone: MicrophoneMonitor
    let replay: ReplayBuffer
    var compact = false

    private enum Health {
        case ok, waiting, error

        var color: Color {
            switch self {
            case .ok: .green
            case .waiting: .yellow
            case .error: .red
            }
        }

        var label: String {
            switch self {
            case .ok: "OK"
            case .waiting: "Waiting or inactive"
            case .error: "Error"
            }
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: compact ? 5 : 10) {
                check("Capture", model.status.title, captureHealth)
                check("Video output", model.isShowingSourcePlaceholder ? "Source placeholder" : model.hasFrame ? "Ready" : "Waiting for frames",
                      model.isShowingSourcePlaceholder ? .waiting : model.hasFrame ? .ok : captureHealth == .error ? .error : .waiting)
                check("Frame skips", model.recentRenderSkips > 0 ? "\(model.recentRenderSkips) recently" : model.hasActiveStream ? "None recently" : "Idle",
                      model.hasActiveStream && model.recentRenderSkips == 0 ? .ok : .waiting)
                check("Privacy", model.isEmergencyPrivacyShieldActive ? "Output hidden" : model.privacyProtectionAvailable ? "Ready" : "Unavailable",
                      !model.privacyProtectionAvailable ? .error : model.isEmergencyPrivacyShieldActive ? .waiting : .ok)
                check("OBS video", model.syphonClientConnected ? "Connected" : model.isSyphonPublishing ? "Waiting for an OBS client" : "Off",
                      model.syphonClientConnected ? .ok : .waiting)
                check("OBS audio", model.outputsSystemAudioToOBS ? audioBridge.hasError || !audioBridge.isActive ? audioBridge.status : "Ready" : "Off",
                      model.outputsSystemAudioToOBS && audioBridge.hasError ? .error : audioBridge.isActive ? .ok : .waiting)
                check("Mic monitoring", microphone.errorMessage ?? (microphone.isRunning ? "Listening" : "Off"),
                      microphone.errorMessage != nil ? .error : microphone.isRunning ? .ok : .waiting)
                sourceChecks()
                if replay.isEnabled {
                    check("Replay clips", replay.errorMessage ?? (replay.isSaving ? "Saving" : replay.bufferedSeconds > 0 ? "Buffer ready" : "Waiting for video"),
                          replay.errorMessage != nil ? .error : replay.bufferedSeconds > 0 ? .ok : .waiting)
                }
            }
        }
    }

    private var captureHealth: Health {
        if model.status == .failed { return .error }
        return model.hasActiveStream && model.frameBuffer.latest.pixelBuffer != nil
            && model.frameBuffer.latest.metadata?.unavailableDisplays.isEmpty != false ? .ok : .waiting
    }

    @ViewBuilder
    private func sourceChecks() -> some View {
        let scene = configuration.scene
        let frames = model.liveOverlaySources.snapshot()
        if scene.webcam.enabled || scene.webcamOnly {
            let error = model.liveOverlaySources.cameraPreview(for: nil).1
            check("Main camera", frames.camera != nil ? "Ready" : error ?? "Waiting",
                  frames.camera != nil ? .ok : error != nil ? .error : .waiting)
        }
        ForEach(scene.additionalCameras.filter { $0.layout.enabled }) { camera in
            let error = model.liveOverlaySources.cameraPreview(for: camera.source).1
            let ready = frames.cameraFrames[camera.source] != nil
            check(camera.name, ready ? "Ready" : error ?? "Waiting", ready ? .ok : error != nil ? .error : .waiting)
        }
        ForEach(scene.webOverlays.filter(\.enabled)) { overlay in
            let ready = frames.webImages[overlay.id] != nil
            let error = frames.webErrors[overlay.id] ?? (overlay.sourceURL == nil ? "Enter a valid URL" : nil)
            check(overlay.name, ready ? "Ready" : error ?? "Waiting for content", ready ? .ok : error != nil ? .error : .waiting)
        }
    }

    private func check(_ title: String, _ detail: String, _ health: Health) -> some View {
        HStack(spacing: 6) {
            Circle().fill(health.color).frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(title).fontWeight(.medium).lineLimit(1)
            Spacer(minLength: 4)
            Text(detail).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.system(size: compact ? 11 : 13))
        .help(detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(health.label), \(detail)")
    }
}

struct LiveChecksWindow: View {
    let model: AppModel
    @AppStorage("screenMotionLab.liveChecksAlwaysOnTop") private var alwaysOnTop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Toggle("Always on top", isOn: $alwaysOnTop)
                .toggleStyle(.checkbox)
                .font(.system(size: 11))
                .padding(.horizontal, 8)
            Divider()
            ScrollView {
                LiveChecksView(model: model, configuration: model.configurationStore,
                               audioBridge: model.obsSystemAudioBridge, microphone: model.microphoneMonitor,
                               replay: model.replayBuffer, compact: true)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 5)
            }
        }
        .padding(.top, 4)
        .frame(minWidth: 180, minHeight: 70)
        .background { PreviewWindowLevel(isOnTop: alwaysOnTop).frame(width: 0, height: 0) }
    }
}

struct MicrophoneMonitorControls: View {
    let model: AppModel
    @ObservedObject var monitor: MicrophoneMonitor
    @ObservedObject var configuration: ConfigurationStore

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Picker("Input", selection: $configuration.scene.microphoneDeviceID) {
                    Text("System default").tag(String?.none)
                    ForEach(model.availableMicrophones) { device in
                        Text(device.name).tag(Optional(device.id))
                    }
                }
                Button(monitor.isRunning || monitor.isStarting ? "Stop listening" : "Listen to microphone") {
                    if monitor.isRunning || monitor.isStarting {
                        monitor.stop()
                    } else {
                        Task { await model.startMicrophoneMonitoring() }
                    }
                }
            }
            Picker("Listen on", selection: Binding(
                get: { monitor.selectedOutputUID },
                set: { monitor.selectOutput($0) }
            )) {
                Text("System default").tag(String?.none)
                ForEach(monitor.outputDevices) { device in
                    Text(device.name).tag(Optional(device.id))
                }
                if let uid = monitor.selectedOutputUID, !monitor.outputDevices.contains(where: { $0.id == uid }) {
                    Text("Previously selected output is unavailable").tag(Optional(uid))
                }
            }
            .disabled(monitor.isStarting)
            Slider(value: $monitor.volume, in: 0...1) { Text("Listening volume") }
                .disabled(!monitor.isRunning)
            Text(monitor.errorMessage ?? "Use headphones to avoid feedback. Listening stops when you leave Audio.")
                .font(.system(size: 11))
                .foregroundStyle(monitor.errorMessage == nil ? Color.secondary : Color.red)
        }
        .onAppear { monitor.refreshOutputDevices() }
        .onDisappear { monitor.stop() }
    }
}

struct ReplaySettingsControls: View {
    @ObservedObject var replay: ReplayBuffer
    var editShortcut: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Keep a replay buffer", isOn: $replay.isEnabled)
                .toggleStyle(.switch)
            Stepper("Clip length: \(replay.minutes) min", value: $replay.minutes, in: 1...15)
                .disabled(!replay.isEnabled)
            HStack {
                Button("Save clip") { Task { await replay.save() } }
                    .disabled(!replay.isEnabled || replay.isSaving)
                Button("Set keyboard shortcut", action: editShortcut)
                if let url = replay.savedURL {
                    Button("Reveal clip") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }
            if let error = replay.errorMessage {
                Text(error).foregroundStyle(.red).font(.system(size: 11))
            } else if replay.isEnabled {
                Text(replay.isSaving ? "Saving clip…" : "\(replay.bufferedSeconds) seconds buffered · Movies/Screen Motion Lab Clips")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

import AppKit
import SwiftUI

struct PreviewWindowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var configuration: ConfigurationStore
    let applicationDelegate: ScreenMotionLabApplicationDelegate
    @Environment(\.openWindow) private var openWindow
    @AppStorage("screenMotionLab.preview.alwaysOnTop") private var alwaysOnTop = false
    @AppStorage("screenMotionLab.preview.showDiagnostics") private var showDiagnostics = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Circle().fill(model.isCapturing ? Color.green : Color.gray).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.isPreviewPaused ? "PREVIEW PAUSED" : model.isCapturing ? "LIVE OUTPUT PREVIEW" : "OUTPUT PREVIEW")
                        .font(.system(size: 10, weight: .bold, design: .rounded)).tracking(1.1)
                    Text(model.isCaptureOutputStopped ? "Output stopped" : model.isCapturing ? model.sourceName : "Select a source from the main window")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text("\(model.outputFrameRate) FPS  ·  \(model.outputSize)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                Menu {
                    Toggle("Always on top", isOn: $alwaysOnTop)
                    Toggle("Show diagnostics", isOn: $showDiagnostics)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .help("Preview options")
                Button {
                    model.isPreviewPaused.toggle()
                } label: {
                    Image(systemName: model.isPreviewPaused ? "play.fill" : "pause.fill")
                }
                .buttonStyle(.bordered)
                .disabled(!model.isPreviewPaused && !model.isCapturing && !model.isShowingSourcePlaceholder)
                .help(model.isPreviewPaused ? "Resume preview" : "Pause preview")
                .accessibilityLabel(model.isPreviewPaused ? "Resume preview" : "Pause preview")
                Button {
                    Task { await model.stopCapture() }
                } label: {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(.bordered)
                .disabled(!model.canStopCaptureOutput)
                .help("Stop output and send black video with no audio to OBS")
                .accessibilityLabel("Stop output")
                Button {
                    model.toggleEmergencyPrivacyShield()
                } label: {
                    Image(systemName: model.isEmergencyPrivacyShieldActive ? "play.fill" : "eye.slash.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(model.isEmergencyPrivacyShieldActive ? Color.labGreen : Color.labRed)
                .disabled(model.isEmergencyPrivacyShieldActive && !model.privacyProtectionAvailable)
                .help(model.isEmergencyPrivacyShieldActive ? "Resume output" : "Hide output immediately")
                Button {
                    applicationDelegate.openDashboard { openWindow(id: "dashboard") }
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                .help("Open Screen Motion Lab controls")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color.labSidebar)

            ZStack {
                Color.black
                if !model.isPreviewPaused && !model.isCaptureOutputStopped {
                    MetalPreviewView(
                        frameBuffer: model.outputFrameBuffer,
                        colorSpace: model.outputColorSpace,
                        maximumFrameRate: configuration.scene.previewFrameRate,
                        quality: configuration.scene.previewQuality
                    )
                }
                if !model.isPreviewPaused && !model.isCaptureOutputStopped && !model.hasFrame {
                    VStack(spacing: 12) {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(.white.opacity(0.7))
                        Text(model.isCapturing ? "Waiting for capture frames" : "Live preview is ready")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(model.isCapturing ? "The preview will appear as soon as a valid frame arrives." : "Choose a display or a window to begin.")
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.72))
                    }
                    .multilineTextAlignment(.center)
                    .padding(25)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                }
                if showDiagnostics {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("LIVE DIAGNOSTICS")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(.white.opacity(0.65))
                        Text("State: \(model.status.title)")
                        Text("Capture \(model.frameRate) FPS · Render \(model.outputFrameRate) FPS")
                        Text("Render skipped \(model.droppedRenderFrames) source frames")
                        Text("Frame age \(model.frameLatencyMilliseconds.map { "\(Int($0.rounded())) ms" } ?? "—") · \(model.outputSize)")
                    }
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(12)
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(minWidth: 640, minHeight: 380)
        .background(Color.black)
        .background {
            PreviewWindowLevel(isOnTop: alwaysOnTop)
                .frame(width: 0, height: 0)
        }
    }
}

struct WindowPinToggle: View {
    @Binding var isPinned: Bool

    var body: some View {
        Toggle(isOn: $isPinned) {
            Image(systemName: isPinned ? "pin.fill" : "pin")
                .font(.system(size: 11, weight: .medium))
        }
        .toggleStyle(.button)
        .controlSize(.mini)
        .help("Always on top")
        .accessibilityLabel("Always on top")
    }
}

struct PreviewWindowLevel: NSViewRepresentable {
    let isOnTop: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        updateWindowLevel(for: view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        updateWindowLevel(for: view)
    }

    private func updateWindowLevel(for view: NSView) {
        let requestedLevel = isOnTop ? NSWindow.Level.floating : .normal
        DispatchQueue.main.async {
            guard let window = view.window, window.level != requestedLevel else { return }
            window.level = requestedLevel
        }
    }
}

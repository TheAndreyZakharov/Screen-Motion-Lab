import AppKit
import AVFoundation
import CoreVideo
import WebKit

/// Keeps capture and browser content independent from ScreenCaptureKit. The renderer
/// reads immutable snapshots; no WebKit or capture-session work runs on its queue.
final class LiveOverlaySources: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Snapshot {
        let camera: CVPixelBuffer?
        let webImages: [UUID: CGImage]
    }

    private let lock = NSLock()
    private let sessionQueue = DispatchQueue(label: "com.screenmotionlab.webcam.session")
    private let videoQueue = DispatchQueue(label: "com.screenmotionlab.webcam.frames")
    let session = AVCaptureSession()
    private var cameraFrame: CVPixelBuffer?
    private var webImages: [UUID: CGImage] = [:]
    private var webViews: [UUID: WKWebView] = [:]
    private var webURLs: [UUID: String] = [:]
    private var webHostWindow: NSWindow?
    private var snapshotTimer: Timer?
    private var selectedDeviceID: String?
    var onCameraFrame: ((CVPixelBuffer) -> Void)?
    var onContentChanged: (() -> Void)?
    var onCameraAccessDenied: (() -> Void)?
    var onCameraUnavailable: (() -> Void)?

    static var cameras: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        ).devices.filter { $0.isConnected }
    }

    func snapshot() -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        return Snapshot(camera: cameraFrame, webImages: webImages)
    }

    /// Call on the main actor. The camera prompt appears only after enabling it.
    func configure(scene: SceneConfiguration) {
        let webcam = scene.webcam
        let needsCamera = webcam.enabled || scene.webcamOnly
        if needsCamera {
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: startCamera(deviceID: webcam.deviceID)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                    if allowed { self?.startCamera(deviceID: webcam.deviceID) }
                    else { DispatchQueue.main.async { self?.onCameraAccessDenied?() } }
                }
            default:
                stopCamera()
                onCameraAccessDenied?()
            }
        } else {
            stopCamera()
        }
        configureWebViews(scene: scene)
    }

    private func startCamera(deviceID: String?) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning && self.selectedDeviceID == deviceID { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .high
            self.session.inputs.forEach { self.session.removeInput($0) }
            self.session.outputs.forEach { self.session.removeOutput($0) }
            let camera = Self.cameras.first(where: { $0.uniqueID == deviceID }) ?? Self.cameras.first
            if camera == nil {
                DispatchQueue.main.async { [weak self] in self?.onCameraUnavailable?() }
            }
            if let camera,
               let input = try? AVCaptureDeviceInput(device: camera),
               self.session.canAddInput(input) {
                self.session.addInput(input)
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.setSampleBufferDelegate(self, queue: self.videoQueue)
                if self.session.canAddOutput(output) { self.session.addOutput(output) }
                self.selectedDeviceID = deviceID
            }
            self.session.commitConfiguration()
            if !self.session.isRunning && !self.session.inputs.isEmpty { self.session.startRunning() }
        }
    }

    private func stopCamera() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
            self.selectedDeviceID = nil
            self.lock.lock()
            self.cameraFrame = nil
            self.lock.unlock()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock()
        cameraFrame = buffer
        lock.unlock()
        onCameraFrame?(buffer)
        onContentChanged?()
    }

    private func configureWebViews(scene: SceneConfiguration) {
        let overlays = scene.webOverlays
        let valid = overlays.filter { overlay in
            guard overlay.enabled, let url = URL(string: overlay.url), let scheme = url.scheme?.lowercased() else { return false }
            return scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1"].contains(url.host ?? ""))
        }
        if !valid.isEmpty && webHostWindow == nil {
            let host = NSWindow(
                contentRect: CGRect(x: -10000, y: -10000, width: 1200, height: 1200),
                styleMask: [.borderless], backing: .buffered, defer: false
            )
            host.isOpaque = false
            host.backgroundColor = .clear
            host.hasShadow = false
            host.sharingType = .none
            host.alphaValue = 0.01
            host.orderFront(nil)
            webHostWindow = host
        }
        let IDs = Set(valid.map(\.id))
        for id in webViews.keys where !IDs.contains(id) {
            webViews[id]?.stopLoading()
            webViews[id] = nil
            webURLs[id] = nil
            lock.lock(); webImages[id] = nil; lock.unlock()
        }
        for overlay in valid {
            let view = webViews[overlay.id] ?? WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
            view.underPageBackgroundColor = .clear
            let outputWidth = max(CGFloat(scene.outputWidth) * CGFloat(overlay.width), 160)
            let outputHeight = max(CGFloat(scene.outputHeight) * CGFloat(overlay.height), 160)
            let scale = min(1, 1200 / max(outputWidth, outputHeight))
            view.frame = CGRect(x: 0, y: 0, width: outputWidth * scale, height: outputHeight * scale)
            if view.superview == nil { webHostWindow?.contentView?.addSubview(view) }
            webViews[overlay.id] = view
            if webURLs[overlay.id] != overlay.url, let url = URL(string: overlay.url) {
                webURLs[overlay.id] = overlay.url
                view.load(URLRequest(url: url))
            }
        }
        if valid.isEmpty {
            snapshotTimer?.invalidate()
            snapshotTimer = nil
            webHostWindow?.orderOut(nil)
            webHostWindow = nil
        } else if snapshotTimer == nil {
            snapshotTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                self?.snapshotWebViews()
            }
        }
    }

    private func snapshotWebViews() {
        for (id, view) in webViews {
            view.takeSnapshot(with: nil) { [weak self] image, _ in
                guard let self, let image,
                      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                self.lock.lock()
                self.webImages[id] = cgImage
                self.lock.unlock()
                self.onContentChanged?()
            }
        }
    }

    func stop() {
        snapshotTimer?.invalidate()
        snapshotTimer = nil
        webViews.values.forEach { $0.stopLoading() }
        webViews.removeAll()
        webURLs.removeAll()
        webHostWindow?.orderOut(nil)
        webHostWindow = nil
        stopCamera()
    }
}

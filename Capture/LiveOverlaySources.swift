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
    private var webURLs: [UUID: URL] = [:]
    private var pendingWebSnapshots: Set<UUID> = []
    private let webPolicy = OverlayWebPolicy()
    private var webHostWindow: NSWindow?
    private var snapshotTimer: Timer?
    private var selectedDeviceID: String?
    private var cameraRequested = false
    private var cameraPermissionPending = false
    private var requestedCameraDeviceID: String?
    private var usesCameraAsSource = false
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
        cameraRequested = webcam.enabled || scene.webcamOnly
        lock.withLock { usesCameraAsSource = scene.webcamOnly }
        configureCamera(deviceID: webcam.deviceID)
        configureWebViews(scene: scene)
    }

    private func configureCamera(deviceID: String?) {
        requestedCameraDeviceID = deviceID
        guard cameraRequested else { stopCamera(); return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startCamera(deviceID: deviceID)
        case .notDetermined:
            if !cameraPermissionPending {
                cameraPermissionPending = true
                AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.cameraPermissionPending = false
                        guard self.cameraRequested else { return }
                        if allowed { self.startCamera(deviceID: self.requestedCameraDeviceID) }
                        else { self.onCameraAccessDenied?() }
                    }
                }
            }
        default:
            stopCamera()
            onCameraAccessDenied?()
        }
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
        let cameraIsSource = usesCameraAsSource
        lock.unlock()
        if cameraIsSource { onCameraFrame?(buffer) }
        else { onContentChanged?() }
    }

    private func configureWebViews(scene: SceneConfiguration) {
        let valid = scene.webOverlays.compactMap { overlay -> (WebOverlayConfiguration, URL)? in
            guard overlay.enabled, let url = overlay.sourceURL else { return nil }
            return (overlay, url)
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
        let IDs = Set(valid.map { $0.0.id })
        for id in webViews.keys where !IDs.contains(id) {
            removeWebView(id: id)
        }
        for (overlay, url) in valid {
            if webURLs[overlay.id] != url { removeWebView(id: overlay.id) }
            let outputWidth = max(CGFloat(scene.outputWidth) * CGFloat(overlay.width), 160)
            let outputHeight = max(CGFloat(scene.outputHeight) * CGFloat(overlay.height), 160)
            let scale = min(1, 1200 / max(outputWidth, outputHeight))
            let frame = CGRect(x: 0, y: 0, width: outputWidth * scale, height: outputHeight * scale)
            if let view = webViews[overlay.id] {
                if view.frame != frame { view.frame = frame }
                continue
            }
            let view = WKWebView(frame: frame)
            view.underPageBackgroundColor = .clear
            view.navigationDelegate = webPolicy
            view.uiDelegate = webPolicy
            webHostWindow?.contentView?.addSubview(view)
            webViews[overlay.id] = view
            webURLs[overlay.id] = url
            view.load(URLRequest(url: url))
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

    private func removeWebView(id: UUID) {
        let view = webViews.removeValue(forKey: id)
        view?.stopLoading()
        view?.removeFromSuperview()
        webURLs[id] = nil
        pendingWebSnapshots.remove(id)
        lock.withLock { webImages[id] = nil }
    }

    private func snapshotWebViews() {
        for (id, view) in webViews {
            guard pendingWebSnapshots.insert(id).inserted else { continue }
            view.takeSnapshot(with: nil) { [weak self, weak view] image, _ in
                guard let self, let view, self.webViews[id] === view else { return }
                self.pendingWebSnapshots.remove(id)
                guard let image,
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
        for id in webViews.keys { removeWebView(id: id) }
        webHostWindow?.orderOut(nil)
        webHostWindow = nil
        cameraRequested = false
        lock.withLock { usesCameraAsSource = false }
        stopCamera()
    }
}

private final class OverlayWebPolicy: NSObject, WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let frame = action.targetFrame, let url = action.request.url, !action.shouldPerformDownload else {
            decisionHandler(.cancel)
            return
        }
        let allowedInlineFrame = !frame.isMainFrame && ["about", "blob", "data"].contains(url.scheme ?? "")
        decisionHandler(allowedInlineFrame || WebOverlayConfiguration.isAllowedSourceURL(url) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let allowedURL = !response.isForMainFrame
            || response.response.url.map(WebOverlayConfiguration.isAllowedSourceURL) == true
        decisionHandler(allowedURL && response.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}

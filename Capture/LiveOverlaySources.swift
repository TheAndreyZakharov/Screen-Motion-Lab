import AppKit
import AVFoundation
import CoreVideo
import ScreenCaptureKit
import WebKit

/// Captures each distinct camera device or window once, independently of its layout.
final class LiveOverlaySources {
    struct Snapshot {
        let camera: CVPixelBuffer?
        let cameraFrames: [CameraOverlaySource: CVPixelBuffer]
        let webImages: [UUID: CGImage]
        let webErrors: [UUID: String]
    }

    private let lock = NSLock()
    private let sessionQueue = DispatchQueue(label: "com.screenmotionlab.camera.sessions", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.screenmotionlab.camera.frames", qos: .userInteractive)
    // Device sessions and their start/stop operations belong to sessionQueue.
    private var deviceCaptures: [String: DeviceCameraCapture] = [:]
    // Window capture configuration belongs to the main actor.
    private var windowCaptures: [CameraWindowSource: WindowCameraCapture] = [:]
    private var windowLookupTask: Task<Void, Never>?
    private var wantedWindows: Set<CameraWindowSource> = []
    private var windowLookupRevision = 0
    private var activeTokens: [CameraOverlaySource: UUID] = [:]
    private var wantedDeviceIDs: Set<String> = []
    private var cameraFrames: [CameraOverlaySource: CVPixelBuffer] = [:]
    private var cameraErrors: [CameraOverlaySource: String] = [:]
    private var primaryKey: CameraOverlaySource?
    private var usesCameraAsSource = false
    private var requestedWebcam: WebcamConfiguration?
    private var requestedDevices: Set<String> = []
    private var cameraPermissionPending = false

    private var webImages: [UUID: CGImage] = [:]
    private var webErrors: [UUID: String] = [:]
    private var webViews: [UUID: WKWebView] = [:]
    private var webURLs: [UUID: URL] = [:]
    private var pendingWebSnapshots: [UUID: UUID] = [:]
    private var readyWebViews: Set<UUID> = []
    private var webRetryCount: [UUID: Int] = [:]
    private var webRetries: [UUID: Task<Void, Never>] = [:]
    private var failedWebSnapshots: [UUID: Int] = [:]
    private let webPolicy = OverlayWebPolicy()
    private var webHostWindow: NSWindow?
    private var snapshotTimer: Timer?
    var onCameraFrame: ((CVPixelBuffer) -> Void)?
    var onContentChanged: (() -> Void)?
    var onCameraAccessDenied: (() -> Void)?
    var onCameraUnavailable: (() -> Void)?

    static var cameras: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        ).devices.filter { $0.isConnected && $0.localizedName != "Screen Motion Lab Camera" }
    }

    func snapshot() -> Snapshot {
        lock.withLock {
            Snapshot(camera: primaryKey.flatMap { cameraFrames[$0] }, cameraFrames: cameraFrames, webImages: webImages, webErrors: webErrors)
        }
    }

    func cameraPreview(for source: CameraOverlaySource?) -> (CVPixelBuffer?, String?) {
        lock.withLock {
            guard let key = source ?? primaryKey else { return (nil, nil) }
            return (cameraFrames[key], cameraErrors[key])
        }
    }

    @MainActor
    func configure(scene: SceneConfiguration, blockedBundles: Set<String>, retryWindows: Bool = false) {
        let enabled = scene.additionalCameras.filter { $0.layout.enabled }
        requestedWebcam = scene.webcam.enabled || scene.webcamOnly ? scene.webcam : nil
        requestedDevices = Set(enabled.compactMap {
            if case .device(let id) = $0.source { return id }
            return nil
        })
        lock.withLock { usesCameraAsSource = scene.webcamOnly }
        configureDevices()

        let excludedIDs = Set(scene.trackedWindows.filter(\.isPrivate).map(\.id))
        let windows = Set(enabled.compactMap { layer -> CameraWindowSource? in
            guard case .window(let window) = layer.source,
                  !excludedIDs.contains(window.windowID), !blockedBundles.contains(window.bundleIdentifier),
                  window.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
            return window
        })
        configureWindows(windows, retry: retryWindows)
        configureWebViews(scene: scene)
    }

    @MainActor
    func refreshDevices() {
        configureDevices()
    }

    @MainActor
    private func configureDevices() {
        let hasRequests = requestedWebcam != nil || !requestedDevices.isEmpty
        let authorization = AVCaptureDevice.authorizationStatus(for: .video)
        guard hasRequests, authorization == .authorized else {
            lock.withLock {
                primaryKey = nil
                for id in requestedDevices {
                    cameraErrors[.device(id)] = "Allow camera access in System Settings."
                }
            }
            reconcileDevices([:])
            guard hasRequests else { return }
            if authorization == .notDetermined {
                guard !cameraPermissionPending else { return }
                cameraPermissionPending = true
                Task { @MainActor [weak self] in
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                    guard let self else { return }
                    self.cameraPermissionPending = false
                    self.configureDevices()
                }
            } else {
                onCameraAccessDenied?()
            }
            return
        }

        let devices = Self.cameras
        let deviceByID = Dictionary(devices.map { ($0.uniqueID, $0) }, uniquingKeysWith: { first, _ in first })
        let primaryDevice = requestedWebcam.flatMap { webcam in
            if let id = webcam.deviceID { return deviceByID[id] }
            let defaultID = AVCaptureDevice.default(for: .video)?.uniqueID
            return defaultID.flatMap { deviceByID[$0] } ?? devices.first
        }
        var desired = deviceByID.filter { requestedDevices.contains($0.key) }
        if let primaryDevice { desired[primaryDevice.uniqueID] = primaryDevice }
        lock.withLock {
            primaryKey = primaryDevice.map { .device($0.uniqueID) }
            for id in requestedDevices where desired[id] == nil {
                cameraErrors[.device(id)] = "Camera disconnected or unavailable."
            }
        }
        if requestedWebcam != nil, primaryDevice == nil { onCameraUnavailable?() }
        reconcileDevices(desired)
        onContentChanged?()
    }

    private func reconcileDevices(_ desired: [String: AVCaptureDevice]) {
        lock.withLock {
            wantedDeviceIDs = Set(desired.keys)
            for key in Array(activeTokens.keys) {
                if case .device(let id) = key, !wantedDeviceIDs.contains(id) {
                    activeTokens[key] = nil
                    cameraFrames[key] = nil
                }
            }
        }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            for id in Array(self.deviceCaptures.keys) where desired[id] == nil {
                self.deviceCaptures.removeValue(forKey: id)?.stop()
            }
            for (id, device) in desired {
                let key = CameraOverlaySource.device(id)
                if let capture = self.deviceCaptures[id],
                   self.lock.withLock({ self.activeTokens[key] == capture.token }), capture.session.isRunning { continue }
                self.deviceCaptures.removeValue(forKey: id)?.stop()
                let capture = DeviceCameraCapture()
                let token = capture.token
                guard self.register(key, token: token) else { continue }
                capture.onFrame = { [weak self] frame in self?.receive(frame, key: key, token: token) }
                capture.onFailure = { [weak self] message in self?.fail(key, token: token, message: message) }
                if capture.start(device: device, queue: self.videoQueue) {
                    self.deviceCaptures[id] = capture
                } else {
                    self.fail(key, token: token, message: "Camera could not start. Check whether another app is using it.")
                }
            }
        }
    }

    @MainActor
    private func configureWindows(_ desired: Set<CameraWindowSource>, retry: Bool) {
        guard desired != wantedWindows || retry else { return }
        wantedWindows = desired
        windowLookupRevision += 1
        let revision = windowLookupRevision
        windowLookupTask?.cancel()
        windowLookupTask = nil
        for source in Array(windowCaptures.keys) {
            let failed = lock.withLock { cameraErrors[.window(source)] != nil }
            if !desired.contains(source) || (retry && failed) {
                lock.withLock {
                    activeTokens[.window(source)] = nil
                    cameraFrames[.window(source)] = nil
                    cameraErrors[.window(source)] = nil
                }
                windowCaptures.removeValue(forKey: source)?.stop()
            }
        }
        let missing = desired.subtracting(windowCaptures.keys)
        guard !missing.isEmpty else { onContentChanged?(); return }
        guard CGPreflightScreenCaptureAccess() else {
            lock.withLock {
                for source in missing { cameraErrors[.window(source)] = "Allow Screen Recording in System Settings." }
            }
            return
        }

        windowLookupTask = Task { @MainActor [weak self] in
            do {
                let catalog = try await WindowCatalogRequest.load(timeoutNanoseconds: 3_000_000_000)
                guard let self, !Task.isCancelled, self.windowLookupRevision == revision else { return }
                for source in missing {
                    let key = CameraOverlaySource.window(source)
                    guard let window = catalog.windows.first(where: {
                        $0.windowID == source.windowID && $0.owningApplication?.processID == source.processID
                            && $0.owningApplication?.bundleIdentifier == source.bundleIdentifier
                    }) else {
                        self.lock.withLock { self.cameraErrors[key] = "Window unavailable. Reconnect its regions to an open window." }
                        continue
                    }
                    let capture = WindowCameraCapture()
                    let token = capture.token
                    guard self.register(key, token: token) else { continue }
                    self.windowCaptures[source] = capture
                    capture.onFrame = { [weak self] frame in self?.receive(frame, key: key, token: token) }
                    capture.onFailure = { [weak self] message in self?.fail(key, token: token, message: message) }
                    capture.start(window: window, queue: self.videoQueue)
                }
            } catch {
                guard let self, !Task.isCancelled, self.windowLookupRevision == revision else { return }
                self.lock.withLock {
                    for source in missing { self.cameraErrors[.window(source)] = "Could not find the capture window." }
                }
            }
        }
    }

    @MainActor
    func refreshWindowDimensions(_ windows: [WindowDescriptor]) {
        for window in windows {
            guard let source = window.cameraSource else { continue }
            windowCaptures[source]?.updateSize(width: window.width, height: window.height)
        }
    }

    private func register(_ key: CameraOverlaySource, token: UUID) -> Bool {
        lock.withLock {
            if case .device(let id) = key, !wantedDeviceIDs.contains(id) { return false }
            activeTokens[key] = token
            cameraFrames[key] = nil
            cameraErrors[key] = nil
            return true
        }
    }

    private func receive(_ frame: CVPixelBuffer?, key: CameraOverlaySource, token: UUID) {
        let result: (accepted: Bool, primary: Bool) = lock.withLock {
            guard activeTokens[key] == token else { return (false, false) }
            if frame == nil, cameraFrames[key] == nil { return (false, false) }
            cameraFrames[key] = frame
            if frame != nil { cameraErrors[key] = nil }
            return (true, usesCameraAsSource && primaryKey == key)
        }
        guard result.accepted else { return }
        if result.primary, let frame { onCameraFrame?(frame) }
        else { onContentChanged?() }
    }

    private func fail(_ key: CameraOverlaySource, token: UUID, message: String) {
        let primary = lock.withLock {
            guard activeTokens[key] == token else { return false }
            activeTokens[key] = nil
            cameraFrames[key] = nil
            cameraErrors[key] = message
            return primaryKey == key
        }
        if primary { DispatchQueue.main.async { [weak self] in self?.onCameraUnavailable?() } }
        onContentChanged?()
    }

    private func configureWebViews(scene: SceneConfiguration) {
        webPolicy.onState = { [weak self] view, state in self?.updateWebState(view, state: state) }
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
        pendingWebSnapshots[id] = nil
        readyWebViews.remove(id)
        webRetries.removeValue(forKey: id)?.cancel()
        webRetryCount[id] = nil
        failedWebSnapshots[id] = nil
        lock.withLock {
            webImages[id] = nil
            webErrors[id] = nil
        }
    }

    private func updateWebState(_ view: WKWebView, state: OverlayWebPolicy.State) {
        guard let id = webViews.first(where: { $0.value === view })?.key else { return }
        switch state {
        case .ready:
            webRetryCount[id] = nil
            webRetries.removeValue(forKey: id)?.cancel()
            failedWebSnapshots[id] = nil
            readyWebViews.insert(id)
            lock.withLock { webErrors[id] = nil }
        case .loading:
            readyWebViews.remove(id)
            pendingWebSnapshots[id] = nil
            lock.withLock { webImages[id] = nil }
            onContentChanged?()
        case .failed(let message):
            readyWebViews.remove(id)
            pendingWebSnapshots[id] = nil
            lock.withLock {
                webImages[id] = nil
                webErrors[id] = message
            }
            onContentChanged?()
            guard webRetries[id] == nil, let url = webURLs[id] else { return }
            let attempt = min((webRetryCount[id] ?? 0) + 1, 5)
            webRetryCount[id] = attempt
            webRetries[id] = Task { @MainActor [weak self, weak view] in
                try? await Task.sleep(for: .seconds(1 << attempt))
                guard !Task.isCancelled, let self, let view, self.webViews[id] === view else { return }
                self.webRetries[id] = nil
                view.load(URLRequest(url: url))
            }
        }
    }

    private func snapshotWebViews() {
        for (id, view) in webViews where readyWebViews.contains(id) && pendingWebSnapshots[id] == nil {
            let token = UUID()
            pendingWebSnapshots[id] = token
            view.takeSnapshot(with: nil) { [weak self, weak view] image, _ in
                guard let self, let view, self.webViews[id] === view,
                      self.pendingWebSnapshots[id] == token else { return }
                self.pendingWebSnapshots[id] = nil
                guard let image,
                      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    let failures = min((self.failedWebSnapshots[id] ?? 0) + 1, 3)
                    let changed = self.failedWebSnapshots[id] != failures
                    self.failedWebSnapshots[id] = failures
                    if failures == 3 && changed {
                        self.lock.withLock {
                            self.webImages[id] = nil
                            self.webErrors[id] = "Could not render the browser source."
                        }
                        self.onContentChanged?()
                    }
                    return
                }
                self.failedWebSnapshots[id] = nil
                self.lock.withLock {
                    self.webImages[id] = cgImage
                    self.webErrors[id] = nil
                }
                self.onContentChanged?()
            }
        }
    }

    @MainActor
    func stop() {
        snapshotTimer?.invalidate()
        snapshotTimer = nil
        for id in webViews.keys { removeWebView(id: id) }
        webHostWindow?.orderOut(nil)
        webHostWindow = nil
        requestedWebcam = nil
        requestedDevices = []
        lock.withLock {
            activeTokens.removeAll()
            cameraFrames.removeAll()
            primaryKey = nil
            usesCameraAsSource = false
        }
        configureWindows([], retry: true)
        reconcileDevices([:])
    }
}

private final class DeviceCameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let token = UUID()
    let session = AVCaptureSession()
    private var errorObserver: NSObjectProtocol?
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onFailure: ((String) -> Void)?

    func start(device: AVCaptureDevice, queue: DispatchQueue) -> Bool {
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return false }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
        session.addInput(input)
        let canAddOutput = session.canAddOutput(output)
        if canAddOutput { session.addOutput(output) }
        session.commitConfiguration()
        guard canAddOutput else { return false }
        errorObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
        ) { [weak self] notification in
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? Error
            self?.onFailure?(error?.localizedDescription ?? "Camera stopped.")
        }
        session.startRunning()
        if !session.isRunning { stop() }
        return session.isRunning
    }

    func stop() {
        if let errorObserver { NotificationCenter.default.removeObserver(errorObserver) }
        errorObserver = nil
        if session.isRunning { session.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if let frame = sampleBuffer.imageBuffer { onFrame?(frame) }
    }
}

private final class WindowCameraCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    let token = UUID()
    var onFrame: ((CVPixelBuffer?) -> Void)?
    var onFailure: ((String) -> Void)?
    // Only lifecycle methods on the main actor access this state.
    private var stream: SCStream?
    private var operation: Task<Void, Never>?
    private var size = CGSize.zero
    private var requestedSize = CGSize.zero
    private var ready = false

    @MainActor
    func start(window: SCWindow, queue: DispatchQueue) {
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let scale = CGFloat(max(filter.pointPixelScale, 1))
        let dimensions = Self.captureSize(width: window.frame.width * scale, height: window.frame.height * scale)
        size = dimensions
        requestedSize = dimensions
        self.scale = scale
        let stream = SCStream(filter: filter, configuration: Self.configuration(size: dimensions), delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        } catch {
            onFailure?(error.localizedDescription)
            return
        }
        self.stream = stream
        operation = Task { @MainActor [weak self] in
            do {
                try await stream.startCapture()
                guard let self, self.stream === stream else { try? await stream.stopCapture(); return }
                self.operation = nil
                self.ready = true
                self.applySizeIfNeeded()
            } catch {
                guard let self, self.stream === stream else { return }
                self.operation = nil
                self.stream = nil
                self.onFailure?(error.localizedDescription)
            }
        }
    }

    private var scale: CGFloat = 1

    @MainActor
    func updateSize(width: Int, height: Int) {
        requestedSize = Self.captureSize(width: CGFloat(width) * scale, height: CGFloat(height) * scale)
        applySizeIfNeeded()
    }

    @MainActor
    private func applySizeIfNeeded() {
        guard ready, operation == nil, let stream, requestedSize != size else { return }
        let next = requestedSize
        operation = Task { @MainActor [weak self] in
            let updated = (try? await stream.updateConfiguration(Self.configuration(size: next))) != nil
            guard let self, self.stream === stream else { return }
            self.operation = nil
            self.size = next
            if updated { self.applySizeIfNeeded() }
        }
    }

    @MainActor
    func stop() {
        guard let stream else { return }
        self.stream = nil
        if ready {
            let pending = operation
            Task {
                await pending?.value
                try? await stream.stopCapture()
            }
        }
        operation = nil
    }

    private static func captureSize(width: CGFloat, height: CGFloat) -> CGSize {
        let factor = min(1, 2560 / max(width, height, 1))
        return CGSize(width: max(2, Int(width * factor) & ~1), height: max(2, Int(height * factor) & ~1))
    }

    private static func configuration(size: CGSize) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.queueDepth = 3
        configuration.showsCursor = false
        configuration.capturesAudio = false
        configuration.ignoreShadowsSingleWindow = true
        configuration.ignoreGlobalClipSingleWindow = true
        return configuration
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let value = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: value) else { return }
        switch status {
        case .complete: if let frame = sampleBuffer.imageBuffer { onFrame?(frame) }
        case .blank, .suspended, .stopped: onFrame?(nil)
        default: break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onFailure?(error.localizedDescription)
    }
}

private final class OverlayWebPolicy: NSObject, WKNavigationDelegate, WKUIDelegate {
    enum State {
        case loading, ready, failed(String)
    }
    var onState: ((WKWebView, State) -> Void)?

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        onState?(webView, .loading)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onState?(webView, .ready)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reportFailure(webView, error: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        reportFailure(webView, error: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        onState?(webView, .failed("Browser source stopped. Reconnecting…"))
    }

    private func reportFailure(_ webView: WKWebView, error: Error) {
        let failure = error as NSError
        guard failure.domain != NSURLErrorDomain || failure.code != NSURLErrorCancelled else { return }
        onState?(webView, .failed("Browser source could not load. Reconnecting…"))
    }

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
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
            onState?(webView, .failed("Browser source returned HTTP \(http.statusCode). Reconnecting…"))
            decisionHandler(.cancel)
            return
        }
        decisionHandler(allowedURL && response.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}

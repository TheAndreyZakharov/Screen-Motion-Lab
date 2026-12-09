import CoreGraphics
import Foundation

enum OverlayAnchor: String, CaseIterable, Codable, Identifiable {
    case topLeft, topCenter, topRight, middleLeft, middleRight, bottomLeft, bottomCenter, bottomRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .topLeft: "Top left"
        case .topCenter: "Top center"
        case .topRight: "Top right"
        case .middleLeft: "Left center"
        case .middleRight: "Right center"
        case .bottomLeft: "Bottom left"
        case .bottomCenter: "Bottom center"
        case .bottomRight: "Bottom right"
        }
    }
    var normalizedPoint: CGPoint {
        let x: CGFloat = switch self {
        case .topLeft, .middleLeft, .bottomLeft: 0
        case .topCenter, .bottomCenter: 0.5
        case .topRight, .middleRight, .bottomRight: 1
        }
        let y: CGFloat = switch self {
        case .topLeft, .topCenter, .topRight: 0
        case .middleLeft, .middleRight: 0.5
        case .bottomLeft, .bottomCenter, .bottomRight: 1
        }
        return CGPoint(x: x, y: y)
    }
}

enum WebcamShape: String, CaseIterable, Codable, Identifiable {
    case original, square, rounded, circle, star
    var id: String { rawValue }
    var title: String { self == .original ? "Original" : rawValue.capitalized }
    var shaderValue: UInt32 {
        switch self {
        case .original: 0
        case .square: 0
        case .rounded: 1
        case .circle: 2
        case .star: 3
        }
    }
}

enum PrivacyCoverTarget: String, CaseIterable, Codable, Identifiable {
    case screen, cameras, output

    var id: String { rawValue }
    var title: String {
        switch self {
        case .screen: "Screen only"
        case .cameras: "Cameras only"
        case .output: "Entire output"
        }
    }
}

struct WebcamConfiguration: Codable, Equatable {
    static let minimumCropSpan: Float = 0.05
    var enabled = false
    var deviceID: String?
    var anchor: OverlayAnchor = .bottomRight
    // Optional so existing local profiles keep decoding after free placement was added.
    var positionXPreference: Float?
    var positionYPreference: Float?
    var shape: WebcamShape = .original
    var maximumWidth: Float = 0.27
    var minimumWidthPreference: Float?
    // Optional preferences preserve profiles created by earlier local builds.
    var adaptsSizePreference: Bool?
    var isBlurredPreference: Bool?
    var cropLeftPreference: Float?
    var cropRightPreference: Float?
    var cropTopPreference: Float?
    var cropBottomPreference: Float?
    var zoom: Float = 1
    var focusX: Float = 0.5
    var focusY: Float = 0.45
    var faceGuideEnabled = true

    var minimumWidth: Float {
        get { minimumWidthPreference ?? 0.12 }
        set { minimumWidthPreference = newValue }
    }

    var adaptsSize: Bool {
        get { adaptsSizePreference ?? true }
        set { adaptsSizePreference = newValue }
    }
    var isBlurred: Bool {
        get { isBlurredPreference ?? false }
        set { isBlurredPreference = newValue }
    }
    var cropLeft: Float {
        get { cropLeftPreference ?? 0 }
        set { cropLeftPreference = newValue }
    }
    var cropRight: Float {
        get { cropRightPreference ?? 0 }
        set { cropRightPreference = newValue }
    }
    var cropTop: Float {
        get { cropTopPreference ?? 0 }
        set { cropTopPreference = newValue }
    }
    var cropBottom: Float {
        get { cropBottomPreference ?? 0 }
        set { cropBottomPreference = newValue }
    }

    var position: CGPoint {
        CGPoint(x: CGFloat(positionXPreference ?? Float(anchor.normalizedPoint.x)),
                y: CGFloat(positionYPreference ?? Float(anchor.normalizedPoint.y)))
    }

    mutating func place(at point: CGPoint) {
        positionXPreference = Float(min(max(point.x, 0), 1))
        positionYPreference = Float(min(max(point.y, 0), 1))
    }

    func sourceCrop(cameraAspect: CGFloat) -> CGRect {
        let base = CGRect(x: CGFloat(cropLeft), y: CGFloat(cropTop),
                          width: 1 - CGFloat(cropLeft + cropRight),
                          height: 1 - CGFloat(cropTop + cropBottom))
        let baseAspect = cameraAspect * base.width / max(base.height, 0.0001)
        let fitWidth = shape == .original ? CGFloat(1) : min(1, 1 / max(baseAspect, 0.0001))
        let fitHeight = shape == .original ? CGFloat(1) : min(1, baseAspect)
        let cropWidth = base.width * fitWidth / CGFloat(zoom)
        let cropHeight = base.height * fitHeight / CGFloat(zoom)
        return CGRect(x: min(max(CGFloat(focusX) - cropWidth / 2, base.minX), base.maxX - cropWidth),
                      y: min(max(CGFloat(focusY) - cropHeight / 2, base.minY), base.maxY - cropHeight),
                      width: cropWidth, height: cropHeight)
    }

    mutating func normalize(outputAspect: Float) {
        let maximumCanvasWidth = max(0.08, min(0.6, 0.82 / outputAspect))
        maximumWidth = min(max(maximumWidth, 0.08), maximumCanvasWidth)
        minimumWidth = min(max(minimumWidth, 0.05), maximumWidth)
        cropLeft = min(max(cropLeft, 0), 1 - Self.minimumCropSpan)
        cropRight = min(max(cropRight, 0), 1 - Self.minimumCropSpan - cropLeft)
        cropTop = min(max(cropTop, 0), 1 - Self.minimumCropSpan)
        cropBottom = min(max(cropBottom, 0), 1 - Self.minimumCropSpan - cropTop)
        zoom = min(max(zoom, 1), 4)
        focusX = min(max(focusX, 0), 1)
        focusY = min(max(focusY, 0), 1)
        if let x = positionXPreference { positionXPreference = min(max(x, 0), 1) }
        if let y = positionYPreference { positionYPreference = min(max(y, 0), 1) }
    }

    func presentationSize(width: CGFloat, outputAspect: CGFloat, sourceAspect: CGFloat) -> CGSize {
        let crop = sourceCrop(cameraAspect: sourceAspect)
        let aspect = sourceAspect * crop.width / max(crop.height, 0.0001)
        let height = width * outputAspect / max(aspect, 0.0001)
        let scale = min(1, 0.95 / max(height, 0.0001))
        return CGSize(width: width * scale, height: height * scale)
    }

    func placementRect(size: CGSize) -> CGRect {
        let margin: CGFloat = 0.025
        return CGRect(x: min(max(position.x - size.width / 2, margin), 1 - margin - size.width),
                      y: min(max(position.y - size.height / 2, margin), 1 - margin - size.height),
                      width: size.width, height: size.height)
    }
}

struct CameraWindowSource: Hashable, Codable {
    let windowID: UInt32
    let processID: Int32
    let bundleIdentifier: String
}

enum CameraOverlaySource: Hashable, Codable {
    case device(String)
    case window(CameraWindowSource)
}

struct CameraOverlayLayer: Identifiable, Equatable, Codable {
    static let maximumCount = 16
    var id = UUID()
    var source: CameraOverlaySource
    var name: String
    var layout: WebcamConfiguration
}

struct WebOverlayConfiguration: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = "Chat"
    var url = ""
    var enabled = true
    var anchor: OverlayAnchor = .topRight
    var width: Float = 0.22
    var height: Float = 0.38
    var allowsOverlap = false
    // Optional coordinates keep browser sources from older local profiles decodable.
    var positionXPreference: Float?
    var positionYPreference: Float?

    var sourceURL: URL? {
        guard let url = URL(string: self.url.trimmingCharacters(in: .whitespacesAndNewlines)),
              Self.isAllowedSourceURL(url) else { return nil }
        return url
    }

    static func isAllowedSourceURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty, url.user == nil, url.password == nil else { return false }
        let scheme = url.scheme?.lowercased()
        return scheme == "https" || (scheme == "http" && (host == "localhost" || host == "127.0.0.1"))
    }

    var frameRect: CGRect {
        let size = CGSize(width: CGFloat(width), height: CGFloat(height))
        let anchorPoint = anchor.normalizedPoint
        let margin: CGFloat = 0.025
        let anchoredX = anchorPoint.x == 0 ? margin
            : (anchorPoint.x == 1 ? 1 - size.width - margin : (1 - size.width) / 2)
        let anchoredY = anchorPoint.y == 0 ? margin
            : (anchorPoint.y == 1 ? 1 - size.height - margin : (1 - size.height) / 2)
        let centerX = CGFloat(positionXPreference ?? Float(anchoredX + size.width / 2))
        let centerY = CGFloat(positionYPreference ?? Float(anchoredY + size.height / 2))
        return CGRect(x: min(max(centerX - size.width / 2, margin), 1 - margin - size.width),
                      y: min(max(centerY - size.height / 2, margin), 1 - margin - size.height),
                      width: size.width, height: size.height)
    }

    mutating func place(center: CGPoint) {
        positionXPreference = Float(center.x)
        positionYPreference = Float(center.y)
    }
}

enum SceneMode: String, CaseIterable, Codable, Identifiable {
    case screen
    case selectedWindowOnBackground

    var id: String { rawValue }

    var title: String {
        switch self {
        case .screen: "Screen"
        case .selectedWindowOnBackground: "Window on background"
        }
    }

    var shaderValue: UInt32 { self == .screen ? 0 : 1 }
}

enum BlurMode: String, CaseIterable, Codable, Identifiable {
    case off
    case selectedWindows
    case background
    case entireFrame

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .selectedWindows: "Selected windows"
        case .background: "Background"
        case .entireFrame: "Entire frame"
        }
    }

    var shaderValue: UInt32 {
        switch self {
        case .off: 0
        case .selectedWindows: 1
        case .background: 2
        case .entireFrame: 3
        }
    }
}

enum FitMode: String, CaseIterable, Codable, Identifiable {
    case fit
    case fill
    case smart
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fit: "Fit"
        case .fill: "Fill"
        case .smart: "Smart Fit"
        case .custom: "Custom"
        }
    }

    var shaderValue: UInt32 {
        switch self {
        case .fit: 0
        case .fill: 1
        case .smart: 2
        case .custom: 3
        }
    }
}

enum CameraBehaviorMode: String, CaseIterable, Codable, Identifiable {
    case smart
    case windowFocus
    case cursorFollow
    case clickFocus
    case regionFocus
    case fullScreen
    case manual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smart: "Smart"
        case .windowFocus: "Window Focus"
        case .cursorFollow: "Cursor Follow"
        case .clickFocus: "Click Focus"
        case .regionFocus: "Region Focus"
        case .fullScreen: "Full Screen"
        case .manual: "Manual"
        }
    }
}

enum DeadZoneShape: String, CaseIterable, Codable, Identifiable {
    case rectangle
    case ellipse

    var id: String { rawValue }

    var title: String { self == .rectangle ? "Rectangle" : "Ellipse" }
}

enum MonitorSwitchingBehavior: String, CaseIterable, Codable, Identifiable {
    case locked
    case followCursor
    case followActiveWindow
    case followCursorOrActiveWindow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .locked: "Stay on selected display"
        case .followCursor: "Follow cursor across displays"
        case .followActiveWindow: "Follow active application window"
        case .followCursorOrActiveWindow: "Follow active window, then cursor"
        }
    }
}

enum RenderPerformanceProfile: String, CaseIterable, Codable, Identifiable {
    case efficiency
    case balanced
    case quality

    var id: String { rawValue }

    var title: String {
        switch self {
        case .efficiency: "Efficiency"
        case .balanced: "Balanced"
        case .quality: "Quality"
        }
    }

    var shaderValue: UInt32 {
        switch self {
        case .efficiency: 0
        case .balanced: 1
        case .quality: 2
        }
    }
}

enum CaptureResolutionLimit: Int, CaseIterable, Codable, Identifiable {
    case fullHD = 1920
    case qHD = 2560
    case uHD = 3840
    case fiveK = 5120
    case sixK = 6144

    var id: Int { rawValue }
    var title: String { "Up to \(rawValue) px" }
}

enum PreviewQuality: String, CaseIterable, Codable, Identifiable {
    case standard
    case enhanced

    var id: String { rawValue }
    var title: String { self == .standard ? "Standard" : "Sharper text" }
    var shaderValue: Float { self == .enhanced ? 1 : 0 }
}

enum BuiltInScenePreset: String, CaseIterable, Identifiable {
    case developer
    case presentation
    case tutorial
    case cinematic
    case responsive
    case minimal
    case performance
    case manual

    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    var description: String {
        switch self {
        case .developer: "Follow active windows and the cursor while keeping code readable."
        case .presentation: "Keep a steady, polished frame for slides and demonstrations."
        case .tutorial: "Emphasize cursor movement and clicks for instructional videos."
        case .cinematic: "Use slower camera motion and a more expressive window composition."
        case .responsive: "Use quick camera movement that follows interaction closely."
        case .minimal: "Reduce cursor and window effects for a clean output."
        case .performance: "Prefer lower rendering cost while keeping the scene readable."
        case .manual: "Keep the camera fixed at the manually selected position."
        }
    }

    func applying(to existing: SceneConfiguration) -> SceneConfiguration {
        var scene = existing
        var camera = scene.camera
        var cursor = scene.cursor

        switch self {
        case .developer:
            camera.mode = .smart
            camera.isAutomatic = true
            camera.followsCursor = true
            camera.focusesActiveWindow = true
            camera.minimumZoom = 1
            camera.maximumZoom = 2.2
            camera.defaultZoom = 1
            camera.windowPadding = 0.09
            camera.deadZone = 0.13
            camera.panSmoothing = 0.76
            camera.zoomSmoothing = 0.7
            camera.transitionStrategy = .smooth
            scene.performanceProfile = .balanced
            scene.highlightsActiveWindow = true
            cursor.mode = .smooth
            cursor.highlightEnabled = true
            cursor.clickRingEnabled = true
            cursor.rippleEnabled = true
        case .presentation:
            camera.mode = .windowFocus
            camera.isAutomatic = true
            camera.followsCursor = false
            camera.focusesActiveWindow = true
            camera.minimumZoom = 1
            camera.maximumZoom = 1.8
            camera.defaultZoom = 1
            camera.windowPadding = 0.12
            camera.deadZone = 0.2
            camera.panSmoothing = 0.86
            camera.zoomSmoothing = 0.82
            camera.transitionStrategy = .smooth
            scene.performanceProfile = .quality
            scene.highlightsActiveWindow = true
            cursor.mode = .native
            cursor.highlightEnabled = false
            cursor.clickRingEnabled = true
            cursor.rippleEnabled = false
        case .tutorial:
            camera.mode = .smart
            camera.isAutomatic = true
            camera.followsCursor = true
            camera.focusesActiveWindow = true
            camera.minimumZoom = 1
            camera.maximumZoom = 2.5
            camera.defaultZoom = 1
            camera.windowPadding = 0.1
            camera.deadZone = 0.08
            camera.panSmoothing = 0.68
            camera.zoomSmoothing = 0.62
            camera.transitionStrategy = .smooth
            scene.performanceProfile = .balanced
            scene.highlightsActiveWindow = true
            cursor.mode = .custom
            cursor.style = .ring
            cursor.highlightEnabled = true
            cursor.clickRingEnabled = true
            cursor.rippleEnabled = true
            cursor.clickHighlightEnabled = true
        case .cinematic:
            camera.mode = .smart
            camera.isAutomatic = true
            camera.followsCursor = true
            camera.focusesActiveWindow = true
            camera.minimumZoom = 1
            camera.maximumZoom = 2
            camera.defaultZoom = 1
            camera.windowPadding = 0.14
            camera.deadZone = 0.18
            camera.panSmoothing = 0.9
            camera.zoomSmoothing = 0.88
            camera.transitionStrategy = .overview
            camera.transitionDuration = 1.2
            scene.performanceProfile = .quality
            scene.highlightsActiveWindow = true
            scene.windowCornerRadius = 20
            scene.windowShadowRadius = 32
            cursor.mode = .smooth
            cursor.highlightEnabled = true
            cursor.clickRingEnabled = true
            cursor.rippleEnabled = true
        case .responsive:
            camera.mode = .smart
            camera.isAutomatic = true
            camera.followsCursor = true
            camera.focusesActiveWindow = true
            camera.minimumZoom = 1
            camera.maximumZoom = 2.6
            camera.defaultZoom = 1
            camera.windowPadding = 0.07
            camera.deadZone = 0.04
            camera.panSmoothing = 0.35
            camera.zoomSmoothing = 0.35
            camera.transitionStrategy = .smooth
            scene.performanceProfile = .balanced
            cursor.mode = .smooth
            cursor.responsiveness = 0.92
            cursor.smoothing = 0.4
            cursor.clickRingEnabled = true
            cursor.rippleEnabled = true
        case .minimal:
            camera.mode = .windowFocus
            camera.isAutomatic = true
            camera.followsCursor = false
            camera.focusesActiveWindow = true
            camera.minimumZoom = 1
            camera.maximumZoom = 1.8
            camera.defaultZoom = 1
            camera.windowPadding = 0.1
            camera.deadZone = 0.16
            camera.panSmoothing = 0.78
            camera.zoomSmoothing = 0.74
            camera.transitionStrategy = .smooth
            scene.performanceProfile = .balanced
            scene.highlightsActiveWindow = false
            scene.windowCornerRadius = 0
            scene.windowShadowRadius = 0
            scene.windowBorderWidth = 0
            cursor.mode = .native
            cursor.highlightEnabled = false
            cursor.clickRingEnabled = false
            cursor.rippleEnabled = false
            cursor.scaleOnClickEnabled = false
            cursor.clickHighlightEnabled = false
        case .performance:
            camera.mode = .smart
            camera.isAutomatic = true
            camera.followsCursor = true
            camera.focusesActiveWindow = true
            camera.minimumZoom = 1
            camera.maximumZoom = 2
            camera.defaultZoom = 1
            camera.windowPadding = 0.08
            camera.deadZone = 0.12
            camera.panSmoothing = 0.72
            camera.zoomSmoothing = 0.68
            camera.transitionStrategy = .smooth
            scene.performanceProfile = .efficiency
            scene.outputFramesPerSecond = min(scene.outputFramesPerSecond, 30)
            scene.blurRadius = min(scene.blurRadius, 12)
            cursor.mode = .native
            cursor.highlightEnabled = false
            cursor.clickRingEnabled = false
            cursor.rippleEnabled = false
            cursor.scaleOnClickEnabled = false
            cursor.clickHighlightEnabled = false
        case .manual:
            camera.mode = .manual
            camera.isAutomatic = false
            camera.followsCursor = false
            camera.focusesActiveWindow = false
            camera.minimumZoom = 1
            camera.maximumZoom = 2.4
            camera.transitionStrategy = .instant
            scene.performanceProfile = .balanced
        }

        scene.camera = camera
        scene.cursorConfiguration = cursor
        scene.normalize()
        return scene
    }
}

enum CameraTransitionStrategy: String, CaseIterable, Codable, Identifiable {
    case smooth
    case overview
    case zoomOut
    case instant
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smooth: "Direct smooth move"
        case .overview: "Travel through overview"
        case .zoomOut: "Zoom out, travel, zoom in"
        case .instant: "Instant cut"
        case .custom: "Custom midpoint"
        }
    }
}

enum CameraAnimationModel: String, CaseIterable, Codable, Identifiable {
    case linear
    case easeIn
    case easeOut
    case easeInOut
    case spring
    case criticallyDampedSpring
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .linear: "Linear"
        case .easeIn: "Ease In"
        case .easeOut: "Ease Out"
        case .easeInOut: "Ease In Out"
        case .spring: "Spring"
        case .criticallyDampedSpring: "Critically Damped Spring"
        case .custom: "Custom Curve"
        }
    }
}

enum CursorDisplayMode: String, CaseIterable, Codable, Hashable, Identifiable {
    case native
    case smooth
    case custom
    case hidden

    var id: String { rawValue }
    var title: String {
        switch self {
        case .native: "Native"
        case .smooth: "Smooth"
        case .custom: "Custom"
        case .hidden: "Hidden"
        }
    }

    var shaderValue: Float {
        switch self {
        case .native, .hidden: 0
        case .smooth: 1
        case .custom: 2
        }
    }
}

enum CustomCursorStyle: String, CaseIterable, Codable, Hashable, Identifiable {
    case dot
    case ring
    case crosshair
    case image

    var id: String { rawValue }
    var title: String { self == .image ? "Imported image" : rawValue.capitalized }
    var shaderValue: Float {
        switch self {
        case .dot: 0
        case .ring: 1
        case .crosshair: 2
        case .image: 3
        }
    }
}

struct CursorConfiguration: Codable, Equatable {
    var mode: CursorDisplayMode = .native
    var style: CustomCursorStyle = .dot
    var size: Float = 1
    var smoothing: Float = 0.68
    var responsiveness: Float = 0.72
    var color = RGBAColor.white
    var shadowEnabled = true
    var highlightEnabled = false
    var clickRingEnabled = true
    var rippleEnabled = true
    var scaleOnClickEnabled = true
    var clickHighlightEnabled = true
    var doubleClickEnabled = true
    var rightClickEnabled = true
    var clickDuration: Float = 0.55
    var clickRadius: Float = 42
    var clickColor = RGBAColor.white
    var imageBookmark: Data?

    var hasClickEffect: Bool {
        clickRingEnabled || rippleEnabled || scaleOnClickEnabled || clickHighlightEnabled
    }

    mutating func normalize() {
        size = min(max(size, 0.5), 3)
        smoothing = min(max(smoothing, 0), 0.97)
        responsiveness = min(max(responsiveness, 0.05), 1)
        clickDuration = min(max(clickDuration, 0.15), 2)
        clickRadius = min(max(clickRadius, 12), 120)
    }
}

struct CursorRenderState: Equatable {
    var pointerX: Float = 0.5
    var pointerY: Float = 0.5
    var pointerVisible = false
    var clickX: Float = 0.5
    var clickY: Float = 0.5
    var clickAge: Float = -1
    var clickKind: Float = 0

    static let hidden = CursorRenderState()
}

enum OutputVideoCodec: String, CaseIterable, Codable, Identifiable {
    case h264
    case hevc

    var id: String { rawValue }

    var title: String {
        switch self {
        case .h264: "H.264"
        case .hevc: "HEVC"
        }
    }
}

enum OutputColorSpace: String, CaseIterable, Hashable, Identifiable {
    case sRGB = "sRGB"
    case displayP3 = "Display P3"
    case hdrDisplayP3PQ = "HDR / Display P3 PQ"

    var id: String { rawValue }
    var isHDR: Bool { self == .hdrDisplayP3PQ }
    var requiresWideGamut: Bool { self != .sRGB }
    var title: String {
        switch self {
        case .sRGB: "sRGB / SDR"
        case .displayP3: "Display P3"
        case .hdrDisplayP3PQ: "HDR / Display P3 PQ"
        }
    }

    static func resolve(_ storedValue: String) -> OutputColorSpace {
        if storedValue == "Rec. 2020" { return .hdrDisplayP3PQ }
        return OutputColorSpace(rawValue: storedValue) ?? .sRGB
    }
}

struct RGBAColor: Codable, Equatable {
    var red: Float
    var green: Float
    var blue: Float
    var alpha: Float

    static let graphite = RGBAColor(red: 0.035, green: 0.043, blue: 0.059, alpha: 1)
    static let white = RGBAColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1)
}

struct BackgroundGradientConfiguration: Codable, Equatable {
    var endColor: RGBAColor
    var angleDegrees: Float = 135
    var animationEnabledPreference: Bool?

    var animationEnabled: Bool {
        get { animationEnabledPreference ?? true }
        set { animationEnabledPreference = newValue ? nil : false }
    }

    static let screenMotion = BackgroundGradientConfiguration(
        endColor: RGBAColor(red: 0.38, green: 0.16, blue: 0.68, alpha: 1),
        angleDegrees: 135
    )
}

struct TrackedWindow: Codable, Equatable, Identifiable {
    var id: UInt32
    var shouldBlur: Bool
    var isPrivate: Bool
}

struct CameraConfiguration: Codable, Equatable {
    var isAutomatic = true
    var followsCursor = true
    var focusesActiveWindow = true
    var modePreference: CameraBehaviorMode?
    var regionX: Float = 0.2
    var regionY: Float = 0.2
    var regionWidth: Float = 0.6
    var regionHeight: Float = 0.6
    var deadZoneShape: DeadZoneShape = .rectangle
    var deadZoneOffsetX: Float = 0
    var deadZoneOffsetY: Float = 0
    var hysteresis: Float = 0.035
    var movementDebounce: Float = 0.06
    var lookAheadSeconds: Float = 0.12
    var lookAheadLimit: Float = 0.16
    var minimumZoom: Float = 1
    var maximumZoom: Float = 2.4
    var defaultZoom: Float = 1
    var centerX: Float = 0.5
    var centerY: Float = 0.5
    var windowPadding: Float = 0.08
    var deadZone: Float = 0.12
    var panSmoothing: Float = 0.72
    var zoomSmoothing: Float = 0.65
    var reducesMotion = false
    var animationModel: CameraAnimationModel = .criticallyDampedSpring
    var animationDuration: Float = 0.42
    var movementSpeed: Float = 1
    var zoomSpeed: Float = 1
    var springStiffness: Float = 115
    var damping: Float = 21
    var acceleration: Float = 16
    var deceleration: Float = 20
    var maximumVelocity: Float = 2.4
    var overshoot: Float = 0
    var motionSensitivity: Float = 1
    var customCurveControl1X: Float = 0.25
    var customCurveControl1Y: Float = 0.1
    var customCurveControl2X: Float = 0.25
    var customCurveControl2Y: Float = 1
    var transitionStrategyPreference: CameraTransitionStrategy?
    var transitionDurationPreference: Float?
    var transitionMidpointZoomPreference: Float?

    var transitionStrategy: CameraTransitionStrategy {
        get { transitionStrategyPreference ?? .smooth }
        set { transitionStrategyPreference = newValue == .smooth ? nil : newValue }
    }
    var transitionDuration: Float {
        get { transitionDurationPreference ?? 0.8 }
        set { transitionDurationPreference = newValue }
    }
    var transitionMidpointZoom: Float {
        get { transitionMidpointZoomPreference ?? 0.72 }
        set { transitionMidpointZoomPreference = newValue }
    }

    var mode: CameraBehaviorMode {
        get {
            if let modePreference { return modePreference }
            guard isAutomatic else { return .manual }
            if followsCursor && focusesActiveWindow { return .smart }
            if followsCursor { return .cursorFollow }
            if focusesActiveWindow { return .windowFocus }
            return .fullScreen
        }
        set {
            modePreference = newValue
            switch newValue {
            case .smart:
                isAutomatic = true
                followsCursor = true
                focusesActiveWindow = true
            case .windowFocus:
                isAutomatic = true
                followsCursor = false
                focusesActiveWindow = true
            case .cursorFollow:
                isAutomatic = true
                followsCursor = true
                focusesActiveWindow = false
            case .clickFocus, .regionFocus, .fullScreen:
                isAutomatic = true
                followsCursor = false
                focusesActiveWindow = false
            case .manual:
                isAutomatic = false
                followsCursor = false
                focusesActiveWindow = false
            }
        }
    }
}

enum ApplicationCameraRuleMode: String, CaseIterable, Codable, Identifiable {
    case inherit
    case smart
    case windowFocus
    case cursorFollow
    case clickFocus
    case regionFocus
    case fullScreen
    case manual

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inherit: "Use global behavior"
        case .smart: "Smart"
        case .windowFocus: "Window focus"
        case .cursorFollow: "Cursor follow"
        case .clickFocus: "Click focus"
        case .regionFocus: "Region focus"
        case .fullScreen: "Full screen"
        case .manual: "Manual"
        }
    }
}

struct ApplicationCameraRule: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var bundleIdentifier: String
    var applicationName: String
    var isEnabled = true
    var mode: ApplicationCameraRuleMode = .inherit
    var followsCursor: Bool?
    var focusesActiveWindow: Bool?
    var maximumZoom: Float?
    var defaultZoom: Float?
    var windowPadding: Float?

    mutating func normalize(inheriting camera: CameraConfiguration) {
        if let maximumZoom {
            self.maximumZoom = min(max(maximumZoom, camera.minimumZoom), 8)
        }
        if let defaultZoom {
            let maximum = maximumZoom ?? camera.maximumZoom
            self.defaultZoom = min(max(defaultZoom, camera.minimumZoom), maximum)
        }
        if let windowPadding {
            self.windowPadding = min(max(windowPadding, 0), 0.5)
        }
    }

    func applying(to global: CameraConfiguration) -> CameraConfiguration {
        var effective = global
        switch mode {
        case .inherit:
            break
        case .smart:
            effective.mode = .smart
        case .windowFocus:
            effective.mode = .windowFocus
        case .cursorFollow:
            effective.mode = .cursorFollow
        case .clickFocus:
            effective.mode = .clickFocus
        case .regionFocus:
            effective.mode = .regionFocus
        case .fullScreen:
            effective.mode = .fullScreen
        case .manual:
            effective.mode = .manual
        }
        if let followsCursor { effective.followsCursor = followsCursor; effective.modePreference = nil }
        if let focusesActiveWindow { effective.focusesActiveWindow = focusesActiveWindow; effective.modePreference = nil }
        if let maximumZoom { effective.maximumZoom = max(effective.minimumZoom, maximumZoom) }
        if let defaultZoom { effective.defaultZoom = min(max(defaultZoom, effective.minimumZoom), effective.maximumZoom) }
        if let windowPadding { effective.windowPadding = min(max(windowPadding, 0), 0.5) }
        return effective
    }
}

struct SceneConfiguration: Codable, Equatable {
    static let maximumBlurRadius: Float = 512
    static let webcamBlurRange: ClosedRange<Float> = 0.01 ... 1

    var schemaVersion = 1
    var sceneMode: SceneMode = .screen
    // Optional fields keep profiles written before live overlays decodable.
    var webcamConfiguration: WebcamConfiguration?
    var cameraOverlayLayers: [CameraOverlayLayer]?
    var webcamOnlyPreference: Bool?
    var webOverlayConfigurations: [WebOverlayConfiguration]?
    var blurMode: BlurMode = .off
    var fitMode: FitMode = .fit
    var outputWidth = 1920
    var outputHeight = 1080
    var outputFramesPerSecond = 60
    var captureResolutionLimit: CaptureResolutionLimit = .sixK
    var previewFrameRate = 60
    var previewQuality: PreviewQuality = .standard
    // Optional for decoding existing profile documents that predate monitor switching.
    var monitorSwitchingPreference: MonitorSwitchingBehavior?
    // Optional so older saved profiles remain decodable.
    var capturesAllDisplaysPreference: Bool?
    // Optional settings preserve older profiles with the former cursor card.
    var cursorFollowOverlayPreference: Bool?
    var cursorFollowZoomPreference: Float?
    var blurRadius: Float = 16
    var webcamBlurStrengthPreference: Float?
    var privacyCoverBookmarks: [PrivacyCoverTarget: Data]?
    var blurMaskPadding: Float = 12
    var backgroundColor = RGBAColor(red: 0.055, green: 0.13, blue: 0.42, alpha: 1)
    var backgroundGradient: BackgroundGradientConfiguration? = .screenMotion
    var backgroundImageBookmark: Data?
    var sourceFallbackBookmark: Data?
    // Optional to keep profiles created before foreground opacity was added readable.
    var windowOpacityPreference: Float?
    // Optional to preserve decoding for profiles created before active-window highlighting.
    var highlightsActiveWindowPreference: Bool?
    // Optional composition controls keep older scene profiles readable.
    var windowCompositionScalePreference: Float?
    var windowCompositionPositionXPreference: Float?
    var windowCompositionPositionYPreference: Float?
    var windowCompositionPaddingPreference: Float?
    var frameCornerRadiusPreference: Float?
    // Optional custom placement values keep existing profile documents compatible.
    var placementScalePreference: Float?
    var placementPositionXPreference: Float?
    var placementPositionYPreference: Float?
    var windowCornerRadius: Float = 14
    var windowShadowRadius: Float = 24
    var windowBorderWidth: Float = 0
    var windowBorderColor = RGBAColor.white
    var selectedWindowID: UInt32?
    var selectedWindowBundleIdentifier: String?
    var trackedWindows: [TrackedWindow] = []
    var excludeOwnWindows = false
    // Kept for older profiles. An explicit stop now always sends black.
    var hideOutputWhenSourceEnds = true
    var camera = CameraConfiguration()
    // Optional to preserve decoding compatibility with profiles written before per-app rules existed.
    var applicationCameraRules: [ApplicationCameraRule]?
    // Optional for decoding existing profile files created before cursor settings were added.
    var cursorConfiguration: CursorConfiguration?
    var showCursor = true
    var showClickEffects = true
    var capturesSystemAudio = false
    var capturesMicrophone = false
    var microphoneDeviceID: String?
    var outputColorSpace = "sRGB"
    var outputCodec: OutputVideoCodec = .h264
    var performanceProfile: RenderPerformanceProfile = .balanced
    var adaptsQualityToThermalState = true

    static let standard = SceneConfiguration()

    var webcamBlurStrength: Float {
        get { webcamBlurStrengthPreference ?? 0.06 }
        set { webcamBlurStrengthPreference = newValue }
    }

    var webcam: WebcamConfiguration {
        get { webcamConfiguration ?? WebcamConfiguration() }
        set { webcamConfiguration = newValue }
    }
    var additionalCameras: [CameraOverlayLayer] {
        get { cameraOverlayLayers ?? [] }
        set { cameraOverlayLayers = newValue.isEmpty ? nil : newValue }
    }
    var enabledCameraSources: Set<CameraOverlaySource> {
        Set(additionalCameras.filter { $0.layout.enabled }.map(\.source))
    }
    var webcamOnly: Bool {
        get { webcamOnlyPreference ?? false }
        set { webcamOnlyPreference = newValue }
    }
    var webOverlays: [WebOverlayConfiguration] {
        get { webOverlayConfigurations ?? [] }
        set { webOverlayConfigurations = newValue }
    }

    var cursor: CursorConfiguration {
        cursorConfiguration ?? CursorConfiguration(
            mode: showCursor ? .native : .hidden,
            clickRingEnabled: showClickEffects,
            rippleEnabled: showClickEffects,
            scaleOnClickEnabled: showClickEffects,
            clickHighlightEnabled: showClickEffects
        )
    }

    var capturesNativeCursor: Bool { cursor.mode == .native }
    var monitorSwitchingBehavior: MonitorSwitchingBehavior {
        get { monitorSwitchingPreference ?? .locked }
        set { monitorSwitchingPreference = newValue == .locked ? nil : newValue }
    }
    var capturesAllDisplays: Bool {
        get { capturesAllDisplaysPreference ?? false }
        set { capturesAllDisplaysPreference = newValue ? true : nil }
    }
    var cursorFollowOverlayEnabled: Bool {
        get { cursorFollowOverlayPreference ?? (camera.mode == .cursorFollow) }
        set { cursorFollowOverlayPreference = newValue }
    }
    var cursorFollowZoom: Float {
        get { cursorFollowZoomPreference ?? 2 }
        set { cursorFollowZoomPreference = newValue }
    }
    var applicationRules: [ApplicationCameraRule] {
        get { applicationCameraRules ?? [] }
        set { applicationCameraRules = newValue.isEmpty ? nil : newValue }
    }
    var activeOutputColorSpace: OutputColorSpace { OutputColorSpace.resolve(outputColorSpace) }
    var windowOpacity: Float {
        get { windowOpacityPreference ?? 1 }
        set { windowOpacityPreference = newValue }
    }
    var highlightsActiveWindow: Bool {
        get { highlightsActiveWindowPreference ?? false }
        set { highlightsActiveWindowPreference = newValue }
    }
    var windowCompositionScale: Float {
        get { windowCompositionScalePreference ?? 1 }
        set { windowCompositionScalePreference = newValue }
    }
    var windowCompositionPositionX: Float {
        get { windowCompositionPositionXPreference ?? 0.5 }
        set { windowCompositionPositionXPreference = newValue }
    }
    var windowCompositionPositionY: Float {
        get { windowCompositionPositionYPreference ?? 0.5 }
        set { windowCompositionPositionYPreference = newValue }
    }
    var windowCompositionPadding: Float {
        get { windowCompositionPaddingPreference ?? 0.05 }
        set { windowCompositionPaddingPreference = newValue }
    }
    var placementScale: Float {
        get { placementScalePreference ?? 1 }
        set { placementScalePreference = newValue }
    }
    var placementPositionX: Float {
        get { placementPositionXPreference ?? 0.5 }
        set { placementPositionXPreference = newValue }
    }
    var placementPositionY: Float {
        get { placementPositionYPreference ?? 0.5 }
        set { placementPositionYPreference = newValue }
    }
    var frameCornerRadius: Float {
        get { frameCornerRadiusPreference ?? 0 }
        set { frameCornerRadiusPreference = newValue }
    }

    mutating func normalize() {
        outputWidth = min(max(outputWidth, 640), 7680)
        outputHeight = min(max(outputHeight, 360), 4320)
        let outputAspect = Float(outputWidth) / Float(outputHeight)
        if var webcamConfiguration {
            webcamConfiguration.normalize(outputAspect: outputAspect)
            self.webcamConfiguration = webcamConfiguration
        }
        var layerIDs = Set<UUID>()
        cameraOverlayLayers = cameraOverlayLayers?.prefix(CameraOverlayLayer.maximumCount).compactMap { layer in
            guard layerIDs.insert(layer.id).inserted else { return nil }
            var layer = layer
            layer.layout.normalize(outputAspect: outputAspect)
            return layer
        }
        frameCornerRadius = min(max(frameCornerRadius, 0), 120)
        webOverlayConfigurations = webOverlayConfigurations?.prefix(8).map { overlay in
            var overlay = overlay
            overlay.width = min(max(overlay.width, 0.08), 0.8)
            overlay.height = min(max(overlay.height, 0.08), 0.8)
            if let x = overlay.positionXPreference {
                overlay.positionXPreference = min(max(x, 0), 1)
            }
            if let y = overlay.positionYPreference {
                overlay.positionYPreference = min(max(y, 0), 1)
            }
            return overlay
        }
        let requestedOutputRate = min(max(outputFramesPerSecond, 24), 120)
        outputFramesPerSecond = [24, 25, 30, 50, 60, 120].min {
            abs($0 - requestedOutputRate) < abs($1 - requestedOutputRate)
        } ?? 60
        let requestedPreviewRate = min(max(previewFrameRate, 15), 120)
        previewFrameRate = [15, 24, 30, 60, 120].min {
            abs($0 - requestedPreviewRate) < abs($1 - requestedPreviewRate)
        } ?? 60
        outputColorSpace = activeOutputColorSpace.rawValue
        if activeOutputColorSpace.isHDR { outputCodec = .hevc }
        blurRadius = min(max(blurRadius, 0), Self.maximumBlurRadius)
        if let strength = webcamBlurStrengthPreference {
            webcamBlurStrengthPreference = min(max(strength, Self.webcamBlurRange.lowerBound), Self.webcamBlurRange.upperBound)
        }
        if let cursorFollowZoomPreference {
            self.cursorFollowZoomPreference = min(max(cursorFollowZoomPreference, 1), 4)
        }
        blurMaskPadding = min(max(blurMaskPadding, 0), 100)
        if var backgroundGradient {
            backgroundGradient.angleDegrees = backgroundGradient.angleDegrees.truncatingRemainder(dividingBy: 360)
            if backgroundGradient.angleDegrees < 0 { backgroundGradient.angleDegrees += 360 }
            self.backgroundGradient = backgroundGradient
        }
        if let windowOpacityPreference {
            self.windowOpacityPreference = min(max(windowOpacityPreference, 0), 1)
        }
        if let windowCompositionScalePreference {
            self.windowCompositionScalePreference = min(max(windowCompositionScalePreference, 0.25), 1)
        }
        if let windowCompositionPositionXPreference {
            self.windowCompositionPositionXPreference = min(max(windowCompositionPositionXPreference, 0), 1)
        }
        if let windowCompositionPositionYPreference {
            self.windowCompositionPositionYPreference = min(max(windowCompositionPositionYPreference, 0), 1)
        }
        if let windowCompositionPaddingPreference {
            self.windowCompositionPaddingPreference = min(max(windowCompositionPaddingPreference, 0), 0.4)
        }
        if let placementScalePreference {
            self.placementScalePreference = min(max(placementScalePreference, 0.5), 2)
        }
        if let placementPositionXPreference {
            self.placementPositionXPreference = min(max(placementPositionXPreference, 0), 1)
        }
        if let placementPositionYPreference {
            self.placementPositionYPreference = min(max(placementPositionYPreference, 0), 1)
        }
        windowCornerRadius = min(max(windowCornerRadius, 0), 64)
        windowShadowRadius = min(max(windowShadowRadius, 0), 80)
        windowBorderWidth = min(max(windowBorderWidth, 0), 12)
        camera.minimumZoom = min(max(camera.minimumZoom, 0.5), 4)
        camera.maximumZoom = min(max(camera.maximumZoom, camera.minimumZoom), 8)
        camera.defaultZoom = min(max(camera.defaultZoom, camera.minimumZoom), camera.maximumZoom)
        camera.centerX = min(max(camera.centerX, 0), 1)
        camera.centerY = min(max(camera.centerY, 0), 1)
        camera.windowPadding = min(max(camera.windowPadding, 0), 0.5)
        camera.deadZone = min(max(camera.deadZone, 0), 0.5)
        camera.deadZoneOffsetX = min(max(camera.deadZoneOffsetX, -0.4), 0.4)
        camera.deadZoneOffsetY = min(max(camera.deadZoneOffsetY, -0.4), 0.4)
        camera.hysteresis = min(max(camera.hysteresis, 0), 0.2)
        camera.movementDebounce = min(max(camera.movementDebounce, 0), 0.5)
        camera.lookAheadSeconds = min(max(camera.lookAheadSeconds, 0), 0.5)
        camera.lookAheadLimit = min(max(camera.lookAheadLimit, 0), 0.35)
        camera.panSmoothing = min(max(camera.panSmoothing, 0), 0.99)
        camera.zoomSmoothing = min(max(camera.zoomSmoothing, 0), 0.99)
        camera.animationDuration = min(max(camera.animationDuration, 0.05), 3)
        camera.movementSpeed = min(max(camera.movementSpeed, 0.1), 4)
        camera.zoomSpeed = min(max(camera.zoomSpeed, 0.1), 4)
        camera.springStiffness = min(max(camera.springStiffness, 1), 500)
        camera.damping = min(max(camera.damping, 0), 100)
        camera.acceleration = min(max(camera.acceleration, 0.1), 100)
        camera.deceleration = min(max(camera.deceleration, 0.1), 100)
        camera.maximumVelocity = min(max(camera.maximumVelocity, 0.1), 10)
        camera.overshoot = min(max(camera.overshoot, 0), 0.5)
        camera.motionSensitivity = min(max(camera.motionSensitivity, 0.1), 3)
        camera.customCurveControl1X = min(max(camera.customCurveControl1X, 0), 1)
        camera.customCurveControl1Y = min(max(camera.customCurveControl1Y, 0), 1)
        camera.customCurveControl2X = min(max(camera.customCurveControl2X, 0), 1)
        camera.customCurveControl2Y = min(max(camera.customCurveControl2Y, 0), 1)
        camera.regionX = min(max(camera.regionX, 0), 0.95)
        camera.regionY = min(max(camera.regionY, 0), 0.95)
        camera.regionWidth = min(max(camera.regionWidth, 0.05), 1 - camera.regionX)
        camera.regionHeight = min(max(camera.regionHeight, 0.05), 1 - camera.regionY)
        camera.transitionDuration = min(max(camera.transitionDuration, 0.2), 3.0)
        camera.transitionMidpointZoom = min(max(camera.transitionMidpointZoom, 0.5), 1.0)
        if cursorConfiguration == nil {
            cursorConfiguration = cursor
        }
        cursorConfiguration?.normalize()
        showCursor = cursor.mode != .hidden
        showClickEffects = cursor.hasClickEffect
        var rules = applicationRules
        rules.indices.forEach { rules[$0].normalize(inheriting: camera) }
        applicationCameraRules = rules.isEmpty ? nil : rules
    }
}

struct CaptureProfile: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var configuration: SceneConfiguration
    var modifiedAt: Date

    init(id: UUID = UUID(), name: String, configuration: SceneConfiguration = .standard, modifiedAt: Date = .now) {
        self.id = id
        self.name = name
        self.configuration = configuration
        self.modifiedAt = modifiedAt
    }
}

struct ProfileDocument: Codable {
    var schemaVersion = 1
    var selectedProfileID: UUID
    var profiles: [CaptureProfile]
}

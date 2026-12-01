import Foundation
import SystemExtensions
import Combine

@MainActor
final class CameraExtensionManager: NSObject, ObservableObject, OSSystemExtensionRequestDelegate {
    static let shared = CameraExtensionManager()
    static let identifier = "com.screenmotionlab.app.CameraExtension"

    @Published private(set) var status = "Camera extension is not activated."
    @Published private(set) var isRequesting = false
    @Published private(set) var isActivated = false
    @Published private(set) var needsUserApproval = false
    let isInstalledInApplications: Bool
    let isLocalPersonalBuild: Bool

    private var pendingRequest: OSSystemExtensionRequest?
    private var pendingAction: RequestAction?
    private var availabilityRevision: UInt64 = 0

    private enum RequestAction { case activate, deactivate }

    override init() {
        let applicationComponents = URL(fileURLWithPath: "/Applications", isDirectory: true).pathComponents
        let runningBundleComponents = Bundle.main.bundleURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .pathComponents
        isInstalledInApplications = runningBundleComponents.starts(with: applicationComponents)
            && runningBundleComponents.count > applicationComponents.count
        let localBuildFlag = Bundle.main.object(forInfoDictionaryKey: "SMLLocalPersonalBuild")
            ?? Bundle.main.object(forInfoDictionaryKey: "SMLLocalUnsignedBuild")
        if let localBuildFlag = localBuildFlag as? String {
            isLocalPersonalBuild = ["yes", "true", "1"].contains(localBuildFlag.lowercased())
        } else {
            isLocalPersonalBuild = localBuildFlag as? Bool ?? false
        }
        super.init()
    }

    var currentAvailabilityRevision: UInt64 { availabilityRevision }

    func refreshDetectedAvailability(_ isAvailable: Bool, revision: UInt64) {
        guard !isRequesting, revision == availabilityRevision else { return }
        let wasAvailable = isActivated
        isActivated = isAvailable
        if isAvailable {
            status = "Camera extension is active."
            needsUserApproval = false
        } else if wasAvailable {
            status = "Camera extension is not available."
        }
    }

    func activate() {
        guard !isRequesting else { return }
        guard isInstalledInApplications else { return }
        availabilityRevision &+= 1
        isRequesting = true
        needsUserApproval = false
        status = "Requesting camera extension activation…"
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: Self.identifier,
            queue: .main
        )
        request.delegate = self
        pendingRequest = request
        pendingAction = .activate
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func deactivate() {
        guard !isRequesting else { return }
        availabilityRevision &+= 1
        isRequesting = true
        status = "Requesting camera extension removal…"
        let request = OSSystemExtensionRequest.deactivationRequest(
            forExtensionWithIdentifier: Self.identifier,
            queue: .main
        )
        request.delegate = self
        pendingRequest = request
        pendingAction = .deactivate
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties, withExtension new: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        Task { @MainActor [weak self] in
            self?.needsUserApproval = true
            self?.status = "Approve Screen Motion Lab Camera in System Settings → General → Login Items & Extensions."
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        Task { @MainActor [weak self] in self?.finish(result) }
    }

    private func finish(_ result: OSSystemExtensionRequest.Result) {
        let action = pendingAction
        isRequesting = false
        pendingRequest = nil
        pendingAction = nil
        switch result {
        case .completed:
            let activated = action == .activate
            isActivated = activated
            status = activated ? "Camera extension is active." : "Camera extension has been removed."
            needsUserApproval = false
        case .willCompleteAfterReboot:
            status = "Camera extension changes will complete after restarting macOS."
        @unknown default:
            status = "Camera extension request completed with an unknown result."
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        let description = error.localizedDescription
        Task { @MainActor [weak self] in
            self?.isRequesting = false
            self?.pendingRequest = nil
            self?.pendingAction = nil
            self?.status = "Camera extension: \(description)"
        }
    }
}

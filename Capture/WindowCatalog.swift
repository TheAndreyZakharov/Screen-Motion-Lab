import CoreGraphics
import AppKit
import ScreenCaptureKit

struct DisplayDescriptor: Identifiable, Equatable {
    let id: CGDirectDisplayID
    let name: String
    let frame: CGRect
    let isMain: Bool
    let backingScale: CGFloat
}

struct WindowDescriptor: Identifiable, Equatable {
    // Position is kept separately so moving a window does not republish the SwiftUI catalog.
    let id: UInt32
    let title: String
    let applicationName: String
    let bundleIdentifier: String?
    let processID: Int32?
    let width: Int
    let height: Int

    var cameraSource: CameraWindowSource? {
        guard let bundleIdentifier, let processID else { return nil }
        return CameraWindowSource(windowID: id, processID: processID, bundleIdentifier: bundleIdentifier)
    }
}

struct NormalizedBlurMask: Equatable {
    let x: Float
    let y: Float
    let width: Float
    let height: Float

    var metalValue: SIMD4<Float> { SIMD4(x, y, width, height) }
}

@MainActor
final class WindowCatalogRequest {
    private var continuation: CheckedContinuation<SCShareableContent, Error>?
    private var contentTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var isResolved = false

    private init() {}

    static func load(timeoutNanoseconds: UInt64, onScreenWindowsOnly: Bool = true) async throws -> SCShareableContent {
        let request = WindowCatalogRequest()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<SCShareableContent, Error>) in
                request.start(
                    continuation: continuation,
                    timeoutNanoseconds: timeoutNanoseconds,
                    onScreenWindowsOnly: onScreenWindowsOnly
                )
            }
        } onCancel: {
            Task { @MainActor [weak request] in
                request?.cancel()
            }
        }
    }

    private func start(
        continuation: CheckedContinuation<SCShareableContent, Error>,
        timeoutNanoseconds: UInt64,
        onScreenWindowsOnly: Bool
    ) {
        self.continuation = continuation
        contentTask = Task { @MainActor [self] in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: onScreenWindowsOnly)
                resolve(.success(content))
            } catch {
                resolve(.failure(error))
            }
        }
        timeoutTask = Task { @MainActor [self] in
            do {
                try await Task.sleep(nanoseconds: timeoutNanoseconds)
            } catch {
                return
            }
            resolve(.failure(WindowCatalogRequestError.timedOut))
        }
    }

    private func cancel() {
        resolve(.failure(CancellationError()))
    }

    private func resolve(_ result: Result<SCShareableContent, Error>) {
        guard !isResolved, let continuation else { return }
        isResolved = true
        self.continuation = nil
        let contentTask = self.contentTask
        let timeoutTask = self.timeoutTask
        self.contentTask = nil
        self.timeoutTask = nil
        contentTask?.cancel()
        timeoutTask?.cancel()
        continuation.resume(with: result)
    }
}

enum WindowCatalogRequestError: LocalizedError {
    case timedOut

    var errorDescription: String? {
        "The window catalog request timed out."
    }
}

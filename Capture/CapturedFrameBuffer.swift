import CoreVideo
import CoreMedia
import CoreGraphics
import Foundation

struct CapturedFrameMetadata: Equatable {
    let contentRect: CGRect
    let contentScale: CGFloat
    let scaleFactor: CGFloat
    let screenRect: CGRect?
    var unavailableDisplays: [SIMD4<Float>] = []

    var contentPixelSize: CGSize {
        let scale = contentScale * scaleFactor
        return CGSize(width: contentRect.width * scale, height: contentRect.height * scale)
    }

    var contentAspectRatio: CGFloat? {
        let pixelSize = contentPixelSize
        guard pixelSize.width.isFinite, pixelSize.height.isFinite,
              pixelSize.width > 0, pixelSize.height > 0 else { return nil }
        return pixelSize.width / pixelSize.height
    }

    func normalizedContentRect(pixelWidth: Int, pixelHeight: Int) -> CGRect? {
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }
        let scale = contentScale * scaleFactor
        guard scale.isFinite, scale > 0 else { return nil }
        let pixelRect = CGRect(
            x: contentRect.minX * scale,
            y: contentRect.minY * scale,
            width: contentRect.width * scale,
            height: contentRect.height * scale
        )
        let bounds = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        let clippedRect = pixelRect.intersection(bounds)
        guard !clippedRect.isNull, !clippedRect.isEmpty else { return nil }
        return CGRect(
            x: clippedRect.minX / CGFloat(pixelWidth),
            y: clippedRect.minY / CGFloat(pixelHeight),
            width: clippedRect.width / CGFloat(pixelWidth),
            height: clippedRect.height / CGFloat(pixelHeight)
        )
    }
}

struct FrameSnapshot {
    let pixelBuffer: CVPixelBuffer?
    let presentationTime: CMTime
    let generation: UInt64
    let epoch: UInt64
    let metadata: CapturedFrameMetadata?
    let sourceUnavailable: Bool
    let isSourcePlaceholder: Bool
}

final class CapturedFrameBuffer {
    private let lock = NSLock()
    private var storedPixelBuffer: CVPixelBuffer?
    private var storedPresentationTime = CMTime.invalid
    private var storedSourceUnavailable = false
    private var storedIsSourcePlaceholder = false
    private var storedMetadata: CapturedFrameMetadata?
    private var storedGeneration: UInt64 = 0
    private var storedEpoch: UInt64 = 0
    private var frameObservers: [UUID: (FrameSnapshot) -> Void] = [:]
    private var availabilityObservers: [UUID: (Bool) -> Void] = [:]

    @discardableResult
    func addFrameObserver(_ handler: @escaping (FrameSnapshot) -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        frameObservers[id] = handler
        lock.unlock()
        return id
    }

    func removeFrameObserver(_ id: UUID) {
        lock.lock()
        frameObservers.removeValue(forKey: id)
        lock.unlock()
    }

    @discardableResult
    func addAvailabilityObserver(_ handler: @escaping (Bool) -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        availabilityObservers[id] = handler
        let isAvailable = storedPixelBuffer != nil
        lock.unlock()
        handler(isAvailable)
        return id
    }

    func removeAvailabilityObserver(_ id: UUID) {
        lock.lock()
        availabilityObservers.removeValue(forKey: id)
        lock.unlock()
    }

    var latest: FrameSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return FrameSnapshot(
            pixelBuffer: storedPixelBuffer,
            presentationTime: storedPresentationTime,
            generation: storedGeneration,
            epoch: storedEpoch,
            metadata: storedMetadata,
            sourceUnavailable: storedSourceUnavailable,
            isSourcePlaceholder: storedIsSourcePlaceholder
        )
    }

    func publish(
        _ pixelBuffer: CVPixelBuffer,
        presentationTime: CMTime = .invalid,
        metadata: CapturedFrameMetadata? = nil,
        ifEpoch expectedEpoch: UInt64? = nil,
        isSourcePlaceholder: Bool = false
    ) {
        lock.lock()
        if let expectedEpoch, storedEpoch != expectedEpoch {
            lock.unlock()
            return
        }
        let availabilityChanged = storedPixelBuffer == nil || storedIsSourcePlaceholder != isSourcePlaceholder
        storedPixelBuffer = pixelBuffer
        storedPresentationTime = presentationTime
        storedMetadata = metadata
        storedSourceUnavailable = false
        storedIsSourcePlaceholder = isSourcePlaceholder
        storedGeneration &+= 1
        let callbacks = Array(frameObservers.values)
        let availabilityCallbacks = availabilityChanged ? Array(availabilityObservers.values) : []
        let snapshot = FrameSnapshot(
            pixelBuffer: pixelBuffer,
            presentationTime: presentationTime,
            generation: storedGeneration,
            epoch: storedEpoch,
            metadata: metadata,
            sourceUnavailable: false,
            isSourcePlaceholder: isSourcePlaceholder
        )
        lock.unlock()
        callbacks.forEach { $0(snapshot) }
        availabilityCallbacks.forEach { $0(true) }
    }

    func clear(sourceUnavailable: Bool = false, preserveUnavailable: Bool = false) {
        lock.lock()
        let unavailable = sourceUnavailable || (preserveUnavailable && storedSourceUnavailable)
        if unavailable && storedSourceUnavailable && storedPixelBuffer == nil {
            lock.unlock()
            return
        }
        storedSourceUnavailable = unavailable
        storedIsSourcePlaceholder = false
        let availabilityChanged = storedPixelBuffer != nil
        storedPixelBuffer = nil
        storedPresentationTime = .invalid
        storedMetadata = nil
        storedGeneration &+= 1
        storedEpoch &+= 1
        let callbacks = Array(frameObservers.values)
        let availabilityCallbacks = availabilityChanged ? Array(availabilityObservers.values) : []
        let snapshot = FrameSnapshot(
            pixelBuffer: nil,
            presentationTime: .invalid,
            generation: storedGeneration,
            epoch: storedEpoch,
            metadata: nil,
            sourceUnavailable: unavailable,
            isSourcePlaceholder: false
        )
        lock.unlock()
        callbacks.forEach { $0(snapshot) }
        availabilityCallbacks.forEach { $0(false) }
    }
}

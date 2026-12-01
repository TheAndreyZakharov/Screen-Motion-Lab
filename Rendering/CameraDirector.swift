import CoreMedia
import Foundation

struct CameraPose: Equatable {
    var centerX: Float
    var centerY: Float
    var zoom: Float
    var bypassMinimumZoom: Bool = false
    var bypassMaximumZoom: Bool = false

    static let overview = CameraPose(centerX: 0.5, centerY: 0.5, zoom: 1, bypassMinimumZoom: true)
}

final class CameraDirector {
    private struct Transition {
        var from: CameraPose
        var midpoint: CameraPose
        var destination: CameraPose
        var elapsed: Double
        var duration: Double
    }

    private let lock = NSLock()
    private var target = CameraPose.overview
    private var current: CameraPose?
    private var velocityX: Float = 0
    private var velocityY: Float = 0
    private var velocityZoom: Float = 0
    private var lastTime = CMTime.invalid
    private var transition: Transition?

    @discardableResult
    func setTarget(_ pose: CameraPose, configuration: CameraConfiguration) -> Bool {
        lock.lock()
        let oldTarget = target
        let nextTarget = CameraPose(
            centerX: min(max(pose.centerX, 0), 1),
            centerY: min(max(pose.centerY, 0), 1),
            zoom: min(max(pose.zoom, 0.5), 8),
            bypassMinimumZoom: pose.bypassMinimumZoom,
            bypassMaximumZoom: pose.bypassMaximumZoom
        )
        let changed = target != nextTarget
        target = nextTarget

        if configuration.reducesMotion {
            let needsUpdate = changed || current != nextTarget
            current = nextTarget
            transition = nil
            velocityX = 0
            velocityY = 0
            velocityZoom = 0
            lock.unlock()
            return needsUpdate
        }

        if configuration.transitionStrategy == .instant {
            current = nextTarget
            velocityX = 0
            velocityY = 0
            velocityZoom = 0
            transition = nil
            lock.unlock()
            return changed
        }
        if configuration.transitionStrategy == .smooth {
            transition = nil
            lock.unlock()
            return changed
        }
        guard changed else {
            lock.unlock()
            return false
        }

        if transition != nil {
            // A new target interrupts the travel path at the current pose. The spring
            // controller then carries its measured velocity toward the replacement.
            // This avoids rewinding to a stale transition origin.
            transition = nil
            lock.unlock()
            return true
        }

        let origin = current ?? oldTarget
        let movement = abs(origin.centerX - nextTarget.centerX)
            + abs(origin.centerY - nextTarget.centerY)
            + abs(log2(max(origin.zoom, 0.5) / max(nextTarget.zoom, 0.5))) * 0.16
        if movement > 0.22 {
            let midpointZoom: Float
            switch configuration.transitionStrategy {
            case .overview: midpointZoom = 1
            case .zoomOut: midpointZoom = 0.5
            case .custom: midpointZoom = configuration.transitionMidpointZoom
            case .smooth, .instant: midpointZoom = 1
            }
            transition = Transition(
                from: origin,
                midpoint: CameraPose(centerX: 0.5, centerY: 0.5, zoom: midpointZoom, bypassMinimumZoom: true),
                destination: nextTarget,
                elapsed: 0,
                duration: Double(configuration.transitionDuration)
            )
        }
        lock.unlock()
        return changed
    }

    func reset(to pose: CameraPose) {
        lock.lock()
        target = pose
        current = pose
        velocityX = 0
        velocityY = 0
        velocityZoom = 0
        lastTime = .invalid
        transition = nil
        lock.unlock()
    }

    func currentPose() -> CameraPose {
        lock.lock()
        defer { lock.unlock() }
        return current ?? target
    }

    func targetPose() -> CameraPose {
        lock.lock()
        defer { lock.unlock() }
        return target
    }

    func isAnimating(configuration: CameraConfiguration) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if transition != nil { return true }
        guard let current else { return false }
        let minimumZoom = target.bypassMinimumZoom ? 0.5 : configuration.minimumZoom
        let maximumZoom = target.bypassMaximumZoom ? 8 : configuration.maximumZoom
        let targetZoom = min(max(target.zoom, minimumZoom), maximumZoom)
        let margin = cameraEdgeMargin(zoom: targetZoom, configuration: configuration)
        let targetX = min(max(target.centerX, margin), 1 - margin)
        let targetY = min(max(target.centerY, margin), 1 - margin)
        return abs(current.centerX - targetX) > 0.001
            || abs(current.centerY - targetY) > 0.001
            || abs(current.zoom - targetZoom) > 0.001
    }

    func pose(at presentationTime: CMTime, configuration: CameraConfiguration) -> CameraPose {
        lock.lock()
        defer { lock.unlock() }

        if current == nil {
            current = target
        }
        guard var current else { return target }
        let frameOrigin = current

        let elapsed: Double
        if presentationTime.isValid, presentationTime.isNumeric, lastTime.isValid, lastTime.isNumeric {
            elapsed = min(max(CMTimeGetSeconds(CMTimeSubtract(presentationTime, lastTime)), 0), 0.1)
        } else {
            elapsed = 1.0 / 60.0
        }
        if presentationTime.isValid, presentationTime.isNumeric {
            lastTime = presentationTime
        }

        switch configuration.animationModel {
        case .spring, .criticallyDampedSpring:
            integrateSpring(&current, elapsed: elapsed, configuration: configuration)
        case .linear, .easeIn, .easeOut, .easeInOut, .custom:
            let basePanResponse = 2.5 + (1 - Double(configuration.panSmoothing)) * 18
            let baseZoomResponse = 2.5 + (1 - Double(configuration.zoomSmoothing)) * 18
            let duration = max(Double(configuration.animationDuration), 0.05)
            let panAlpha = shapedAlpha(1 - exp(-basePanResponse * elapsed / duration), model: configuration.animationModel, configuration: configuration)
            let zoomAlpha = shapedAlpha(1 - exp(-baseZoomResponse * elapsed / duration), model: configuration.animationModel, configuration: configuration)
            let sensitivity = min(max(configuration.motionSensitivity, 0.1), 3)
            current.centerX += (target.centerX - current.centerX) * panAlpha * sensitivity
            current.centerY += (target.centerY - current.centerY) * panAlpha * sensitivity
            current.zoom += (target.zoom - current.zoom) * zoomAlpha * sensitivity
            velocityX = 0
            velocityY = 0
            velocityZoom = 0
        }
        current.bypassMinimumZoom = target.bypassMinimumZoom
        current.bypassMaximumZoom = target.bypassMaximumZoom

        if var transition {
            transition.elapsed += elapsed
            let legDuration = max(transition.duration * 0.5, 0.08)
            if transition.elapsed < legDuration {
                current = interpolate(transition.from, transition.midpoint, progress: transition.elapsed / legDuration, configuration: configuration)
            } else if transition.elapsed < transition.duration {
                let progress = (transition.elapsed - legDuration) / legDuration
                current = interpolate(transition.midpoint, transition.destination, progress: progress, configuration: configuration)
            } else {
                current = transition.destination
                self.transition = nil
            }
            self.transition = self.transition == nil ? nil : transition
            let frameDuration = max(elapsed, 1.0 / 240.0)
            velocityX = (current.centerX - frameOrigin.centerX) / Float(frameDuration)
            velocityY = (current.centerY - frameOrigin.centerY) / Float(frameDuration)
            velocityZoom = (current.zoom - frameOrigin.zoom) / Float(frameDuration)
        }

        let minimumZoom = current.bypassMinimumZoom ? 0.5 : configuration.minimumZoom
        let maximumZoom = current.bypassMaximumZoom ? 8 : configuration.maximumZoom
        let zoom = min(max(current.zoom, minimumZoom), maximumZoom)
        let margin = cameraEdgeMargin(zoom: zoom, configuration: configuration)
        current.centerX = min(max(current.centerX, margin), 1 - margin)
        current.centerY = min(max(current.centerY, margin), 1 - margin)
        current.zoom = zoom
        if transition == nil {
            let targetMaximumZoom = target.bypassMaximumZoom ? 8 : configuration.maximumZoom
            let targetZoom = min(max(target.zoom, minimumZoom), targetMaximumZoom)
            let targetMargin = cameraEdgeMargin(zoom: targetZoom, configuration: configuration)
            let targetX = min(max(target.centerX, targetMargin), 1 - targetMargin)
            let targetY = min(max(target.centerY, targetMargin), 1 - targetMargin)
            if abs(current.centerX - targetX) <= 0.001,
               abs(current.centerY - targetY) <= 0.001,
               abs(current.zoom - targetZoom) <= 0.001 {
                current.centerX = targetX
                current.centerY = targetY
                current.zoom = targetZoom
            }
        }
        self.current = current
        return current
    }

    private func interpolate(_ from: CameraPose, _ to: CameraPose, progress: Double, configuration: CameraConfiguration) -> CameraPose {
        let normalized = Float(min(max(progress, 0), 1))
        let eased: Float
        switch configuration.animationModel {
        case .linear: eased = normalized
        case .easeIn: eased = normalized * normalized
        case .easeOut: eased = 1 - (1 - normalized) * (1 - normalized)
        case .easeInOut, .spring, .criticallyDampedSpring: eased = normalized * normalized * (3 - 2 * normalized)
        case .custom:
            eased = cubicBezierY(
                at: normalized,
                x1: configuration.customCurveControl1X,
                y1: configuration.customCurveControl1Y,
                x2: configuration.customCurveControl2X,
                y2: configuration.customCurveControl2Y
            )
        }
        return CameraPose(
            centerX: from.centerX + (to.centerX - from.centerX) * eased,
            centerY: from.centerY + (to.centerY - from.centerY) * eased,
            zoom: from.zoom + (to.zoom - from.zoom) * eased,
            bypassMinimumZoom: from.bypassMinimumZoom || to.bypassMinimumZoom,
            bypassMaximumZoom: from.bypassMaximumZoom || to.bypassMaximumZoom
        )
    }

    private func cameraEdgeMargin(zoom: Float, configuration: CameraConfiguration) -> Float {
        if configuration.mode == .smart || configuration.mode == .windowFocus { return 0 }
        return min(0.5 / zoom, 0.5)
    }

    // Local spring motion retains velocity when its target changes; long-distance
    // transitions use the selected easing curve over the configured travel duration.
    private func integrateSpring(_ pose: inout CameraPose, elapsed: Double, configuration: CameraConfiguration) {
        let durationScale = 0.42 / Double(max(configuration.animationDuration, 0.05))
        let stiffness = Double(configuration.springStiffness * configuration.motionSensitivity) * durationScale * durationScale
        let damping: Double
        if configuration.animationModel == .criticallyDampedSpring {
            damping = 2 * sqrt(stiffness)
        } else {
            let requestedDamping = Double(configuration.damping) * durationScale
            damping = requestedDamping * (1 - Double(configuration.overshoot) * 1.8)
        }
        let maxAcceleration = Double(configuration.acceleration) * durationScale * durationScale
        let maxPanVelocity = Double(configuration.maximumVelocity * configuration.movementSpeed)
        let maxZoomVelocity = Double(configuration.maximumVelocity * configuration.zoomSpeed)
        var remaining = min(max(elapsed, 0), 0.1)
        while remaining > 0 {
            let step = min(remaining, 1.0 / 120.0)
            integrateAxis(position: &pose.centerX, velocity: &velocityX, target: target.centerX, step: step, stiffness: stiffness, damping: damping, maxAcceleration: maxAcceleration, maxVelocity: maxPanVelocity, deceleration: Double(configuration.deceleration))
            integrateAxis(position: &pose.centerY, velocity: &velocityY, target: target.centerY, step: step, stiffness: stiffness, damping: damping, maxAcceleration: maxAcceleration, maxVelocity: maxPanVelocity, deceleration: Double(configuration.deceleration))
            integrateAxis(position: &pose.zoom, velocity: &velocityZoom, target: target.zoom, step: step, stiffness: stiffness, damping: damping, maxAcceleration: maxAcceleration, maxVelocity: maxZoomVelocity, deceleration: Double(configuration.deceleration))
            remaining -= step
        }
    }

    private func integrateAxis(position: inout Float, velocity: inout Float, target: Float, step: Double, stiffness: Double, damping: Double, maxAcceleration: Double, maxVelocity: Double, deceleration: Double) {
        let error = Double(target - position)
        let velocityIsTowardTarget = error * Double(velocity) > 0
        let isBraking = !velocityIsTowardTarget || abs(error) < abs(Double(velocity)) * step * 2
        let effectiveDamping = isBraking ? max(damping, deceleration) : damping
        var acceleration = error * stiffness - Double(velocity) * effectiveDamping
        acceleration = min(max(acceleration, -maxAcceleration), maxAcceleration)
        velocity = Float(min(max(Double(velocity) + acceleration * step, -maxVelocity), maxVelocity))
        position += velocity * Float(step)
        if abs(error) < 0.0005, abs(velocity) < 0.001 {
            position = target
            velocity = 0
        }
    }

    private func shapedAlpha(_ alpha: Double, model: CameraAnimationModel, configuration: CameraConfiguration) -> Float {
        let value = min(max(alpha, 0), 1)
        let shaped: Double
        switch model {
        case .linear: shaped = value
        case .easeIn: shaped = value * value
        case .easeOut: shaped = 1 - (1 - value) * (1 - value)
        case .easeInOut: shaped = value * value * (3 - 2 * value)
        case .custom:
            shaped = Double(cubicBezierY(at: Float(value), x1: configuration.customCurveControl1X, y1: configuration.customCurveControl1Y, x2: configuration.customCurveControl2X, y2: configuration.customCurveControl2Y))
        case .spring, .criticallyDampedSpring: shaped = value
        }
        return Float(min(max(shaped * Double(configuration.motionSensitivity), 0), 1))
    }

    private func cubicBezierY(at x: Float, x1: Float, y1: Float, x2: Float, y2: Float) -> Float {
        var t = min(max(x, 0), 1)
        for _ in 0..<6 {
            let inverse = 1 - t
            let estimate = 3 * inverse * inverse * t * x1 + 3 * inverse * t * t * x2 + t * t * t
            let derivative = 3 * inverse * inverse * x1 + 6 * inverse * t * (x2 - x1) + 3 * t * t * (1 - x2)
            guard abs(derivative) > 0.0001 else { break }
            t = min(max(t - (estimate - x) / derivative, 0), 1)
        }
        let inverse = 1 - t
        return 3 * inverse * inverse * t * y1 + 3 * inverse * t * t * y2 + t * t * t
    }
}

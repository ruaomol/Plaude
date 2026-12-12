import AppKit

/// Native second-order spring-damper & mini-hop physics for direct tactile
/// desktop-pet interactions (poke recoil, combo hops, petting sway, cursor
/// proximity lean, scroll-wheel nudge, and desktop landing dust).
/// Automatically goes dormant at zero CPU when all springs settle, and yields
/// immediately to Coopanion's carry/flight/walk engine whenever active.
@MainActor final class ClawdInteractivePhysics {
    struct Output {
        var tilt: CGFloat = 0       // degrees
        var scaleX: CGFloat = 1
        var scaleY: CGFloat = 1
        var offsetX: CGFloat = 0    // pt
        var hopY: CGFloat = 0       // pt upward from feet
        var dust: Double?           // 0...1 landing dust puff progress
        var landedSpeed: CGFloat?   // non-nil on the exact frame a mini-hop lands
    }

    private var tilt: CGFloat = 0
    private var tiltVel: CGFloat = 0
    private var targetTilt: CGFloat = 0

    private var squash: CGFloat = 0
    private var squashVel: CGFloat = 0
    private var targetSquash: CGFloat = 0

    private var offsetX: CGFloat = 0
    private var offsetXVel: CGFloat = 0

    private var hopY: CGFloat = 0
    private var hopVy: CGFloat = 0

    private var dustProgress: Double?

    var isActive: Bool {
        abs(tilt) > 0.04 || abs(tiltVel) > 0.15 || abs(targetTilt) > 0.04 ||
        abs(squash) > 0.0015 || abs(squashVel) > 0.01 || abs(targetSquash) > 0.0015 ||
        abs(offsetX) > 0.05 || abs(offsetXVel) > 0.2 ||
        hopY > 0.05 || abs(hopVy) > 0.5 ||
        dustProgress != nil
    }

    func reset() {
        tilt = 0; tiltVel = 0; targetTilt = 0
        squash = 0; squashVel = 0; targetSquash = 0
        offsetX = 0; offsetXVel = 0
        hopY = 0; hopVy = 0
        dustProgress = nil
    }

    func setProximityLean(_ degrees: CGFloat) {
        let clamped = min(3.4, max(-3.4, degrees))
        if abs(targetTilt - clamped) > 0.05 {
            targetTilt = clamped
        }
    }

    func poke(fromLeft: Bool, combo: Int) {
        let sign: CGFloat = fromLeft ? 1 : -1
        let boost = CGFloat(min(3, max(1, combo)))
        tiltVel += sign * (120 + 28 * boost)
        squashVel += 1.45 + 0.25 * boost
        offsetXVel += sign * (42 + 12 * boost)
        if combo >= 2 && hopY < 2 {
            hopVy = 180 + 28 * boost
            squash = -0.08 // crisp takeoff stretch
        }
    }

    func stroke(velocityX: CGFloat) {
        let clamped = min(1, max(-1, velocityX / 360))
        targetTilt = clamped * 5.2
        targetSquash = 0.045
        tiltVel += clamped * 38
    }

    func clearStroke() {
        if abs(targetSquash) > 0.001 { targetSquash = 0 }
        if abs(targetTilt) > 3.5 { targetTilt = 0 }
    }

    func nudge(deltaX: CGFloat, deltaY: CGFloat) {
        let nx = min(1, max(-1, deltaX / 18))
        let ny = min(1, max(-1, deltaY / 18))
        tiltVel += nx * 95
        offsetXVel += nx * 36
        squashVel += ny * 1.1
        if ny > 0.45 && hopY < 1 {
            hopVy = max(hopVy, 125 * ny)
        }
    }

    func triggerImpact(intensity: CGFloat, horizontalSign: CGFloat = 0) {
        let level = min(1.5, max(0.35, intensity))
        squashVel += 1.8 * level
        tiltVel += horizontalSign * 85 * level
        dustProgress = 0
    }

    func step(_ rawDt: Double) -> Output {
        let dt = CGFloat(min(0.033, max(0.001, rawDt)))
        var landedSpeed: CGFloat? = nil

        // Tilt spring (soft rubbery recovery)
        let wTilt: CGFloat = 20.0, zTilt: CGFloat = 0.46
        let aTilt = -wTilt * wTilt * (tilt - targetTilt) - 2 * zTilt * wTilt * tiltVel
        tiltVel += aTilt * dt
        tilt = min(18, max(-18, tilt + tiltVel * dt))

        // Volume-preserving squash & stretch spring
        let wSq: CGFloat = 25.0, zSq: CGFloat = 0.50
        let aSq = -wSq * wSq * (squash - targetSquash) - 2 * zSq * wSq * squashVel
        squashVel += aSq * dt
        squash = min(0.14, max(-0.14, squash + squashVel * dt))

        // Horizontal recoil spring
        let wX: CGFloat = 19.0, zX: CGFloat = 0.54
        let aX = -wX * wX * offsetX - 2 * zX * wX * offsetXVel
        offsetXVel += aX * dt
        offsetX = min(10, max(-10, offsetX + offsetXVel * dt))

        // Gravity mini-hop with floor landing squash & dust puff
        if hopY > 0 || hopVy != 0 {
            let gravity: CGFloat = -1080
            hopVy += gravity * dt
            hopY += hopVy * dt
            if hopY <= 0 {
                let impactSpeed = abs(hopVy)
                hopY = 0
                hopVy = 0
                if impactSpeed > 65 {
                    landedSpeed = impactSpeed
                    let norm = min(1.2, impactSpeed / 260)
                    squashVel += 2.1 * norm
                    dustProgress = 0
                }
            }
        }

        // Landing dust decay (0 -> 1 over ~0.34s)
        if var p = dustProgress {
            p += Double(dt) / 0.34
            dustProgress = p >= 1 ? nil : p
        }

        // Smooth decay of transient targetSquash back to neutral
        if abs(targetSquash) > 0.0005 {
            targetSquash *= max(0, 1 - dt * 5.5)
        } else {
            targetSquash = 0
        }

        let sx = max(0.84, min(1.16, 1 + squash))
        let sy = max(0.84, min(1.16, 1 - squash * 1.12))
        return Output(
            tilt: tilt,
            scaleX: sx,
            scaleY: sy,
            offsetX: offsetX,
            hopY: hopY,
            dust: dustProgress,
            landedSpeed: landedSpeed
        )
    }
}

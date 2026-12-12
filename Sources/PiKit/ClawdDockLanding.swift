import Foundation

/// A return to the composer has an airborne approach, a brief contact hold,
/// a planted crouch, then a small recovery. Coordinates use AppKit's y-up axis.
public struct ClawdDockLanding {
    public struct Frame {
        public var travel: Double
        public var height: Double = 0
        public var scaleX: Double = 1
        public var scaleY: Double = 1
        public var tilt: Double = 0
        public var dust: Double? = nil
        public var finished = false
    }
    public let flight: Double
    public let duration: Double
    private let arc: Double
    private let lean: Double
    private let strength: Double
    public init(distance: Double, velocity: Double, direction: Double, scale: Double = 1) {
        flight = min(0.58, max(0.28, distance / 1500))
        duration = flight + 0.66
        arc = min(64, max(18, distance * 0.075)) * scale
        lean = min(10, max(-10, direction * 0.012))
        strength = min(1.15, max(1, velocity / 1400))
    }
    public func frame(at time: Double) -> Frame {
        let t = max(0, time)
        if t < flight {
            let p = t / flight
            // Ease the horizontal approach; the arc falls into contact instead
            // of decelerating to a floating stop above the anchor.
            let travel = 1 - pow(1 - p, 2)
            let stretch = sin(p * .pi)
            return Frame(travel: travel, height: sin(p * .pi) * arc,
                         scaleX: 1 - 0.05 * stretch, scaleY: 1 + 0.10 * stretch,
                         tilt: lean * stretch)
        }
        let contact = t - flight
        let dust = contact < 0.50 ? contact / 0.50 : nil
        if contact < 0.045 {
            let hit = contact / 0.045
            return Frame(travel: 1, scaleX: 1 + 0.22 * hit * strength, scaleY: 1 - 0.30 * hit * strength, dust: dust)
        }
        if contact < 0.19 {
            return Frame(travel: 1, scaleX: 1 + 0.22 * strength, scaleY: 1 - 0.30 * strength, dust: dust)
        }
        let p = min(1, (contact - 0.19) / 0.47)
        // A damped recovery passes through standing once, then settles.
        let spring = exp(-5 * p) * cos(2.2 * .pi * p) * pow(1 - p, 2)
        return Frame(travel: 1, scaleX: 1 + 0.22 * spring * strength, scaleY: 1 - 0.30 * spring * strength,
                     dust: dust, finished: t >= duration)
    }
}

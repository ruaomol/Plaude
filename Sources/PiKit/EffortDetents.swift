import Foundation

/// Continuous pointer tracking with a soft magnetic well at each real effort level.
/// Hysteresis prevents repeated detent feedback when the pointer jitters at a boundary.
public struct EffortDetents {
    public static let maximum = Double(ReasoningState.levels.count - 1)
    public let maximum: Double
    public private(set) var rawValue: Double
    public private(set) var selected: Int
    private var grabOffset = 0.0
    public init(value: Double, maximum: Double = Self.maximum) {
        let cap = max(1, maximum.isFinite ? maximum : Self.maximum)
        self.maximum = cap
        rawValue = Self.clamp(value, maximum: cap); selected = Int(rawValue.rounded())
    }
    public var displayValue: Double { Self.magnetized(rawValue, maximum: maximum) }
    public mutating func begin(pointer: Double, grabbingThumb: Bool) {
        grabOffset = grabbingThumb ? pointer - rawValue : 0
        move(pointer: pointer)
    }
    public mutating func move(pointer: Double) { setRaw(pointer - grabOffset) }
    public mutating func scroll(by delta: Double) { setRaw(rawValue + delta) }
    @discardableResult public mutating func settle() -> Int {
        selected = Int(rawValue.rounded()); rawValue = Double(selected); grabOffset = 0
        return selected
    }
    private mutating func setRaw(_ value: Double) {
        rawValue = Self.clamp(value, maximum: maximum)
        if abs(rawValue - Double(selected)) > 0.56 { selected = Int(rawValue.rounded()) }
    }
    public static func magnetized(_ value: Double, maximum: Double = Self.maximum) -> Double {
        let raw = clamp(value, maximum: maximum), nearest = raw.rounded(), delta = raw - nearest
        let t = min(1, abs(delta) / 0.5)
        let smooth = t * t * (3 - 2 * t)
        return nearest + delta * (0.18 + 0.82 * smooth)
    }
    private static func clamp(_ value: Double, maximum: Double) -> Double {
        min(maximum, max(0, value.isFinite ? value : 0))
    }
}

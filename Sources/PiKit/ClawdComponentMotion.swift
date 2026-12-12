import Foundation
import CoreGraphics

public enum ClawdComponentAction: String, CaseIterable, Sendable {
    case carry, swap, squeeze, wipe, nudge, peel, compress
}

/// Presentation only: the actual component renders this pose without changing its value.
public struct ClawdComponentMotion {
    public let offset: CGSize
    public let scale: CGSize
    public let rotation: Double
    public let visible: CGFloat
    public init(action: ClawdComponentAction, progress: CGFloat, travel: CGSize = .zero, partner: Bool = false) {
        let p = min(1, max(0, progress)), sign: CGFloat = partner ? -1 : 1
        var offset = CGSize.zero, scale = CGSize(width: 1, height: 1), rotation = 0.0, visible: CGFloat = 1
        switch action {
        case .carry:
            offset = CGSize(width: travel.width * p, height: travel.height * p - sin(p * .pi) * 5)
            rotation = Double(sin(p * .pi * 2) * 3)
        case .swap:
            offset = CGSize(width: travel.width * p * sign, height: travel.height * p * sign + sin(p * .pi) * (partner ? 18 : -18))
        case .squeeze:
            scale = CGSize(width: 1 - 0.55 * p, height: 1 + 0.24 * p)
        case .compress:
            scale = CGSize(width: 1 - 0.025 * p, height: 1 - 0.28 * p)
        case .wipe:
            visible = 1 - p
        case .nudge:
            offset = CGSize(width: 24 * p, height: -sin(p * .pi) * 3)
            rotation = Double(-4 * p)
        case .peel:
            offset = CGSize(width: -18 * p, height: -25 * p)
            rotation = Double(-18 * p)
        }
        self.offset = offset; self.scale = scale; self.rotation = rotation; self.visible = visible
    }
}

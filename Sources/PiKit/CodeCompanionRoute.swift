import Foundation
import CoreGraphics

/// Workbench routes stay attached to the input rim and its neighboring toolbar.
/// All endpoints are constrained so the same choreography works in narrow panes.
public struct CodeCompanionRoute {
    public let rim: CGRect
    public let bounds: CGRect
    public init(rim: CGRect, bounds: CGRect) { self.rim = rim; self.bounds = bounds }
    public var dock: CGPoint { constrained(CGPoint(x: rim.maxX - 28, y: rim.minY - 36)) }
    public func destination(target: CGRect, patrol: Bool) -> CGPoint {
        constrained(CGPoint(x: patrol ? rim.minX + min(160, rim.width * 0.35) : target.midX - min(20, target.width * 0.2), y: patrol ? dock.y : target.minY - 36))
    }
    public func route(from start: CGPoint, to end: CGPoint) -> [CGPoint] {
        let start = constrained(start), end = constrained(end)
        var points = [start]
        if max(start.y, end.y) > rim.minY {
            // Take the rounded right corner to reach the lower controls.
            let edge = constrained(CGPoint(x: rim.maxX - 24, y: dock.y))
            if start.y > rim.minY { points.append(constrained(CGPoint(x: edge.x, y: start.y))); points.append(edge) }
            if end.y > rim.minY { points.append(edge); points.append(constrained(CGPoint(x: edge.x, y: end.y))) }
        }
        if end.y < rim.minY - 28 { points.append(constrained(CGPoint(x: end.x, y: dock.y))) }
        points.append(end)
        return points.reduce(into: []) { result, point in
            if let last = result.last, hypot(point.x - last.x, point.y - last.y) < 1 { return }
            result.append(point)
        }
    }
    private func constrained(_ p: CGPoint) -> CGPoint {
        let inset = min(30, bounds.width / 2), vertical = min(24, bounds.height / 2)
        return CGPoint(x: min(max(p.x, bounds.minX + inset), bounds.maxX - inset), y: min(max(p.y, bounds.minY + vertical), bounds.maxY - vertical))
    }
}

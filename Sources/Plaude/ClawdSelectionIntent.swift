import CoreGraphics
import Foundation

/// The retained AX reader reports the focused selection after any left drag.
/// It cannot tell a new text selection from old text left behind while a file,
/// image, window or control is dragged. Validate that evidence at the native
/// boundary without AX calls or waiting for a selection read on the event tap.
struct ClawdSelectionIntent {
    private struct Gesture {
        let origin: CGPoint
        let dragRevision: Int
        var release: CGPoint?
        var releasedAt: TimeInterval?
    }
    private var gesture: Gesture?
    private(set) var generation = UUID()

    mutating func begin(at point: CGPoint, dragRevision: Int) {
        generation = UUID()
        gesture = Gesture(origin: point, dragRevision: dragRevision)
    }
    mutating func end(at point: CGPoint, now: TimeInterval) {
        gesture?.release = point
        gesture?.releasedAt = now
    }
    mutating func cancel() { generation = UUID(); gesture = nil }

    func matches(anchor: CGPoint, dragRevision: Int, now: TimeInterval) -> Bool {
        guard let gesture, let release = gesture.release, let releasedAt = gesture.releasedAt,
              now >= releasedAt, now - releasedAt < 2,
              gesture.dragRevision == dragRevision,
              hypot(anchor.x - release.x, anchor.y - release.y) < 1 else { return false }
        return true
    }
    func accepts(anchor: CGPoint, bounds: CGRect?, dragRevision: Int, now: TimeInterval) -> Bool {
        guard matches(anchor: anchor, dragRevision: dragRevision, now: now), let gesture else { return false }
        // An AX result may arrive after the next press/release. Matching its
        // anchor and bounded lifetime keeps it attached to the actual gesture.
        // Missing geometry cannot establish text selection intent; fail closed
        // rather than presenting unrelated focused text at an arbitrary drop.
        guard let bounds, !bounds.isNull, !bounds.isInfinite,
              bounds.minX.isFinite, bounds.minY.isFinite,
              bounds.width.isFinite, bounds.height.isFinite,
              bounds.width >= 1, bounds.height >= 1 else { return false }
        return bounds.insetBy(dx: -12, dy: -8).contains(gesture.origin)
    }
}

import SwiftUI

enum ClawdSurfaceArrivalKind { case input, menu, reply }

struct ClawdSurfaceArrivalEvent: Equatable {
    var revision = 0
    var kind = ClawdSurfaceArrivalKind.reply
    var duration: Double { kind == .menu ? 0.20 : 0.28 }
    var initialScale: CGFloat { kind == .input ? 0.94 : kind == .menu ? 0.95 : 0.96 }
}

/// Quiet Claude-aligned critically damped spring arrival anchored to the bubble
/// tail, replacing bouncy overshoot with crisp lift-and-settle physicality.
struct ClawdSurfaceArrival: ViewModifier {
    let event: ClawdSurfaceArrivalEvent
    let reduced: Bool
    let anchor: UnitPoint
    @ViewState private var entered = true

    private var liftOffset: CGFloat {
        guard !reduced, !entered, event.kind != .menu else { return 0 }
        return anchor.y < 0.5 ? -5 : 5
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(reduced || entered ? 1 : event.initialScale, anchor: event.kind == .menu ? .center : anchor)
            .offset(y: liftOffset)
            .opacity(reduced || entered || event.kind == .reply ? 1 : 0)
            .task(id: event.revision) {
                guard event.revision > 0, !reduced else { entered = true; return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { entered = false }
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: event.duration, dampingFraction: 0.84)) { entered = true }
            }
    }
}

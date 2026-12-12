import Foundation
import PiKit

/// Same-emotion deduplication and overlapping transitions follow Amadeus's
/// expression controller. A burst coalesces to its latest face; speech never waits.
struct ClawdCallExpression {
    private(set) var current=CompanionExpression.neutral
    private var pending:CompanionExpression?
    private var changedAt = -Double.infinity
    mutating func request(_ expression:CompanionExpression,at time:Double) {
        pending=expression == current ? nil:expression
        advance(at:time)
    }
    mutating func advance(at time:Double) {
        guard let pending,time-changedAt>=1.2 else { return }
        current=pending;self.pending=nil;changedAt=time
    }
}

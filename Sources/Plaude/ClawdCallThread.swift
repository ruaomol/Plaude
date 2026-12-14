import SwiftUI
import PiKit

/// A bounded, non-persistent projection of keyboard turns. Voice is rendered
/// independently by the call accessory beside the composer mascot.
struct ClawdCallLine: Identifiable, Equatable {
    let id: UInt64
    let input: Bool
    let text: String
}

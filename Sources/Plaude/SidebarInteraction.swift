import Foundation

/// Claude 2.42304.2: Jt/Ht/Ut/Wt, Yu/Xu/$u and pc. Pure policy shared by
/// native pointer tracking, keyboard input and regression checks.
enum SidebarInteraction {
    static let minimum = 200.0
    static let maximum = 420.0
    static let dragThreshold = 3.0
    static func maximum(windowWidth: Double) -> Double { min(maximum,max(minimum,floor(windowWidth)-330)) }
    static func clamped(_ width: Double, maximum: Double) -> Double { min(maximum,max(minimum,width)) }
    static func keyboardStep(shift: Bool) -> Double { shift ? 32 : 8 }
}

struct SidebarResizeSession {
    let savedWidth: Double
    let beganExpanded: Bool
    var moved = false
    var proposedWidth: Double
    var expanded: Bool
    init(width: Double, expanded: Bool) {
        savedWidth = width; beganExpanded = expanded; self.expanded = expanded
        proposedWidth = expanded ? width : 0
    }
    mutating func update(delta: Double, maximum: Double) {
        if abs(delta) > SidebarInteraction.dragThreshold { moved = true }
        guard moved else { return }
        let proposed = (beganExpanded ? savedWidth : 0) + delta
        expanded = proposed >= SidebarInteraction.minimum/2
        if expanded { proposedWidth = SidebarInteraction.clamped(proposed,maximum:maximum) }
    }
}

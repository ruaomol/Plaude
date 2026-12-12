import AppKit
import SwiftUI

/// The window owner samples the rendered control, including its current
/// animation position, instead of guessing an anchor from a screenshot.
struct ClawdCallSideAnchor:NSViewRepresentable {
    let tray:ClawdCallIslandPresentation.Tray
    let presentation:ClawdCallIslandPresentation
    final class Anchor:NSView {
        override func hitTest(_ point:NSPoint)->NSView? { nil }
    }
    func makeNSView(context:Context)->Anchor { let view=Anchor();view.setAccessibilityElement(false);return view }
    func updateNSView(_ view:Anchor,context:Context) { presentation.registerSideAnchor?(tray,view) }
}

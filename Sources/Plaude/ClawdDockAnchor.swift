import SwiftUI
import AppKit

/// The same native pet window is attached here as a child of the main window.
/// Dragging outside removes that parent relationship; no second sprite is
/// created and the playing SVG timeline survives the handoff.
struct ClawdDockAnchor: NSViewRepresentable {
    @EnvironmentObject private var preferences: InterfacePreferences
    var role: ClawdRole = .assistant
    var mischievous = false
    var mirrored = false
    var onReady: (() -> Void)?
    func makeNSView(context: Context) -> AnchorView { AnchorView() }
    func updateNSView(_ view: AnchorView, context: Context) {
        view.report = { [weak preferences] view in preferences?.clawdDockAnchorChanged?(view, role, mischievous, mirrored, onReady) }
        view.report?(view)
    }
    static func dismantleNSView(_ view: AnchorView, coordinator: ()) { view.report = nil }
    final class AnchorView: NSView {
        var report: ((NSView) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); report?(self) }
        override func layout() { super.layout(); report?(self) }
    }
}

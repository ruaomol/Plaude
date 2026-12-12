import SwiftUI
import AppKit

/// Local AppKit tracking keeps global coordinates stable while the panel moves.
/// A drag consumes the click; the underlying SwiftUI button retains its AX action.
struct ClawdCallIslandDragHandle: NSViewRepresentable {
    let presentation: ClawdCallIslandPresentation
    final class TrackingView: NSView {
        var presentation: ClawdCallIslandPresentation?
        private var down: CGPoint?
        private var dragging=false
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds,cursor:.openHand) }
        override func mouseDown(with event: NSEvent) {
            down=window?.convertPoint(toScreen:event.locationInWindow);dragging=false
        }
        override func mouseDragged(with event: NSEvent) {
            guard let down,let point=window?.convertPoint(toScreen:event.locationInWindow) else { return }
            if !dragging,hypot(point.x-down.x,point.y-down.y)>=5 {
                dragging=true;presentation?.beginDrag?(down)
            }
            if dragging { NSCursor.closedHand.set();presentation?.updateDrag?(point) }
        }
        override func mouseUp(with event: NSEvent) {
            guard down != nil else { return }
            let point=window?.convertPoint(toScreen:event.locationInWindow)
            down=nil
            if dragging,let point { presentation?.endDrag?(point) }
            else { presentation?.activateCharacter() }
            dragging=false;NSCursor.openHand.set()
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { down=nil;dragging=false }
        }
    }
    func makeNSView(context: Context) -> TrackingView { let view=TrackingView();view.presentation=presentation;view.setAccessibilityElement(false);return view }
    func updateNSView(_ view: TrackingView, context: Context) { view.presentation=presentation }
}

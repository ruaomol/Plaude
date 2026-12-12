import SwiftUI
import AppKit

struct WindowDragArea: NSViewRepresentable {
    var excluding:[CGRect]=[]
    var preservesResizeEdges=false
    var manual=false
    final class DragView: NSView {
        var excluding:[CGRect]=[]
        var preservesResizeEdges=false
        var manual=false
        private var downPoint=CGPoint.zero
        private var downOrigin=CGPoint.zero
        private var dragging=false
        override var isFlipped:Bool { true }
        override func hitTest(_ point:NSPoint)->NSView? {
            let local=convert(point,from:superview)
            return (preservesResizeEdges && !bounds.insetBy(dx:6,dy:6).contains(local)) || excluding.contains(where: { $0.contains(local) }) ? nil:super.hitTest(point)
        }
        override var mouseDownCanMoveWindow: Bool { !manual }
        override func acceptsFirstMouse(for event:NSEvent?)->Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard manual else { window?.performDrag(with:event);return }
            // Same local tracking as the existing desktop pet: borderless
            // nonactivating panels do not depend on a title-bar drag session.
            dragging=true;downPoint=window?.convertPoint(toScreen:event.locationInWindow) ?? .zero;downOrigin=window?.frame.origin ?? .zero
        }
        override func mouseDragged(with event:NSEvent) {
            guard manual,dragging else { return }
            let point=window?.convertPoint(toScreen:event.locationInWindow) ?? downPoint
            window?.setFrameOrigin(CGPoint(x:downOrigin.x+point.x-downPoint.x,y:downOrigin.y+point.y-downPoint.y))
        }
        override func mouseUp(with event:NSEvent) { dragging=false }
    }
    func makeNSView(context: Context) -> DragView { let view=DragView();view.excluding=excluding;view.preservesResizeEdges=preservesResizeEdges;view.manual=manual;return view }
    func updateNSView(_ nsView: DragView, context: Context) { nsView.excluding=excluding;nsView.preservesResizeEdges=preservesResizeEdges;nsView.manual=manual }
}

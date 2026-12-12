import AppKit
import SwiftUI

enum SidebarPeekGeometry {
    /// The collapsed sidebar's overlay sits above the transcript. Keep its
    /// preview from claiming the narrow, centered conversation rail.
    static func isTurnRail(_ point: NSPoint, in bounds: NSRect) -> Bool {
        let height = min(240, bounds.height)
        return NSRect(x:0, y:(bounds.height-height)/2, width:64, height:height).contains(point)
    }
}

/// The preview is an overlay: pointer travel never resizes the transcript.
/// This observer also bridges AppKit text selection views without taking events.
struct SidebarPeekMonitor: NSViewRepresentable {
    @EnvironmentObject var store: AppStore
    let width: CGFloat
    func makeNSView(context: Context) -> PeekView { PeekView() }
    func updateNSView(_ view: PeekView, context: Context) { view.store = store; view.sidebarWidth = width }
    final class PeekView: NSView {
        weak var store: AppStore?
        var sidebarWidth: CGFloat = 288
        private var monitor: Any?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            window?.acceptsMouseMovedEvents = true
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown]) { [weak self] event in
                if let self, let store = self.store, self.window == event.window, !store.sidebarVisible {
                    let point = self.convert(event.locationInWindow, from: nil)
                    let overTurnRail = store.sidebarPreview && SidebarPeekGeometry.isTurnRail(point, in:self.bounds)
                    let region = store.sidebarPreview ? CGRect(x: 0, y: 0, width: self.sidebarWidth + 12, height: self.bounds.height) : CGRect(x: 84, y: 10, width: 24, height: 28)
                    store.sidebarPointer(insidePreview:region.contains(point),overTurnRail:overTurnRail,mouseDown:event.type == .leftMouseDown)
                }
                return event
            }
        }
        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

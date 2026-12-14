import AppKit
import SwiftUI

/// A native hit area for the floating tool, with travel measured in stable window coordinates.
struct PiriAttachmentToolDragHandle: NSViewRepresentable {
    let onDrag: (CGSize?) -> Void

    func makeNSView(context: Context) -> Handle { Handle(frame: .zero) }

    func updateNSView(_ handle: Handle, context: Context) {
        handle.onDrag = onDrag
    }

    final class Handle: NSView {
        var onDrag: ((CGSize?) -> Void)?
        private var press: CGPoint?
        private var dragging = false

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(visibleRect, cursor: dragging ? .closedHand : .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            press = event.locationInWindow
            dragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let press else { return }
            let delta = CGSize(width: event.locationInWindow.x - press.x,
                               height: press.y - event.locationInWindow.y)
            guard dragging || hypot(delta.width, delta.height) >= 2 else { return }
            dragging = true
            NSCursor.closedHand.set()
            onDrag?(delta)
        }

        override func mouseUp(with event: NSEvent) {
            if dragging { mouseDragged(with: event) }
            press = nil
            dragging = false
            onDrag?(nil)
            window?.invalidateCursorRects(for: self)
            if bounds.contains(convert(event.locationInWindow, from: nil)) { NSCursor.openHand.set() }
        }
    }
}

/// Observes primary clicks on non-editor content without replacing AppKit/WebKit event handling.
struct PiriAttachmentCanvasClick: NSViewRepresentable {
    let protectsImageSelection: Bool
    let shouldDismiss: (CGPoint, CGSize) -> Bool
    let onDismiss: () -> Void

    func makeNSView(context: Context) -> Area { Area(frame: .zero) }

    func updateNSView(_ area: Area, context: Context) {
        area.protectsImageSelection = protectsImageSelection
        area.shouldDismiss = shouldDismiss
        area.onDismiss = onDismiss
    }

    static func dismantleNSView(_ area: Area, coordinator: ()) { area.detach() }

    final class Area: NSView {
        var protectsImageSelection = false
        var shouldDismiss: ((CGPoint, CGSize) -> Bool)?
        var onDismiss: (() -> Void)?
        private var monitor: Any?
        private var press: CGPoint?

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) {
                [weak self] event in
                MainActor.assumeIsolated { self?.receive(event) }
                return event
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            press = nil
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        private func receive(_ event: NSEvent) {
            guard event.window === window else {
                press = nil
                return
            }
            let point = convert(event.locationInWindow, from: nil)
            if event.type == .leftMouseDown {
                press = isOutsideTool(at: point) ? point : nil
                return
            }
            guard let start = press else { return }
            if hypot(point.x - start.x, point.y - start.y) > 4 {
                press = nil
                return
            }
            if event.type == .leftMouseUp {
                press = nil
                guard isOutsideTool(at: point) else { return }
                DispatchQueue.main.async { [weak self] in self?.onDismiss?() }
            }
        }

        private func isOutsideTool(at point: CGPoint) -> Bool {
            guard bounds.contains(point), shouldDismiss?(point, bounds.size) == true else { return false }
            if protectsImageSelection, let host = window?.contentView {
                return !PiriAttachmentMediaPreview.containsImageSelection(at: convert(point, to: nil), in: host)
            }
            return true
        }
    }
}

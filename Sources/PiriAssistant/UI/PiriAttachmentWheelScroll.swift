import AppKit
import SwiftUI

/// Place this inside a horizontal SwiftUI scroll view's content so the marker
/// can identify its native scroll view without replacing the hosted controls.
struct PiriAttachmentWheelScroll: NSViewRepresentable {
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {}

    static func dismantleNSView(_ view: Marker, coordinator: ()) {
        view.stopMonitoring()
    }

    final class Marker: NSView {
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.routeWheel(event) == true ? nil : event
            }
        }

        func stopMonitoring() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        private func routeWheel(_ event: NSEvent) -> Bool {
            let reservedModifiers: NSEvent.ModifierFlags = [.shift, .control, .option, .command]
            guard event.scrollingDeltaX == 0, event.scrollingDeltaY.isFinite, event.scrollingDeltaY != 0,
                  event.phase.isEmpty, event.momentumPhase.isEmpty,
                  event.modifierFlags.intersection(reservedModifiers).isEmpty,
                  let window, window === event.window, window.isVisible, window.isKeyWindow, NSApp.isActive,
                  !isHiddenOrHasHiddenAncestor, let scrollView = enclosingScrollView else { return false }

            let clip = scrollView.contentView
            let before = clip.bounds
            guard before.contains(clip.convert(event.locationInWindow, from: nil)) else { return false }

            // AppKit reports wheel detents in lines and precise unmanaged wheel
            // movement in points. Gesture-phase and horizontal events stay native.
            let distance = -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 28)
            guard let target = Self.horizontalTarget(in: clip, distance: distance) else { return false }
            clip.scroll(to: target)
            scrollView.reflectScrolledClipView(clip)
            guard abs(clip.bounds.minX - before.minX) > 0.25 else { return false }
            scrollView.flashScrollers()
            return true
        }

        private static func horizontalTarget(in clip: NSClipView, distance: CGFloat) -> NSPoint? {
            let before = clip.bounds
            guard clip.documentRect.width - before.width > 0.5 else { return nil }
            let target = clip.constrainBoundsRect(before.offsetBy(dx: distance, dy: 0))
            let movement = target.minX - before.minX
            guard abs(movement) > 0.25, movement.sign == distance.sign else { return nil }
            return NSPoint(x: target.minX, y: before.minY)
        }
    }
}

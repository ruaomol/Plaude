import ApplicationServices
import Foundation

/// Chromium can return a zero AXBoundsForRange while its TextMarker range has
/// real screen geometry. Read that alternate native API off the event tap and
/// main thread, for the same PID and exact selected text. Never simulate Copy
/// or substitute the entire focused view/window as a selection rectangle.
enum ClawdSelectionGeometry {
    static func usable(_ rect: CGRect?) -> Bool {
        guard let rect else { return false }
        return !rect.isNull && !rect.isInfinite && rect.minX.isFinite && rect.minY.isFinite &&
            rect.width.isFinite && rect.height.isFinite && rect.width >= 1 && rect.height >= 1
    }

    static func textMarkerBounds(pid: pid_t, text: String, anchor: CGPoint) -> CGRect? {
        guard pid > 0, !text.isEmpty else { return nil }
        let app = AXUIElementCreateApplication(pid), deadline = ProcessInfo.processInfo.systemUptime + 0.5
        AXUIElementSetMessagingTimeout(app, 0.1)
        func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
            return value
        }
        func element(_ value: CFTypeRef?) -> AXUIElement? {
            guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
            return (value as! AXUIElement)
        }
        func bounds(_ node: AXUIElement) -> CGRect? {
            AXUIElementSetMessagingTimeout(node, 0.1)
            var owner: pid_t = 0
            guard AXUIElementGetPid(node, &owner) == .success, owner == pid,
                  let selected = attribute(node, kAXSelectedTextAttribute) as? String,
                  selected.trimmingCharacters(in: .whitespacesAndNewlines) == text,
                  let marker = attribute(node, "AXSelectedTextMarkerRange"),
                  ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            var value: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(node, "AXBoundsForTextMarkerRange" as CFString, marker, &value) == .success,
                  let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
            var rect = CGRect.zero
            guard AXValueGetValue(value as! AXValue, .cgRect, &rect), usable(rect) else { return nil }
            return rect
        }
        if let focused = element(attribute(app, kAXFocusedUIElementAttribute)), let rect = bounds(focused) { return rect }
        // A browser may focus a different WebArea than the one under release
        // (e.g. split views). Check its actual hit element and bounded parents.
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(anchor.x), Float(anchor.y), &hit) == .success else { return nil }
        for _ in 0..<6 {
            guard let node = hit, ProcessInfo.processInfo.systemUptime < deadline else { break }
            if let rect = bounds(node) { return rect }
            hit = element(attribute(node, kAXParentAttribute))
        }
        return nil
    }
}

import AppKit
import ApplicationServices
import os.lock

/// Reads the selected text from the application that received the gesture. AX messages are kept off
/// the UI thread so browsers can finish rendering their own selection popovers.
enum PiriSelectedText {
    struct Result: @unchecked Sendable {
        let text: String
        let quartzBounds: CGRect
        let ownerPID: pid_t
        fileprivate let source: AXUIElement
        fileprivate let window: AXUIElement?

        func matches(process: pid_t, window targetWindow: AXUIElement, field: AXUIElement) -> Bool {
            guard ownerPID == process, let window else { return false }
            return CFEqual(window, targetWindow) && CFEqual(source, field)
        }
    }

    private static let awakened = OSAllocatedUnfairLock(initialState: [pid_t: String]())
    private static let controls: Set<String> = [
        "AXScrollBar", "AXSlider", "AXSplitter", "AXValueIndicator", "AXGrowArea", "AXSecureTextField"
    ]
    private static let containers: Set<String> = [
        "AXWindow", "AXGroup", "AXScrollArea", "AXSplitGroup", "AXLayoutArea", "AXWebArea", "AXTextArea"
    ]

    static func prepare(at point: CGPoint) {
        guard let target = application(at: point), let bundle = target.bundleIdentifier,
              !bundle.hasPrefix("com.apple.") else { return }

        let pid = target.processIdentifier
        let instance = "\(bundle):\(target.launchDate?.timeIntervalSince1970 ?? 0)"
        let shouldWake = awakened.withLock { apps in
            guard apps[pid] != instance else { return false }
            if apps.count >= 100 { apps.removeAll(keepingCapacity: true) }
            apps[pid] = instance
            return true
        }
        guard shouldWake else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.16)
        // Chromium and Electron materialize their AXWebArea trees lazily, using different switches.
        for attribute in ["AXEnhancedUserInterface", "AXManualAccessibility"] {
            _ = AXUIElementSetAttributeValue(app, attribute as CFString, kCFBooleanTrue)
        }
    }

    static func read(from origin: CGPoint, to release: CGPoint) -> Result? {
        guard AXIsProcessTrusted(), let target = application(at: origin) else { return nil }
        let pid = target.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        let deadline = ProcessInfo.processInfo.systemUptime + 0.45
        let midpoint = CGPoint(x: (origin.x + release.x) * 0.5, y: (origin.y + release.y) * 0.5)

        let startPath = ancestry(from: element(at: origin, in: app), until: deadline, limit: 14)
        guard !startPath.prefix(4).contains(where: { controls.contains(role(of: $0)) }) else { return nil }
        var hitPath = startPath
        if hypot(release.x - origin.x, release.y - origin.y) > 6 {
            for point in [midpoint, release] where ProcessInfo.processInfo.systemUptime < deadline {
                hitPath.append(contentsOf: ancestry(from: element(at: point, in: app), until: deadline, limit: 14))
            }
        }

        // A floating toolbar can steal focus from a selected web area. Consider both the focused
        // element and the ancestors of the pointer samples to find the underlying selection.
        var candidates = ancestry(from: elementAttribute(app, kAXFocusedUIElementAttribute), until: deadline, limit: 12)
        candidates.append(contentsOf: hitPath)
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.10)
        if ProcessInfo.processInfo.systemUptime < deadline {
            candidates.append(contentsOf:
                ancestry(from: elementAttribute(system, kAXFocusedUIElementAttribute), until: deadline, limit: 12))
        }

        var seen: Set<AXUIElement> = []
        func examine(_ node: AXUIElement) -> Result? {
            guard ProcessInfo.processInfo.systemUptime < deadline, seen.insert(node).inserted else { return nil }
            var owner: pid_t = 0
            guard AXUIElementGetPid(node, &owner) == .success, owner == pid, !controls.contains(role(of: node)),
                  let selected = selectedText(in: node) else { return nil }

            let text = selected.text
            let limit = 12_000
            let clipped = text.count <= limit ? text : String(text.prefix(limit)) + "\n[已保留前 12000 字]"
            if let bounds = selectionBounds(in: node, marker: selected.marker) {
                let proximity = bounds.insetBy(dx: -44, dy: -34)
                guard proximity.contains(origin) || proximity.contains(release) || proximity.contains(midpoint) else {
                    return nil
                }
                let anchor = bounds.height > 140 || bounds.width > 420
                    ? anchor(near: release) : bounds
                return Result(text: clipped, quartzBounds: anchor, ownerPID: pid, source: node,
                              window: elementAttribute(node, kAXWindowAttribute))
            }

            // Some web/Java/IDE controls expose the string alone. Only accept that when the
            // current gesture hit the same AX subtree, rejecting unrelated stale focused text.
            guard hitPath.contains(node) else { return nil }
            return Result(text: clipped, quartzBounds: anchor(near: release), ownerPID: pid, source: node,
                          window: elementAttribute(node, kAXWindowAttribute))
        }

        for node in candidates {
            if let result = examine(node) { return result }
        }

        // Bounded fallback for nested web views whose own toolbars intercept every hit-test probe.
        var pending = [kAXFocusedWindowAttribute, kAXMainWindowAttribute]
            .compactMap { elementAttribute(app, $0) }
            .map { ($0, 0) }
        var index = 0
        while index < pending.count, index < 40, ProcessInfo.processInfo.systemUptime < deadline {
            let (node, depth) = pending[index]
            index += 1
            let role = role(of: node)
            if role == "AXWebArea" || role == "AXTextArea", let result = examine(node) { return result }
            guard depth < 6, containers.contains(role) else { continue }
            if let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                pending.append(contentsOf: children.prefix(12).map { ($0, depth + 1) })
            }
        }
        return nil
    }

    private static func application(at point: CGPoint) -> NSRunningApplication? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for window in windows {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  (window[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid > 0,
                  let dictionary = window[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: dictionary as CFDictionary),
                  bounds.contains(point) else { continue }
            return pid == getpid() ? nil : NSRunningApplication(processIdentifier: pid)
        }
        return nil
    }

    private static func ancestry(from element: AXUIElement?, until deadline: TimeInterval,
                                 limit: Int) -> [AXUIElement] {
        var nodes: [AXUIElement] = []
        var current = element
        while let node = current, nodes.count < limit, ProcessInfo.processInfo.systemUptime < deadline {
            AXUIElementSetMessagingTimeout(node, 0.10)
            nodes.append(node)
            current = elementAttribute(node, kAXParentAttribute)
        }
        return nodes
    }

    private static func element(at point: CGPoint, in app: AXUIElement) -> AXUIElement? {
        var result: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &result) == .success else {
            return nil
        }
        return result
    }

    private static func role(of node: AXUIElement) -> String {
        let role = attribute(node, kAXRoleAttribute) as? String ?? ""
        if role == "AXTextField", attribute(node, kAXSubroleAttribute) as? String == "AXSecureTextField" {
            return "AXSecureTextField"
        }
        return role
    }

    private static func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(node, name as CFString, &result) == .success ? result : nil
    }

    private static func elementAttribute(_ node: AXUIElement, _ name: String) -> AXUIElement? {
        guard let result = attribute(node, name), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }

    private static func parameterized(_ node: AXUIElement, _ name: String, _ parameter: CFTypeRef) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(node, name as CFString, parameter, &result) == .success
            ? result : nil
    }

    private static func selectedText(in node: AXUIElement) -> (text: String, marker: CFTypeRef?)? {
        let text = attribute(node, kAXSelectedTextAttribute) as? String
        let marker = attribute(node, "AXSelectedTextMarkerRange")
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (text, marker) }
        guard let marker, let text = parameterized(node, "AXStringForTextMarkerRange", marker) as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return (text, marker)
    }

    private static func selectionBounds(in node: AXUIElement, marker: CFTypeRef?) -> CGRect? {
        if let range = attribute(node, kAXSelectedTextRangeAttribute),
           let bounds = rect(parameterized(node, kAXBoundsForRangeParameterizedAttribute, range)) { return bounds }
        guard let marker else { return nil }
        return rect(parameterized(node, "AXBoundsForTextMarkerRange", marker))
    }

    private static func rect(_ value: CFTypeRef?) -> CGRect? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect), !rect.isNull, !rect.isInfinite,
              rect.minX.isFinite, rect.minY.isFinite, rect.width >= 1, rect.height >= 1 else { return nil }
        return rect
    }

    private static func anchor(near point: CGPoint) -> CGRect {
        CGRect(x: point.x - 22, y: point.y - 12, width: 44, height: 24)
    }
}

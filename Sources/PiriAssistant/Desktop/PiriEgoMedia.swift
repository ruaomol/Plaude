import AppKit
import ApplicationServices

/// Uses the browser's active accessibility document and the same player controls as Bilibili desktop.
@MainActor enum PiriEgoMedia {
    static func supports(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier == "com.citrolabs.ego.lite"
    }

    static func hasBilibiliTab(in app: NSRunningApplication) -> Bool {
        guard supports(app), !app.isTerminated, AXIsProcessTrusted() else { return false }
        return selectedPage(in: accessibility(for: app)) != nil
    }

    static func perform(_ operation: PiriMediaOperation, in app: NSRunningApplication,
                        valid: @escaping @MainActor () -> Bool) async throws -> PiriMediaReceipt {
        guard AXIsProcessTrusted() else { throw Failure.accessibility }
        guard supports(app), !app.isTerminated, valid() else { throw CancellationError() }
        let accessibility = accessibility(for: app)
        guard let selected = selectedPage(in: accessibility) else { throw Failure.noVideo }
        return try await PiriDesktopMedia.performBilibili(operation, in: app, window: selected.window,
                                                          content: selected.document) {
            guard valid(), !app.isTerminated,
                  let current = selectedPage(in: accessibility) else { return false }
            return current == selected
        }
    }

    private static func accessibility(for app: NSRunningApplication) -> AXUIElement {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.12)
        return element
    }

    private struct Page: Equatable {
        let window: AXUIElement
        let document: AXUIElement
        let url: URL
    }

    private enum Failure: LocalizedError {
        case accessibility, noVideo

        var errorDescription: String? {
            switch self {
            case .accessibility: "请允许 Plaude 使用辅助功能控制 Ego 播放器。"
            case .noVideo: "请切到 Ego 中正在观看的 B 站视频。"
            }
        }
    }

    private static func selectedPage(in app: AXUIElement) -> Page? {
        guard let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute),
              value(window, kAXMinimizedAttribute) as? Bool != true,
              let page = visiblePage(in: window), isBilibiliVideo(page.url) else { return nil }
        return page
    }

    private static func isBilibiliVideo(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host == "www.bilibili.com", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return false }
        return ["/video/", "/bangumi/play/", "/list/", "/medialist/play/"].contains { url.path.hasPrefix($0) }
    }

    private static func visiblePage(in window: AXUIElement) -> Page? {
        var queue = [window]
        var pages: [Page] = []
        // Only look through browser chrome. Nested frames belong to the selected document.
        for index in 0..<160 {
            guard index < queue.count else { break }
            let node = queue[index]
            if value(node, kAXRoleAttribute) as? String == "AXWebArea" {
                if let url = value(node, kAXURLAttribute) as? URL, ["http", "https"].contains(url.scheme ?? "") {
                    pages.append(Page(window: window, document: node, url: url))
                }
            } else if let children = value(node, kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children.prefix(max(0, 160 - queue.count)))
            }
        }
        if pages.count == 1 { return pages[0] }
        let focused = pages.filter { value($0.document, kAXFocusedAttribute) as? Bool == true }
        return focused.count == 1 ? focused[0] : nil
    }

    private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = value(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }
}

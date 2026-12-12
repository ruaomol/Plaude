import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Real production panel and CDS source-window menu. No AX reader, model calls,
/// global synthesized input or changes to the user's companion preferences.
@main struct ExternalSelectionToolbarChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        let foreground = NSWorkspace.shared.frontmostApplication
        Task { @MainActor in
            do {
                // NSApplication's launch itself can activate a fixture. Finish
                // that launch and restore the real external app before testing
                // whether this nonactivating toolbar changes its focus.
                try await Task.sleep(for: .milliseconds(180))
                foreground?.activate(options: [])
                try await Task.sleep(for: .milliseconds(100))
                try await run(); app.terminate(nil)
            }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let out = URL(fileURLWithPath: "Artifacts/selection-polish-20261117")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let suite = "external-selection-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = out.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        let prefs = InterfacePreferences(defaults: defaults); prefs.desktopClawdEnabled = false
        let oldLocale = UserDefaults.standard.object(forKey: "interfaceLocale")
        defer {
            store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index)
            if let oldLocale { UserDefaults.standard.set(oldLocale, forKey: "interfaceLocale") }
            else { UserDefaults.standard.removeObject(forKey: "interfaceLocale") }
        }
        var actions = [(String, UUID)]()
        let toolbar = ClawdSelectionToolbar(store: store, preferences: prefs) { actions.append(($0, $1)) }
        defer { toolbar.hide(immediate: true) }
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw RPCError(message) } }
        func wait(_ label: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<200 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(15)) }
            throw RPCError("Timed out: " + label)
        }
        func value(_ n: NSObject, _ key: String) -> Any? { n.responds(to: NSSelectorFromString(key)) ? n.value(forKey: key) : nil }
        func nodes(_ object: Any) -> [NSObject] {
            guard let node = object as? NSObject else { return [] }
            return [node] + (((value(node, "accessibilityChildren") ?? node.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap(nodes)
        }
        func button(_ id: String) -> NSObject? { nodes(toolbar.window).first { value($0, "accessibilityIdentifier") as? String == "selection.external." + id } }
        func press(_ id: String) async throws {
            try await wait(id) { button(id) != nil }
            try require((button(id) as AnyObject?)?.accessibilityPerformPress?() == true, "Button failed: " + id)
        }
        func webs(_ view: NSView) -> [WKWebView] { (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap(webs) }
        func snapshot(_ name: String) throws {
            guard let view = toolbar.window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw RPCError("Snapshot unavailable") }
            try require(bitmap.pixelsWide > 200 && bitmap.pixelsHigh >= 40, "Toolbar snapshot has no usable content")
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
        }
        guard let screen = NSScreen.main else { throw RPCError("No screen") }
        let area = ClawdOrbGeometry.toQuartz(screen.visibleFrame)
        func anchor(_ x: CGFloat, _ y: CGFloat) -> [String: Double] { ["x": x, "y": y, "width": 220, "height": 26] }
        let middle = anchor(area.midX - 110, area.midY - 40)
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let id = UUID(); toolbar.show(id: id, anchor: middle, screen: screen)
        let host = toolbar.window.contentView
        var frames = [[String: Any]]()
        for _ in 0..<32 {
            frames.append(["alpha": toolbar.window.alphaValue, "y": toolbar.window.frame.minY, "height": toolbar.window.frame.height])
            try await Task.sleep(for: .milliseconds(16))
        }
        try require(toolbar.presented && toolbar.window.isVisible && !toolbar.window.canBecomeKey && !toolbar.window.isKeyWindow, "Passive toolbar acquired key focus")
        try require(NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground, "Toolbar changed foreground from \(foreground ?? -1) to \(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try require(frames.contains { ($0["alpha"] as! CGFloat) > 0 && ($0["alpha"] as! CGFloat) < 0.99 }, "No intermediate opacity frames")
            try require(Set(frames.map { Int(($0["y"] as! CGFloat) * 100) }).count > 4, "No continuous position frames")
        }
        try await wait("entrance settled") { !toolbar.animating }
        try require(toolbar.window.frame.width > 220 && toolbar.window.frame.height >= 40, "The toolbar did not measure its actual controls")
        try snapshot("toolbar-light")
        for method in ["search", "translate", "sendToAgent"] { try await press(method) }
        try require(actions.map(\.0) == ["search", "translate", "sendToAgent"] && actions.allSatisfy { $0.1 == id }, "Actions lost native selection identity")

        // Closing is immediately inert; a new selection reverses the same panel.
        let oldButton = button("search")
        toolbar.hide()
        try require(toolbar.window.ignoresMouseEvents && !toolbar.presented && !toolbar.contains(toolbar.window.frame.origin), "Closing surface still intercepts input")
        _ = (oldButton as AnyObject?)?.accessibilityPerformPress?()
        try require(actions.count == 3, "An outgoing action was accepted")
        try await Task.sleep(for: .milliseconds(35))
        let replacement = UUID(); toolbar.show(id: replacement, anchor: middle, screen: screen)
        try require(toolbar.window.contentView === host, "Reopening rebuilt the native component")
        try await wait("reversal settled") { !toolbar.animating }
        try require(toolbar.window.isVisible && toolbar.presented && toolbar.window.alphaValue == 1, "Old exit hid the replacement")
        try await press("sendToAgent")
        try require(actions.last?.1 == replacement, "Reopened action reused previous selection")

        // Exercise the actual original menu, language mutation, host size and owner cleanup.
        try await press("language")
        try await wait("language child") { toolbar.window.childWindows?.contains(where: \.isVisible) == true }
        let menuPanel = toolbar.window.childWindows!.first(where: \.isVisible)!
        var menu: WKWebView?
        try await wait("language menu ready") {
            for web in menuPanel.contentView.map(webs) ?? [] {
                if (try? await web.evaluateJavaScript("document.querySelectorAll('[role=menuitemradio]').length===2")) as? Bool == true { menu = web; return true }
            }; return false
        }
        try require(store.referenceMenu?.externalPresentation == true && store.referenceMenu?.sourceView?.window === toolbar.window, "Menu escaped source window")
        _ = try await menu!.evaluateJavaScript("document.querySelectorAll('[role=menuitemradio]')[1].click();void 0")
        try await wait("language selection acknowledged") { prefs.companionTranslationLanguage == "en" && store.referenceMenu == nil && !toolbar.animating }
        try require(store.nativeMenuDepth == 0 && toolbar.window.contentView === host, "Language menu leaked ownership or recreated host")
        try snapshot("toolbar-english-target")
        try await press("language"); try await wait("menu reopened") { store.referenceMenu?.closePresentation != nil }
        toolbar.hide(immediate: true)
        try require(store.referenceMenu == nil && store.nativeMenuDepth == 0 && !menuPanel.isVisible, "Owner exit left a live language menu")

        // Dynamic localized width, original placement and all work-area edges.
        var layouts = [[String: Any]]()
        prefs.motion = "reduced"
        for locale in ["zh-CN", "en-US", "ja-JP"] {
            UserDefaults.standard.set(locale, forKey: "interfaceLocale")
            for (name, point) in [("left", CGPoint(x: area.minX, y: area.midY)), ("right", CGPoint(x: area.maxX - 20, y: area.midY)), ("top", CGPoint(x: area.midX - 110, y: area.minY)), ("bottom", CGPoint(x: area.midX - 110, y: area.maxY - 27))] {
                toolbar.show(id: UUID(), anchor: anchor(point.x, point.y), screen: screen)
                try await Task.sleep(for: .milliseconds(25))
                toolbar.show(id: UUID(), anchor: anchor(point.x, point.y), screen: screen)
                try require(!toolbar.animating && toolbar.window.alphaValue == 1, "Reduced motion still animated")
                let rect = toolbar.window.frame
                try require(screen.visibleFrame.contains(rect), "Localized toolbar escaped screen: " + locale + "/" + name)
                let natural = toolbar.window.contentView!.intrinsicContentSize
                try require(abs(natural.width - rect.width) <= 1 && abs(natural.height - rect.height) <= 1, "Toolbar clipped its localized controls")
                layouts.append(["locale": locale, "edge": name, "width": rect.width, "height": rect.height])
                if name == "bottom" { try require(store.referenceMenu == nil, "Unexpected menu") }
            }
            try snapshot("toolbar-" + locale)
        }
        UserDefaults.standard.set("zh-CN", forKey: "interfaceLocale")
        prefs.appearance = "dark"; toolbar.show(id: UUID(), anchor: middle, screen: screen)
        try await Task.sleep(for: .milliseconds(100)); try snapshot("toolbar-dark")
        toolbar.hide(immediate: true)
        // An unrelated main-window menu must survive repeated no-op hides.
        let mainAnchor = NSView()
        let mainMenu = ReferenceMenuRequest(kind: "custom", screenAnchor: .zero, rowID: nil, sourceView: mainAnchor, returnResponder: nil)
        store.referenceMenu = mainMenu; store.nativeMenuDepth = 1
        for _ in 0..<10 { toolbar.hide() }
        try require(store.referenceMenu?.id == mainMenu.id && store.nativeMenuDepth == 1, "Toolbar dismissal touched main-window menu")
        store.referenceMenu = nil; store.nativeMenuDepth = 0
        let report: [String: Any] = ["passed": true, "retainedHost": true, "passiveFocus": true, "actionsUseCurrentID": true,
            "outgoingInert": true, "interruptedExitReversed": true, "originalLanguageMenu": true, "ownerCleanup": true,
            "unrelatedMenuPreserved": true, "reducedMotion": true, "layouts": layouts, "entranceFrames": frames,
            "scope": "Production AppKit toolbar and actual WK menu; physical browser selection remains a separate check"]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("toolbar-check.json"))
        print("PASS: retained external toolbar, real entrance frames/reversal, passive focus, native identity, language menu/cleanup, localized edge placement, dark surface and reduced motion")
    }
}

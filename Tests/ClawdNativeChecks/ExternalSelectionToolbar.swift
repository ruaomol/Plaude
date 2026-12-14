import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude
@testable import PiriAssistant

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
        let out = URL(fileURLWithPath: "Artifacts/cuet-duet")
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
        let selectionController = PiriController(settings: .shared)
        let toolbar = PiriGestureCandidatePanel(controller: selectionController, openSettings: {})
        toolbar.setBackdropOverride(.frostedLight)
        let previous = UserDefaults.standard.object(forKey: "motion")
        defer {
            toolbar.dismiss(immediately: true)
            UserDefaults.standard.set(previous, forKey: "motion")
        }
        func show(_ id: UUID, _ rect: CGRect, call: Bool = false) {
            toolbar.present(attachment: .quote("例子"), anchor: rect, callOnly: call, actions: { current, ask in
                let context = CuetSelectionContext(text: "例子", callOnly: call, valid: current, ask: ask,
                    copy: { actions.append(("copy", id)); return true }, close: { actions.append(("close", id)) })
                return AnyView(ClawdSelectionToolbar(store: store, preferences: prefs, selection: context) { action, text in
                    actions.append((text == "例子" ? String(describing: action) : "stale", id))
                })
            }, voice: {}, attach: { actions.append(("ask", id)) }, close: {})
        }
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
        func button(_ id: String) -> NSObject? { nodes(toolbar).first { value($0, "accessibilityIdentifier") as? String == "selection.external." + id } }
        func press(_ id: String) async throws {
            try await wait(id) { button(id) != nil }
            try require((button(id) as AnyObject?)?.accessibilityPerformPress?() == true, "Button failed: " + id)
        }
        func webs(_ view: NSView) -> [WKWebView] { (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap(webs) }
        func snapshot(_ name: String) throws {
            guard let view = toolbar.contentView, let area = toolbar.interactionFrame else { throw RPCError("Missing toolbar") }
            let rect = view.convert(toolbar.convertFromScreen(area.insetBy(dx: -8, dy: -8)), from: nil).integral.intersection(view.bounds)
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: rect) else { throw RPCError("No bitmap") }
            view.cacheDisplay(in: rect, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
        }
        guard let screen = NSScreen.main else { throw RPCError("No screen") }
        let area = screen.visibleFrame
        let middle = CGRect(x: area.midX - 110, y: area.midY, width: 220, height: 26)
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        UserDefaults.standard.set("zh-CN", forKey: "interfaceLocale")
        UserDefaults.standard.set("full", forKey: "motion")
        let id = UUID()
        show(id, middle)
        let host = toolbar.contentView
        var frames = [CGFloat]()
        for _ in 0..<36 {
            frames.append(toolbar.alphaValue)
            try await Task.sleep(for: .milliseconds(16))
        }
        try require(toolbar.isVisible && !toolbar.canBecomeKey && !toolbar.isKeyWindow, "Toolbar acquired key focus")
        try require(NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground, "Toolbar changed foreground")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try require(frames.contains { $0 > 0 && $0 < 0.99 }, "No intermediate opacity frames")
        }
        guard let rect = toolbar.interactionFrame else { throw RPCError("Missing toolbar frame") }
        try require(rect.width < 176 && rect.height == 40, "Toolbar is crowded \(rect)")
        try snapshot("toolbar-light")
        for method in ["search", "sendToAgent", "language", "copy", "close"] {
            try require(button(method) == nil, "Secondary action visible: \(method)")
        }
        try await press("ask")
        try await press("translate")
        try require(actions.map(\.0) == ["ask", "translate"] && actions.allSatisfy { $0.1 == id }, "Actions lost selection identity")
        let oldButton = button("translate")
        toolbar.dismiss()
        try require(toolbar.ignoresMouseEvents, "Closing surface intercepted input")
        _ = (oldButton as AnyObject?)?.accessibilityPerformPress?()
        try require(actions.count == 2, "Stale translation dispatched")
        try await Task.sleep(for: .milliseconds(35))
        let replacement = UUID()
        show(replacement, middle)
        try await wait("entrance") { toolbar.alphaValue > 0.99 }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            try require(toolbar.contentView === host, "Interrupted exit rebuilt the surface")
        }
        try await press("translate")
        try require(actions.last?.1 == replacement, "New selection failed to replace previous action")
        let windowIdentity = toolbar.windowNumber
        var cancelledTranslation = false
        try require(toolbar.translateInline(title: "划词翻译", valid: { true }) { emit in
            emit("译文留在选区")
            do { try await Task.sleep(for: .seconds(15)) }
            catch { cancelledTranslation = true; throw error }
        }, "Selection translation did not start")
        try await wait("inline translation") { toolbar.interactionFrames.count == 2 }
        try require(toolbar.windowNumber == windowIdentity && !toolbar.isKeyWindow &&
                    selectionController.phase == .dormant, "Translation escaped selection or activated the resident Cuet")
        toolbar.cancelInlineTranslation()
        try await wait("translation cancelled") { cancelledTranslation }
        try await wait("translation card dismissed") { toolbar.interactionFrames.count == 1 }
        print("PASS translation stays in the same nonactivating Cuet selection panel and cancels on dismissal")

        prefs.companionTranslationLanguage = "zh"
        try await press("more")
        try await wait("menu") { toolbar.childWindows?.contains(where: \.isVisible) == true }
        let menuPanel = toolbar.childWindows!.first(where: \.isVisible)!
        var menu: WKWebView?
        try await wait("language menu ready") {
            for web in menuPanel.contentView.map(webs) ?? [] {
                if (try? await web.evaluateJavaScript("document.querySelectorAll('[role=menuitemradio]').length===2")) as? Bool == true { menu = web; return true }
            }; return false
        }
        try require(store.referenceMenu?.externalPresentation == true && store.referenceMenu?.sourceView?.window === toolbar, "Menu escaped source")
        let ids = store.referenceMenu?.items.map(\.id) ?? []
        try require(Set(["search", "sendToAgent", "copy", "close"]).isSubset(of: ids), "Missing menu action")
        _ = try await menu!.evaluateJavaScript("document.querySelectorAll('[role=menuitemradio]')[1].click();void 0")
        try await wait("language") { prefs.companionTranslationLanguage == "en" && store.referenceMenu == nil }
        try require(store.nativeMenuDepth == 0 && !menuPanel.isVisible && actions.count == 3, "Menu leaked ownership or sent a request")
        try await press("more")
        try await wait("reopened") { store.referenceMenu?.closePresentation != nil }
        let stale = store.referenceMenu?.onSelect
        store.referenceMenu?.closePresentation?()
        toolbar.dismiss(immediately: true)
        stale?("zh")
        stale?("search")
        try require(prefs.companionTranslationLanguage == "en" && actions.count == 3 && store.referenceMenu == nil && store.nativeMenuDepth == 0, "Stale menu remained active")

        var layouts = [[String: Any]]()
        UserDefaults.standard.set("reduced", forKey: "motion")
        for locale in ["zh-CN", "en-US", "ja-JP"] {
            UserDefaults.standard.set(locale, forKey: "interfaceLocale")
            for (name, point) in [("left", CGPoint(x: area.minX, y: area.midY)), ("right", CGPoint(x: area.maxX - 20, y: area.midY)), ("top", CGPoint(x: area.midX, y: area.maxY - 27)), ("bottom", CGPoint(x: area.midX, y: area.minY))] {
                show(UUID(), CGRect(origin: point, size: CGSize(width: 20, height: 26)))
                try await Task.sleep(for: .milliseconds(35))
                try require(toolbar.alphaValue == 1, "Reduced motion still animated")
                guard let frame = toolbar.interactionFrame else { throw RPCError("No hit target") }
                try require(area.contains(frame) && frame.width < 196, "Clipped toolbar \(locale) \(name) \(frame)")
                layouts.append(["locale": locale, "edge": name, "width": frame.width, "height": frame.height])
            }
            try snapshot("toolbar-" + locale)
        }
        UserDefaults.standard.set("zh-CN", forKey: "interfaceLocale")
        toolbar.setBackdropOverride(.frostedDark)
        show(UUID(), middle)
        try await Task.sleep(for: .milliseconds(100))
        try snapshot("toolbar-dark")
        let call = UUID()
        show(call, middle, call: true)
        try await press("sendToAgent")
        try require(button("ask") == nil && actions.last?.0 == "sendToAgent" && actions.last?.1 == call, "Call handoff failed")
        try snapshot("toolbar-call")
        let mainAnchor = NSView()
        let mainMenu = ReferenceMenuRequest(kind: "custom", screenAnchor: .zero, rowID: nil, sourceView: mainAnchor, returnResponder: nil)
        store.referenceMenu = mainMenu; store.nativeMenuDepth = 1
        toolbar.dismiss(immediately: true)
        try require(store.referenceMenu?.id == mainMenu.id && store.nativeMenuDepth == 1, "Toolbar dismissed another window's menu")
        store.referenceMenu = nil; store.nativeMenuDepth = 0
        let report: [String: Any] = ["passed": true, "layouts": layouts, "entranceFrames": frames]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("toolbar-check.json"))
        print("PASS: compact toolbar, passive focus, translation, live language menu, close and stale action isolation, call, three languages and four screen edges")
    }
}

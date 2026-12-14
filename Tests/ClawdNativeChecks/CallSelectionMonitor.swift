import AppKit
import PiKit
@testable import Plaude
@testable import PiriAssistant
import SwiftUI

/// Use the shared Cuet panel with a controlled owner and callbacks. The legacy
/// helper packet stream no longer exists. Never install an event tap or call a model.
@main struct CallSelectionMonitorChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let out = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let suite = "call-selection-monitor-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let index = out.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = false
        prefs.companionTranslationLanguage = "en"
        let owner = CuetSelectionOwner(profile: "test", session: "session", call: "one")
        var current: CuetSelectionOwner? = owner
        let panel = PiriGestureCandidatePanel(controller: nil, openSettings: {})
        panel.setBackdropOverride(.frostedLight)
        defer {
            panel.dismiss(immediately: true)
            store.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: index)
        }
        guard let area = NSScreen.main?.visibleFrame else { throw RPCError("Missing screen") }
        let bounds = CGRect(x: area.midX - 100, y: area.midY - 10, width: 200, height: 30)
        var attached = [String](), translated = [String]()
        func present(_ text: String, for source: CuetSelectionOwner) {
            panel.present(attachment: .quote(text), anchor: bounds, callOnly: source.call != nil, actions: { displayed, ask in
                let selection = CuetSelectionContext(text: text, callOnly: source.call != nil,
                    valid: { displayed() && source == current }, ask: ask, copy: { false }, close: {})
                return AnyView(ClawdSelectionToolbar(store: store, preferences: prefs, selection: selection) { action, quote in
                    switch action {
                    case .sendToAgent:
                        if source.call == nil { store.companionInput.selection = quote }
                        else { attached.append(quote) }
                    case .translate: translated.append(prefs.companionTranslationLanguage + "/" + quote)
                    case .search: preconditionFailure("Unexpected search")
                    }
                })
            }, voice: { preconditionFailure("Voice activated") }, attach: { preconditionFailure("Wrong owner") }, close: {})
        }
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw RPCError(message) }
        }
        func axChildren(_ node: NSObject) -> [NSObject] {
            let selector = NSSelectorFromString("accessibilityChildren")
            let children = (node.responds(to: selector) ? node.value(forKey: "accessibilityChildren") : node.accessibilityAttributeValue(.children)) as? [Any] ?? []
            return [node] + children.compactMap { $0 as? NSObject }.flatMap(axChildren)
        }
        func button(_ name: String) async throws -> NSObject {
            for _ in 0..<100 {
                if panel.isVisible, !panel.ignoresMouseEvents, let found = axChildren(panel).first(where: {
                    $0.responds(to: NSSelectorFromString("accessibilityIdentifier")) &&
                        $0.value(forKey: "accessibilityIdentifier") as? String == "selection.external." + name
                }) { return found }
                try await Task.sleep(for: .milliseconds(15))
            }
            throw RPCError("No selection action: " + name)
        }
        func press(_ id: String) async throws {
            let control = try await button(id)
            try require((control as AnyObject).accessibilityPerformPress?() == true, "Cannot press " + id)
        }
        present("Call quote", for: owner)
        try await press("sendToAgent")
        try await press("translate")
        try require(!panel.canBecomeKey && !panel.isKeyWindow && attached == ["Call quote"] && translated == ["en/Call quote"],
                    "Hidden desktop companion did not yield passive selection to the active call")
        current = nil
        try await press("translate")
        let second = CuetSelectionOwner(profile: owner.profile, session: owner.session, call: "two")
        current = second
        try await press("sendToAgent")
        try require(attached.count == 1 && translated.count == 1, "A quote crossed a blocked or replaced call")
        present("Call quote", for: second)
        try await Task.sleep(for: .milliseconds(90))
        try await press("sendToAgent")
        try require(attached.count == 2, "Same text in the next call was rejected")
        let desktop = CuetSelectionOwner(profile: owner.profile, session: owner.session, call: nil)
        current = desktop
        present("Desktop quote", for: desktop)
        try await press("more")
        for _ in 0..<100 where store.referenceMenu == nil { try await Task.sleep(for: .milliseconds(15)) }
        guard let menu = store.referenceMenu, menu.sourceView?.window === panel,
              menu.items.contains(where: { $0.id == "sendToAgent" }) else { throw RPCError("No desktop quote action") }
        menu.onSelect?("sendToAgent")
        menu.closePresentation?()
        try require(store.companionInput.selection == "Desktop quote" && attached.count == 2, "Desktop quote entered a call")
        panel.dismiss(immediately: true)
        store.companionInput.selection = ""
        menu.onSelect?("sendToAgent")
        try require(store.companionInput.selection.isEmpty, "Stale desktop action affected a draft")
        let report = ["physicalSystemInput": false, "passiveToolbar": true, "callQuoteAndTranslate": true,
                      "ownerScopedActions": true, "desktopQuote": true]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: out.appendingPathComponent("call-selection-monitor.json"))
        print("PASS: shared selection panel, call handoff, blocked and expired actions, translation and desktop quote")
    }
}

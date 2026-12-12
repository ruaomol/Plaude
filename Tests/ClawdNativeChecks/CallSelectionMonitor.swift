import AppKit
import PiKit
@testable import Plaude

/// Exercises the real Orb policy and passive selection panel with controlled
/// native messages. Neither system input tap is installed by this fixture.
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
        prefs.companionSelectionEnabled = true
        prefs.companionTranslationLanguage = "en"
        prefs.motion = "reduced"
        var lifetime: String?, blocked = false
        var desktopShows = 0, attached: [String] = [], translated: [[String]] = []
        let monitor = ClawdSelectionMonitor(
            store: store, preferences: prefs, blocked: { blocked }, observesSystemInput: false,
            showCompanion: { desktopShows += 1 }
        )
        monitor.contextLifetime = { lifetime }
        monitor.onAttach = { attached.append($0) }
        monitor.onTranslate = { translated.append([$0, $1]) }
        defer {
            monitor.stop(); store.shutdown()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: index)
        }

        guard let screen = NSScreen.main else { throw RPCError("No screen for selection panel") }
        let area = ClawdOrbGeometry.toQuartz(screen.visibleFrame)
        let bounds = CGRect(x: area.midX - 100, y: area.midY - 10, width: 200, height: 30)
        let origin = CGPoint(x: bounds.minX + 10, y: bounds.midY)
        let release = CGPoint(x: bounds.maxX - 10, y: bounds.midY)
        let external: Int32 = getpid() == 70001 ? 70002 : 70001

        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw RPCError(message) }
        }
        func pointer(_ type: CGEventType, _ point: CGPoint) {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)!
            monitor.observeTextPointer(type, event)
        }
        func selectionGesture() { pointer(.leftMouseDown, origin); pointer(.leftMouseUp, release) }
        func packet(_ text: String, pid: Int32? = nil) throws -> Data {
            var data = try JSONSerialization.data(withJSONObject: [
                "type": "selection", "pid": pid ?? external, "bundle": "test.selection.external", "text": text,
                "x": release.x, "y": release.y,
                "bounds": ["x": bounds.minX, "y": bounds.minY, "width": bounds.width, "height": bounds.height]
            ])
            data.append(10)
            return data
        }
        func window() -> NSWindow? { NSApp.windows.first { $0.identifier?.rawValue == "PlaudeExternalSelectionToolbar" } }
        func isShown() -> Bool { window().map { $0.isVisible && !$0.ignoresMouseEvents } ?? false }
        func axChildren(_ node: NSObject) -> [NSObject] {
            let selector = NSSelectorFromString("accessibilityChildren")
            let children = (node.responds(to: selector) ? node.value(forKey: "accessibilityChildren") : node.accessibilityAttributeValue(.children)) as? [Any] ?? []
            return [node] + children.compactMap { $0 as? NSObject }.flatMap(axChildren)
        }
        func button(_ name: String) async throws -> NSObject {
            for _ in 0..<100 {
                if let window = window(), isShown(), let found = axChildren(window).first(where: {
                    $0.responds(to: NSSelectorFromString("accessibilityIdentifier")) &&
                        $0.value(forKey: "accessibilityIdentifier") as? String == "selection.external." + name
                }) { return found }
                try await Task.sleep(for: .milliseconds(15))
            }
            throw RPCError("No selection action: " + name)
        }

        monitor.configure(); selectionGesture()
        monitor.consumeNativeEvents(try packet("Desktop hidden"))
        try require(!isShown(), "A hidden desktop requested external selection without a call")

        lifetime = "call-one"; monitor.configure(); selectionGesture()
        monitor.consumeNativeEvents(try packet("Call quote"))
        let old = try await button("sendToAgent")
        try require(window()?.canBecomeKey == false && window()?.isKeyWindow == false, "Selection panel wanted keyboard focus")
        try require((old as AnyObject).accessibilityPerformPress?() == true, "Call quote action failed")
        try require(attached == ["Call quote"] && desktopShows == 0, "The call quote opened a desktop composer or lost its text")

        selectionGesture(); monitor.consumeNativeEvents(try packet("Call translation"))
        let translate = try await button("translate")
        try require((translate as AnyObject).accessibilityPerformPress?() == true, "Call translate action failed")
        try require(translated == [["Call translation", "en"]] && desktopShows == 0, "Call translation lost its target or opened a desktop composer")

        selectionGesture(); monitor.consumeNativeEvents(try packet("Next call fence"))
        let outgoing = try await button("sendToAgent")
        let pending = try packet("Old fragmented AX packet")
        let split = pending.count / 2
        monitor.consumeNativeEvents(Data(pending.prefix(split)))
        lifetime = "call-two"; monitor.configure(); selectionGesture()
        _ = (outgoing as AnyObject).accessibilityPerformPress?()
        monitor.consumeNativeEvents(Data(pending.dropFirst(split)))
        try require(!isShown() && attached == ["Call quote"], "An old callback or fragmented AX result entered the replacement call")
        monitor.consumeNativeEvents(try packet("Next call fence"))
        _ = try await button("sendToAgent")
        try require(isShown(), "The original host's dedupe leaked across call ownership")

        blocked = true; monitor.configure(); selectionGesture()
        monitor.consumeNativeEvents(try packet("Capture temporarily owns input"))
        try require(!isShown(), "A blocked selection reopened the panel")
        blocked = false; monitor.configure(); selectionGesture()
        monitor.consumeNativeEvents(try packet("Own main window", pid: getpid()))
        try require(!isShown(), "An own-app AX result escaped the native filter")

        prefs.companionSelectionEnabled = false
        monitor.configure(); selectionGesture(); monitor.consumeNativeEvents(try packet("Feature disabled"))
        try require(!isShown(), "A call bypassed the explicit selection preference")
        lifetime = nil; prefs.desktopClawdEnabled = true; prefs.companionSelectionEnabled = true
        monitor.onAttach = nil
        monitor.configure(); selectionGesture(); monitor.consumeNativeEvents(try packet("Desktop quote"))
        let desktop = try await button("sendToAgent")
        try require((desktop as AnyObject).accessibilityPerformPress?() == true, "Desktop quote action failed")
        try require(desktopShows == 1 && store.companionInput.selection == "Desktop quote", "The desktop fallback lost the original draft route")

        let report: [String: Any] = [
            "actualOrbPolicyAndPanel": true, "physicalSystemInput": false,
            "hiddenDesktopAllowsCallSelection": true, "passiveToolbar": true, "callQuoteAndTranslate": true,
            "callHandoffRetiresOldActionsAndBufferedAX": true, "dedupeScopedToOwner": true,
            "selectionPreferenceHonored": true, "ownAppExcluded": true, "originalDesktopFallback": true
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: out.appendingPathComponent("call-selection-monitor.json"))
        print("PASS: call and desktop selection through the real Orb policy/panel, passive focus, blocked input and ownership handoff")
    }
}

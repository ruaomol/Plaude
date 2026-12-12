import AppKit
import SwiftUI
import PiKit
@testable import Plaude

/// Render only the first-run gate with isolated defaults. Never create a marker,
/// touch a real model folder or start Pi. Run: python3 Scripts/check-clawd-probe.py PublicSetup
@main struct PublicSetupChecks {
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
        let fm = FileManager.default
        guard let path = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], path.contains("/plaude-probe-"),
              URL(fileURLWithPath: path).resolvingSymlinksInPath().path == fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        else { throw RPCError("Isolated home required") }
        let suite = "plaude-probe-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set("zh-CN", forKey: "interfaceLocale")
        let store = AppStore(starting: false, defaults: defaults,
                             sessionIndexURL: URL(fileURLWithPath: path).appendingPathComponent("index.json"))
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.clawdSounds = false
        let folder = URL(fileURLWithPath: ".build/public-setup-previews")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let panel = NSPanel(contentRect: NSRect(x: 12, y: 30, width: 980, height: 680),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        defer {
            panel.orderOut(nil)
            store.shutdown()
            defaults.removePersistentDomain(forName: suite)
        }
        func mount(_ isPublic: Bool, dark: Bool = false, reduced: Bool = false) async throws {
            let scene = Color.clear.accessibilityElement().accessibilityIdentifier("fixture.workspace")
                .modifier(PublicSetupGate(isPublic: isPublic))
                .environmentObject(store).environmentObject(prefs)
                .environment(\.plaudeReduceMotion, reduced)
                .environment(\.colorScheme, dark ? .dark : .light)
                .defaultAppStorage(defaults)
            let host = NSHostingView(rootView: scene)
            host.sizingOptions = []
            panel.contentView = host
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            panel.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(280))
        }
        func node(_ id: String) -> NSObject? {
            func visit(_ object: Any) -> NSObject? {
                guard let item = object as? NSObject else { return nil }
                if item.responds(to: NSSelectorFromString("accessibilityIdentifier")),
                   item.value(forKey: "accessibilityIdentifier") as? String == id { return item }
                let children = ((item.responds(to: NSSelectorFromString("accessibilityChildren"))
                    ? item.value(forKey: "accessibilityChildren") : nil) ?? item.accessibilityAttributeValue(.children)) as? [Any] ?? []
                for child in children { if let result = visit(child) { return result } }
                return nil
            }
            return visit(panel.contentView!) ?? visit(panel)
        }
        func press(_ id: String) async throws {
            guard let button = node(id), (button as AnyObject).accessibilityPerformPress?() == true else { throw RPCError("Cannot activate " + id) }
            try await Task.sleep(for: .milliseconds(300))
        }
        func capture(_ name: String, call: Bool = false, pi: Bool = false) throws {
            let view = panel.contentView!
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            let ids = pi ? ["public.setup.pi", "public.setup.choose"] : [call ? "public.setup.call" : "public.setup.chat", "public.setup.skip"]
            guard node(call ? "public.setup.chat" : "public.setup.call") == nil,
                  (node("public.setup.back") == nil) == pi, (node("public.setup.pi") != nil) == pi,
                  node("public.setup.skip") != nil else { throw RPCError("Wrong setup step") }
            let frames = ids.compactMap { (node($0)?.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue }
            guard frames.count == 2, frames.allSatisfy(panel.frame.contains),
                  frames[0].minY > frames[1].maxY, frames[0].width >= 250 else {
                throw RPCError("Missing/overlapping setup controls \(name): \(frames), \(panel.frame)")
            }
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw RPCError("No image") }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        try await mount(false)
        guard node("public.setup.pi") == nil, node("public.setup.chat") == nil else { throw RPCError("Setup visible in private edition") }
        try await mount(true)
        try capture("welcome-light", pi: true)
        try await press("public.setup.skip")
        try capture("welcome-chat")
        try await press("public.setup.chat")
        guard store.showModelCLI else { throw RPCError("No chat configuration request") }
        store.showModelCLI = false
        try await press("public.setup.skip")
        try capture("welcome-call", call: true)
        try await press("public.setup.call")
        guard store.showModelCLI else { throw RPCError("No call configuration request") }
        store.showModelCLI = false
        try await press("public.setup.back")
        try capture("welcome-return")
        try await press("public.setup.back")
        try capture("welcome-return-pi", pi: true)
        panel.setContentSize(NSSize(width: 760, height: 540))
        try await mount(true, dark: true, reduced: true)
        try capture("welcome-dark", pi: true)
        try await press("public.setup.skip")
        try capture("welcome-chat-dark")
        try await press("public.setup.skip")
        try capture("welcome-call-dark", call: true)
        panel.setContentSize(NSSize(width: 360, height: 620))
        try await mount(true)
        try capture("welcome-narrow", pi: true)
        try await press("public.setup.skip")
        try capture("welcome-chat-narrow")
        try await press("public.setup.skip")
        try capture("welcome-call-narrow", call: true)
        try await press("public.setup.skip")
        try await mount(true)
        guard node("public.setup.pi") == nil, node("public.setup.chat") == nil, node("public.setup.call") == nil,
              !store.showModelCLI else { throw RPCError("First-run setup repeated") }
        print("PASS: private bypass, three steps, both configuration requests, back, skip persists, light, dark, narrow and reduced.")
    }
}

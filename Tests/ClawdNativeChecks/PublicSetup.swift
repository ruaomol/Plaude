import AppKit
import SwiftUI
import PiKit
@testable import Plaude

/// Exercise the setup gate in an isolated home, including the bundled Pi when available.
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
        func capture(_ name: String, _ ids: [String]) throws {
            let view = panel.contentView!
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            let frames = ids.compactMap { (node("public.setup." + $0)?.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue }
            guard frames.count == ids.count, frames.allSatisfy(panel.frame.contains),
                  frames.enumerated().allSatisfy({ i, rect in !frames.prefix(i).contains(where: { $0.intersects(rect) }) })
            else { throw RPCError("Missing or overlapping controls \(name): \(ids), \(frames), \(panel.frame)") }
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw RPCError("No image") }
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        try await mount(false)
        guard node("public.setup") == nil, node("public.setup.pi") == nil else { throw RPCError("Setup visible in private edition") }
        try await mount(true)
        try capture("missing-pi", ["pi", "skip"])
        store.isConnected = true
        try await Task.sleep(for: .milliseconds(180))
        try capture("welcome-light", ["chat", "skip", "choose"])
        try await press("public.setup.chat")
        guard store.showModelCLI && store.startWithEndpointEditor && store.modelConfigurationTarget == "chat"
        else { throw RPCError("Empty setup did not open the chat editor directly") }
        store.showModelCLI = false
        try await Task.sleep(for: .milliseconds(180))
        guard node("public.setup.chat") != nil, !store.startWithEndpointEditor else { throw RPCError("Cancel left setup") }
        panel.setContentSize(NSSize(width: 760, height: 540))
        try await mount(true, dark: true, reduced: true)
        try capture("welcome-dark", ["chat", "skip", "choose"])
        panel.setContentSize(NSSize(width: 360, height: 620))
        try await mount(true)
        try capture("welcome-narrow", ["chat", "skip", "choose"])
        store.setInterfaceLocale("en-US")
        try await Task.sleep(for: .milliseconds(180))
        try capture("welcome-en", ["chat", "skip", "choose"])
        store.setInterfaceLocale("zh-CN")
        try await press("public.setup.skip")
        try await mount(true)
        guard node("public.setup.chat") == nil, !store.showModelCLI else { throw RPCError("Setup repeated") }
        print("PASS: private bypass, Pi error, chat form, cancel, persisted skip, light/dark/narrow, reduced motion")

        guard PlaudeEdition.isPublic, fm.isExecutableFile(atPath: PiRuntime.bundledPublicPi.path) else { return }
        guard PlaudeEdition.publicBundleIdentifier.hasPrefix("app.plaude.test.") else { throw RPCError("Test suite required") }
        defer { UserDefaults.standard.removePersistentDomain(forName: PlaudeEdition.publicBundleIdentifier) }
        store.isConnected = false
        store.showPublicSetupGuide = true
        try await mount(true)
        await store.reloadPublicModels()
        guard store.isConnected, store.publicPiReady, !store.publicChatModelReady, store.models.isEmpty else {
            throw RPCError("Pi did not start with an empty public profile: \(store.publicPiError ?? "-")")
        }
        try await press("public.setup.chat")
        let model = try store.addPiModel(format: .chat, address: "http://127.0.0.1:11434/v1", name: "example:local", key: "", supportsImages: false)
        await store.reloadPublicModels()
        guard let choice = store.models.first(where: { $0.id == model }) else { throw RPCError("New model missing after reload") }
        await store.selectModel(choice)
        guard store.publicChatModelReady, !store.publicCallModelReady, store.sessionID == nil else {
            throw RPCError("Model confirmation failed: \(store.modelCatalogError ?? "-")")
        }
        store.showModelCLI = false
        try await Task.sleep(for: .milliseconds(450))
        let controls = ["back", "hotkey", "cuet", "api", "finish"]
        try capture("welcome-cuet", controls)
        try await press("public.setup.cuet")
        guard store.showModelCLI, store.modelConfigurationTarget == "cuet" else { throw RPCError("Missing Cuet action") }
        store.showModelCLI = false
        store.setInterfaceLocale("en-US")
        try await Task.sleep(for: .milliseconds(250))
        try capture("welcome-cuet-en", controls)
        store.setInterfaceLocale("zh-CN")
        try await press("public.setup.back")
        try capture("return-chat", ["chat", "change", "choose"])
        try await press("public.setup.chat")
        try await press("public.setup.finish")
        guard !store.showPublicSetupGuide, node("public.setup") == nil else { throw RPCError("Did not enter workspace") }
        await store.reloadPublicModels()
        guard store.publicChatModelID == model, !store.publicCallModelReady else { throw RPCError("Chat choice lost after reconnect") }
        print("PASS: bundled Pi, empty profile, real catalog add/select/reconnect, Cuet controls, back and finish")
    }
}

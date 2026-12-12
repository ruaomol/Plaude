import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct ModelConfigurationChecks {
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
        var models: [JSON] = []
        var selectedCall = "local:swift"
        let transport = ClawdSessionTransport(request: { method, _, _ in
            guard method == "_plaude/model_catalog" else { throw RPCError("Unexpected request " + method) }
            return .object(["availableModels": .array(models), "currentModelId": .string("local:pro")])
        }, notify: { _,_ in }, bridge: { _,_,fields in
            if fields["action"] == .string("save") {
                guard fields["revision"] == .string("current") else { throw RPCError("Wrong revision") }
                selectedCall = fields["patch"]?["callModel"].string ?? ""
            }
            return .object(["callModel": .string(selectedCall), "revision": .string("current")])
        })
        let store = AppStore(starting: false, defaults: defaults,
            sessionIndexURL: URL(fileURLWithPath: path).appendingPathComponent("index.json"), companionTransport: transport)
        let folder = URL(fileURLWithPath: "Artifacts/model-configuration")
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
        func mount(_ name: String, dark: Bool = false) async throws {
            let scene = ModelConfigurationView().environmentObject(store)
                .environment(\.plaudeReduceMotion, true)
                .environment(\.colorScheme, dark ? .dark : .light)
                .defaultAppStorage(defaults)
            let host = NSHostingView(rootView: scene)
            panel.contentView = host
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            panel.orderFrontRegardless()
            try await Task.sleep(for: .milliseconds(330))
            try capture(host, name)
        }
        func capture(_ host: NSView, _ name: String) throws {
            panel.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            guard host.bounds.height < 510, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw RPCError("Unexpected sheet size")
            }
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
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
        try await mount("offline")
        store.isConnected = true
        try await mount("empty")
        guard node("models.folder") != nil, node("models.reload") != nil else { throw RPCError("Missing setup actions") }
        try await press("models.add")
        try capture(panel.contentView!, "form")
        guard node("models.address") != nil, node("models.id") != nil,
              node("models.key") != nil, node("models.save") != nil else { throw RPCError("Missing form fields") }
        models = [("pro","Atlas Pro"),("swift","Atlas Flash"),("vision","Vista Vision"),("mini","Studio Mini")].map {
            .object(["modelId":.string("local:" + $0), "name":.string($1), "description":.string("Local")])
        }
        try await mount("catalog")
        store.modelConfigurationTarget = "call"
        try await Task.sleep(for: .milliseconds(120))
        let chat = store.currentModelID
        try await press("models.option.local:vision")
        guard selectedCall == "local:vision", store.currentModelID == chat else { throw RPCError("Wrong model selection") }
        try await mount("dark", dark: true)
        print("PASS: model setup, empty catalog, chat and call list, revision confirmation, independent model selection")
    }
}

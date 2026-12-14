import AppKit
import SwiftUI
import PiKit
@testable import PiriAssistant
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
        var registryUnavailable = false
        var selectedCall = "local:swift"
        let transport = ClawdSessionTransport(request: { method, _, _ in
            guard method == "_plaude/model_catalog" else { throw RPCError("Unexpected request " + method) }
            if registryUnavailable { throw RPCError("provider-only-detail") }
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
            guard host.bounds.height < 600, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw RPCError("Unexpected sheet size \(host.bounds)")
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
        guard node("models.address") == nil, node("models.id") != nil,
              node("models.key") != nil, node("models.save") != nil,
              node("models.provider") != nil else { throw RPCError("Unexpected basic form") }
        store.setInterfaceLocale("en-US")
        try await Task.sleep(for: .milliseconds(180))
        try capture(panel.contentView!, "form-en")
        store.setInterfaceLocale("zh-CN")
        try await press("models.advanced")
        guard node("models.address") != nil, node("models.protocol") != nil else { throw RPCError("Missing advanced controls") }
        try capture(panel.contentView!, "advanced")
        try await press("models.provider")
        guard let menu = store.referenceMenu, menu.externalPresentation,
              menu.items.map(\.id) == ModelProviderPreset.allCases.map(\.rawValue),
              menu.items.first?.checked == true else { throw RPCError("Missing native provider menu") }
        menu.onSelect?("custom")
        try await Task.sleep(for: .milliseconds(180))
        guard node("models.address") != nil, node("models.advanced") == nil else { throw RPCError("Custom fields hidden") }
        try capture(panel.contentView!, "custom")
        var draft = ModelEndpointDraft()
        draft.key = "fixture"
        draft.choose(.ollama, direct: false)
        guard draft.key.isEmpty, PiEndpointCatalog.isLocal(draft.address) else { throw RPCError("Preset kept old key") }
        draft.key = "fixture"
        draft.editAddress("https://localhost.example.test")
        guard draft.key.isEmpty, !PiEndpointCatalog.isLocal(draft.address) else { throw RPCError("Address change kept key") }
        models = [("pro","Atlas Pro"),("swift","Atlas Flash"),("vision","Vista Vision"),("mini","Studio Mini")].map {
            .object(["modelId":.string("local:" + $0), "name":.string($1), "description":.string("Local"), "supportsImages":.bool($0 == "vision")])
        }
        try await mount("catalog")
        store.modelConfigurationTarget = "cuet"
        try await Task.sleep(for: .milliseconds(120))
        guard node("models.option.cuet.auto") != nil else { throw RPCError("Missing Cuet auto option") }
        try capture(panel.contentView!, "cuet")
        if PlaudeEdition.isPublic {
            let settings = PiriSettings.shared
            guard PlaudeEdition.publicBundleIdentifier.hasPrefix("app.plaude.test.") else { throw RPCError("Test suite required") }
            defer { UserDefaults.standard.removePersistentDomain(forName: PiriSettings.defaultsSuiteName) }
            try settings.saveDirectAPI(address: "http://localhost:1234/v1/chat/completions", model: "local", key: "", images: false)
            guard settings.directAPIReady, settings.apiBaseURL == "http://localhost:1234/v1" else { throw RPCError("Invalid local connection") }
            do {
                try settings.saveDirectAPI(address: "https://example.test", model: "other", key: "", images: true)
                throw RPCError("Saved a missing API key")
            } catch let error as RPCError where error.message.contains("API Key") {}
            guard settings.apiModel == "local", settings.backend == .openAI else { throw RPCError("Invalid draft was committed") }
            try await press("models.option.local:vision")
            guard settings.backend == .pi, settings.piModel == "local:vision",
                  selectedCall == "local:swift" else { throw RPCError("Cuet model selection failed") }
            try await press("models.option.cuet.auto")
            guard settings.backend == .pi, settings.piModel.isEmpty else { throw RPCError("Cuet auto selection failed") }
            print("PASS: independent Cuet API, invalid draft, explicit Pi and automatic routing")
        }
        store.modelConfigurationTarget = "call"
        try await Task.sleep(for: .milliseconds(120))
        let chat = store.currentModelID
        try await press("models.option.local:vision")
        guard selectedCall == "local:vision", store.currentModelID == chat else { throw RPCError("Wrong model selection") }
        try await mount("dark", dark: true)
        models.append(models[0])
        await store.refreshCuetModelCatalog()
        let ids = store.cuetPiModelChoices.map(\.id)
        guard ids.count == 4, ids.contains("local:pro"), store.cuetModelCatalogError == nil else {
            throw RPCError("Cuet model picker did not load the deduplicated Pi registry")
        }
        registryUnavailable = true
        await store.refreshCuetModelCatalog()
        guard store.cuetPiModelChoices.map(\.id) == ids, store.currentModelID == chat,
              store.cuetModelCatalogError?.contains("provider-only-detail") == false else {
            throw RPCError("Failed refresh lost the Cuet registry or changed model selection")
        }
        registryUnavailable = false
        models = []
        await store.refreshCuetModelCatalog()
        guard store.cuetPiModelChoices.map(\.id) == ids, store.cuetModelCatalogError != nil,
              !store.cuetModelCatalogLoading else {
            throw RPCError("Empty response replaced the last valid Cuet registry")
        }
        print("PASS: model setup, empty catalog, chat and call list, revision confirmation, independent model selection")
    }
}

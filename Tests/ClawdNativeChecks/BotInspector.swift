import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

private struct InspectorFixture: View {
    @EnvironmentObject var store: AppStore
    var body: some View { if let bot = store.activeBot { BotInspectorView(bot: bot) } }
}

@main struct BotInspectorChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; app.run()
    }
    @MainActor static func run() async throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let out = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? root.appendingPathComponent("Artifacts/bot-clawd-1.0.1/inspector")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let suite = "plaude.inspector." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let modelID = "custom:team:work-model"
        var modelRequests = 0
        let transport = ClawdSessionTransport(request: { method, fields, _ in
            guard method == "_plaude/model_catalog", fields.isEmpty else { throw RPCError("Unexpected model fixture request") }
            modelRequests += 1
            return .object(["availableModels": .array([.object(["modelId": .string(modelID), "name": .string("Work Model")])])])
        }, notify: { _, _ in }, bridge: { _, _, _ in .null })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: out.appendingPathComponent("unused-index.json"), companionTransport: transport)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite) }
        var bots: [[String: JSON]] = [
            ["id": .string("inspector-a"), "name": .string("Plaude"), "role": .string("团队协调"), "instructions": .string("用户自己写的工作人格。不要在改头像时写这里。"), "sessionID": .string("session-a"), "revision": .string("a1"), "avatarShape": .string("triangle"), "avatarColor": .string("orange"), "workspace": .string(out.path)],
            ["id": .string("inspector-b"), "name": .string("设计搭档"), "role": .string("视觉与交互"), "instructions": .string("另一位同事自己的约定。"), "sessionID": .string("session-b"), "revision": .string("b1"), "avatarShape": .string("square"), "avatarColor": .string("blue"), "workspace": .string(out.path)]
        ]
        var appearanceFails = true, fieldFails = true, appearances: [[String: JSON]] = [], fieldsSaved: [[String: JSON]] = []
        var memory = ["inspector-a": "记住这是一份真实归属的隔离测试记忆。", "inspector-b": "另一位同事的记忆。"]
        var mutationCount = 1
        func list() -> JSON { .object(["bots": .array(bots.map(JSON.object)), "rooms": .array([]), "tasks": .array([]), "activity": .array([])]) }
        store.botTransport = { fields in
            switch fields["action"]?.string {
            case "list": return list()
            case "appearance":
                appearances.append(fields)
                guard Set(fields.keys) == ["action", "bot_id", "revision", "avatar_shape", "avatar_color", "request_id"] else { throw RPCError("Appearance request included unrelated profile fields") }
                if appearanceFails { throw RPCError("Probe appearance save failed") }
                try await Task.sleep(for: .milliseconds(90))
                let index = bots.firstIndex { $0["id"] == fields["bot_id"] }!
                guard bots[index]["revision"] == fields["revision"] else { throw RPCError("Probe stale appearance revision") }
                bots[index]["avatarShape"] = fields["avatar_shape"]; bots[index]["avatarColor"] = fields["avatar_color"]
                mutationCount += 1; bots[index]["revision"] = .string("a\(mutationCount)")
                return .object(["bot": .object(bots[index])])
            case "update":
                fieldsSaved.append(fields)
                let field = fields["pi_model"] == nil ? "role" : "pi_model"
                guard Set(fields.keys) == ["action", "bot_id", "revision", field, "request_id"] else { throw RPCError("Field editor wrote an unrelated profile field") }
                if fieldFails { throw RPCError("Probe field save failed") }
                let index = bots.firstIndex { $0["id"] == fields["bot_id"] }!
                guard bots[index]["revision"] == fields["revision"] else { throw RPCError("Probe stale field revision") }
                bots[index][field == "role" ? "role" : "piModel"] = fields[field]
                mutationCount += 1; bots[index]["revision"] = .string("a\(mutationCount)")
                return .object(["bot": .object(bots[index])])
            case "memory":
                let id = fields["bot_id"]!.string
                if let text = fields["text"]?.string { memory[id] = text }
                return .object(["memory": .object(["text": .string(memory[id]!), "revision": .string("memory-1")])])
            default: throw RPCError("Unexpected inspector fixture action")
            }
        }
        store.isConnected = true; store.mode = .bot; store.sessionID = "session-a"; store.page = .conversation; store.botInspectorSection = "library"; store.draft = "保留主聊天草稿"; await store.refreshBotTeam(); store.botInspectorVisible = true
        let prefs = InterfacePreferences(defaults: defaults); prefs.motion = "reduced"; prefs.appearance = "light"; prefs.desktopClawdEnabled = false
        let host = NSHostingView(rootView: InspectorFixture().environmentObject(store).environmentObject(prefs).environment(\.plaudeReduceMotion, true))
        let window = NSWindow(contentRect: .init(x: 30, y: 55, width: 292, height: 740), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let foreground = NSWorkspace.shared.frontmostApplication
        window.isReleasedWhenClosed = false; window.contentView = host; window.appearance = NSAppearance(named: .aqua)
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil); if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options: []) } }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        func value(_ node: NSObject, _ key: String) -> Any? { node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) : nil }
        func nodes(_ object: Any) -> [NSObject] { guard let node = object as? NSObject else { return [] }; return [node] + (((value(node, "accessibilityChildren") ?? node.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap(nodes) }
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw RPCError(message) } }
        func wait(_ label: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<250 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
            throw RPCError("Inspector timed out: " + label)
        }
        func capture(_ name: String, _ supplied: NSView? = nil) async throws {
            let view = supplied ?? host
            view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(200))
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!; view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
        }
        func web(_ selector: String, includingPopovers: Bool = false) async throws -> WKWebView {
            var found: WKWebView?
            try await wait(selector) {
                let views = includingPopovers ? NSApp.windows.filter(\.isVisible).flatMap { $0.contentView.map(all) ?? [] } : all(host)
                for view in views.compactMap({ $0 as? WKWebView }) { if (try? await view.evaluateJavaScript("!!document.querySelector(" + String(data: try JSONEncoder().encode(selector), encoding: .utf8)! + ")")) as? Bool == true { found = view; return true } }
                return false
            }; return found!
        }
        let library = try await web(".grok-inspector")
        try await wait("memory load") { !store.botMemoryLoading && !store.botMemory.isNull }
        let read = try await library.evaluateJavaScript("({rows:document.querySelectorAll('[data-pane-row]').length,cards:document.querySelectorAll('ul').length,overflow:document.documentElement.scrollWidth>innerWidth+1,text:document.body.innerText})") as! [String: Any]
        try require(read["rows"] as? Int == 5 && read["cards"] as? Int == 3 && read["overflow"] as? Bool == false, "Original library section/card/row layout lost a real field")
        try await capture("library-light")
        window.appearance = NSAppearance(named: .darkAqua); try await capture("library-dark"); window.appearance = NSAppearance(named: .aqua)
        let button = nodes(host).first { value($0, "accessibilityIdentifier") as? String == "bot.inspector.appearance" }
        try require((button as AnyObject?)?.accessibilityPerformPress?() == true, "Inspector avatar did not directly open its appearance picker")
        let picker = try await web(".appearance-picker", includingPopovers: true)
        let options = try await picker.evaluateJavaScript("""
            (() => {
              const tiles = [...document.querySelectorAll('.appearance-shape')];
              const selected = tiles.filter(tile => tile.getAttribute('aria-pressed') === 'true');
              const plate = selected.length === 1 && getComputedStyle(selected[0], '::before');
              return { count:tiles.length, colors:document.querySelectorAll('.appearance-color').length,
                shapesOnly:!document.querySelector('.appearance-picker select') && !document.querySelector('.appearance-preview-toggle'),
                selectedPlate:!!plate && plate.backgroundColor !== 'rgba(0, 0, 0, 0)' && plate.boxShadow.includes('inset'),
                noCornerMarks:tiles.every(tile => ['none', 'normal'].includes(getComputedStyle(tile, '::after').content)),
                portraitsOnly:tiles.every(tile => !tile.innerText.trim() && !tile.title && !!tile.getAttribute('aria-label')),
                centered:tiles.every(tile => {
                  const box = tile.getBoundingClientRect(), svg = tile.querySelector('svg').getBoundingClientRect();
                  return Math.abs(box.x + box.width/2 - svg.x - svg.width/2) <= 1 &&
                    Math.abs(box.y + box.height/2 - svg.y - svg.height/2) <= 1;
                }),
                fits:tiles.every(tile => {
                  const box = tile.getBoundingClientRect();
                  return box.left >= 0 && box.top >= 0 && box.right <= innerWidth + 1 && box.bottom <= innerHeight + 1;
                }) };
            })()
            """) as! [String: Any]
        try require(options["count"] as? Int == 14 && options["colors"] as? Int == 0 && options["portraitsOnly"] as? Bool == true &&
            options["centered"] as? Bool == true && options["fits"] as? Bool == true && options["shapesOnly"] as? Bool == true &&
            options["selectedPlate"] as? Bool == true && options["noCornerMarks"] as? Bool == true,
            "Inspector picker requires 14 centered portraits and a single inset selection plate without corner marks")
        try await capture("appearance-popover", picker.window!.contentView!)
        try await capture("avatar-edit-active")
        var hero: WKWebView?
        for candidate in all(host).compactMap({ $0 as? WKWebView }) { if (try? await candidate.evaluateJavaScript("!!window.plaudeBot")) as? Bool == true { hero = candidate; break } }
        try require(hero != nil, "Inspector character document missing")
        _ = try await hero!.evaluateJavaScript("window.fixtureInspectorFigure=window.plaudeBot.svg;true")
        let soul = bots[0]["instructions"], name = bots[0]["name"], role = bots[0]["role"]
        _ = try await picker.evaluateJavaScript("document.querySelector('[aria-label=蝴蝶结]').click();true")
        try await wait("appearance failure retained") { store.botInspectorEditing.appearanceError != nil && !store.botInspectorEditing.appearanceSaving }
        try require(store.botInspectorEditing.shape == "bow" && store.botInspectorEditing.appearancePresented && store.botEditor == nil, "Appearance failure lost the preview or opened full settings")
        try await wait("same living avatar previews failed draft") { (try await hero!.evaluateJavaScript("window.fixtureInspectorFigure===window.plaudeBot.svg && window.plaudeBot.options.shape==='bow'")) as? Bool == true }
        appearanceFails = false; await store.retryBotInspectorAppearance(store.activeBot!)
        try await wait("appearance saves outfit and retains original accent") { !store.botInspectorEditing.appearanceSaving && store.activeBot?.avatarShape == "bow" && store.activeBot?.avatarColor == "orange" }
        try require(bots[0]["instructions"] == soul && bots[0]["name"] == name && bots[0]["role"] == role, "Appearance rewrote unrelated identity content")
        let appearanceRequests = appearances.count
        _ = try await picker.evaluateJavaScript("window.webkit.messageHandlers.botAppearance.postMessage({action:'color',value:'blue',nonce:window.plaudeAppearanceToken});true")
        try await Task.sleep(for: .milliseconds(100))
        try require(appearances.count == appearanceRequests, "The outfit-only picker accepted a color mutation")
        store.botInspectorEditing.appearancePresented = false
        _ = try await picker.evaluateJavaScript("window.webkit.messageHandlers.botAppearance.postMessage({action:'shape',value:'party',nonce:window.plaudeAppearanceToken});true")
        try await Task.sleep(for: .milliseconds(120))
        try require(appearances.count == appearanceRequests, "Closed picker callback mutated the native profile")
        _ = try await library.evaluateJavaScript("document.querySelector('[data-details-pane=role][data-pane-row]').click();true")
        try await wait("only requested field editor") { window.attachedSheet?.contentView.map(all)?.contains { ($0 as? NSTextView)?.string == "团队协调" } == true }
        let text = all(window.attachedSheet!.contentView!).compactMap { $0 as? NSTextView }.first!
        text.setSelectedRange(NSRange(location: 0, length: (text.string as NSString).length)); text.insertText("新的团队协调职责", replacementRange: text.selectedRange())
        try await wait("native editor binding") { store.botInspectorEditing.editorText == "新的团队协调职责" }
        await store.saveBotInspectorField()
        try require(store.botInspectorEditing.editor != nil && store.botInspectorEditing.editorError != nil && store.botInspectorEditing.editorText == "新的团队协调职责", "Failed field save dismissed or lost the draft")
        try await capture("field-save-failure", window.attachedSheet!.contentView!)
        fieldFails = false; await store.retryBotInspectorField()
        try await wait("field success closes editor") { store.botInspectorEditing.editor == nil && window.attachedSheet == nil }
        try require(bots[0]["role"] == .string("新的团队协调职责") && bots[0]["instructions"] == soul, "Role editor rewrote SOUL")
        try await wait("model row shows inherited selection") { (try await library.evaluateJavaScript("document.querySelector('[data-details-pane=piModel][data-pane-row]').innerText.includes('跟随对话模型')")) as? Bool == true }
        _ = try await library.evaluateJavaScript("document.querySelector('[data-details-pane=piModel][data-pane-row]').click();true")
        try await wait("model editor loads Pi inventory") { store.botInspectorEditing.editor?.field == .piModel && modelRequests == 1 && window.attachedSheet != nil }
        func pressModel(_ id: String) async throws {
            var button: NSObject?
            try await wait("model button " + id) {
                guard let sheet = window.attachedSheet?.contentView else { return false }
                button = nodes(sheet).first { value($0, "accessibilityIdentifier") as? String == "bot.inspector.model." + id }
                return button != nil
            }
            try require((button as AnyObject?)?.accessibilityPerformPress?() == true, "Model choice cannot be selected")
        }
        try await pressModel(modelID)
        try await wait("explicit model selection") { store.botInspectorEditing.editorText == modelID }
        await store.saveBotInspectorField()
        try await wait("model override saved on the selected Bot") { store.activeBot?.piModel == modelID && window.attachedSheet == nil }
        try await wait("model row shows explicit selection") { (try await library.evaluateJavaScript("document.querySelector('[data-details-pane=piModel][data-pane-row]').innerText.includes('work-model')")) as? Bool == true }
        _ = try await library.evaluateJavaScript("document.querySelector('[data-details-pane=piModel][data-pane-row]').click();true")
        try await wait("saved override reopens") { store.botInspectorEditing.editorText == modelID && store.botInspectorEditing.editor?.field == .piModel }
        try await pressModel("follow")
        try await wait("inherit model choice") { store.botInspectorEditing.editorText.isEmpty }
        await store.saveBotInspectorField()
        try await wait("model override cleared") { store.activeBot?.piModel == "" && window.attachedSheet == nil }
        try await wait("model row shows cleared selection") { (try await library.evaluateJavaScript("document.querySelector('[data-details-pane=piModel][data-pane-row]').innerText.includes('跟随对话模型')")) as? Bool == true }
        try require(bots[1]["piModel"] == nil && bots[0]["instructions"] == soul, "Model edit affected a different profile field")
        _ = try await library.evaluateJavaScript("document.querySelector('[data-details-pane=instructions][data-pane-row]').click();true")
        try await wait("instruction editor") { store.botInspectorEditing.editor?.field == .instructions }
        store.botInspectorEditing.editorText = "保留未保存的工作约定草稿。"
        let stale: [String: Any] = ["action": "role", "documentID": try await library.evaluateJavaScript("window.plaudeInspectorDocument"), "owner": store.profile, "botID": "inspector-a", "revision": store.activeBot!.revision]
        store.sessionID = "session-b"; store.botInspectorVisible = true
        try await wait("switch withdraws old editor") { store.botInspectorEditing.botID == "inspector-b" && store.botInspectorEditing.editor == nil && window.attachedSheet == nil }
        let beforeStale = appearances.count + fieldsSaved.count
        _ = try? await picker.evaluateJavaScript("window.webkit.messageHandlers.botAppearance.postMessage({action:'color',value:'red',nonce:window.plaudeAppearanceToken});true")
        _ = try? await library.callAsyncJavaScript("window.webkit.messageHandlers.botInspector.postMessage(body);return true", arguments: ["body": stale], in: nil, contentWorld: .page)
        try await Task.sleep(for: .milliseconds(120))
        try require(store.botInspectorEditing.editor == nil && beforeStale == appearances.count + fieldsSaved.count && store.activeBot?.avatarColor == "blue", "Old inspector callbacks followed another Bot")
        store.sessionID = "session-a"; store.botInspectorVisible = true
        try await wait("return to original Bot") { store.botInspectorEditing.botID == "inspector-a" }
        store.openBotInspectorField(.instructions, bot: store.activeBot!)
        try require(store.botInspectorEditing.editorText == "保留未保存的工作约定草稿。" && bots[0]["instructions"] == soul, "Switching Bots lost an unsaved field draft")
        store.botInspectorEditing.editor = nil
        try require(store.draft == "保留主聊天草稿", "Inspector mutation overwrote the chat draft")
        try await wait("latest original Bot library snapshot") { (try await library.evaluateJavaScript("document.body.innerText.includes('新的团队协调职责')")) as? Bool == true }
        _ = try await library.evaluateJavaScript("document.querySelector('[data-details-pane=artifacts][data-pane-row]').click();true")
        try await wait("actual Bot gallery navigation") { store.page == .artifacts }
        try require(store.artifactGalleryContext?.mode == .bot && store.artifactGalleryContext?.session == "session-a", "Library files route lost its native Bot target")
        let report: [String: Any] = ["actualNativeAndWebKit": true, "originalLibraryComponents": "Grok Bot 1.1.0 fN/pN/xN", "library": read, "picker": options, "avatarDirectNativePress": true, "sameAvatarSVGThroughPickerAndFailure": true, "appearanceFailureRetainsPickerAndDraft": true, "appearanceOnlyNativeFields": true, "SOULNameRolePreserved": true, "closedAndSwitchedCallbacksRejected": true, "fieldFailureRetainsNativeEditor": true, "fieldDraftSurvivesBotSwitch": true, "mainChatDraftPreserved": true, "nativeBotGalleryTarget": true, "appearanceRequests": appearances.count, "fieldRequests": fieldsSaved.count, "modelRequests": modelRequests, "modelOverrideAndInherit": true, "liveProfilesMutated": false]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("verification.json"))
        print("PASS: original inspector library cards; direct avatar popover; narrow appearance persistence/failure; native field editor and retry; close/switch stale callbacks; per-Bot draft isolation")
    }
}

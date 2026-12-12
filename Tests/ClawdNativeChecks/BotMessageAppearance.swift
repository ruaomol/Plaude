import AppKit
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class MessageAppearanceBridge: NSObject, WKScriptMessageHandler {
    var messages: [[String: Any]] = []
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { messages.append(body) }
    }
}

/// Real packaged renderers and the original MessageEditor; bridge actions are
/// recorded without executing a model, forking a session or changing profiles.
@main struct BotMessageAppearanceChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let out = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-presence-polish")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let suite = "plaude.bot-appearance." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: out.appendingPathComponent("unused-index.json"))
        defer { store.shutdown() }
        let window = NSWindow(contentRect: .init(x: 35, y: 50, width: 780, height: 650), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let foreground = NSWorkspace.shared.frontmostApplication
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options: []) } }
        func wait(_ label: String, _ check: () async throws -> Bool) async throws {
            for _ in 0..<240 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
            throw RPCError("Bot message appearance timed out: " + label)
        }
        func renderer(bot: Bool) async throws -> (WKWebView, ChatTranscriptSurface.Coordinator, MessageAppearanceBridge) {
            let resource = ChatTranscriptSurface.Coordinator(store: store, botSurface: bot), bridge = MessageAppearanceBridge()
            let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
            config.setURLSchemeHandler(resource, forURLScheme: "plaude-chat"); config.userContentController.add(bridge, name: "chat")
            let web = WKWebView(frame: .zero, configuration: config); resource.surfaceView = web; web.setValue(false, forKey: "drawsBackground")
            window.contentView = web; NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
            web.load(URLRequest(url: resource.surfaceURL))
            try await wait("renderer ready") { bridge.messages.contains { $0["action"] as? String == "ready" } }
            return (web, resource, bridge)
        }
        let items: [[String: Any]] = [["id":"human-fixture","kind":"user","text":"你好"],["id":"reply-fixture","kind":"assistant","text":"你好，一起开始。"]]
        var source: [String: Any] = ["sessionID":"appearance-session","locale":"zh-CN","items":items,"busy":false,"loading":false,"dark":false,"reducedMotion":true,"controlsDisabled":false,"readOnly":false,"mode":"chat","textSize":14,"font":"sans","bots":[],"editingID":"human-fixture","editText":"你好"]
        func apply(_ web: WKWebView) async throws {
            _ = try await web.callAsyncJavaScript("window.plaudeUpdate(snapshot);return true", arguments: ["snapshot":source], in: nil, contentWorld: .page)
            try await wait("message projected") { (try await web.evaluateJavaScript("!!document.querySelector('[data-message-id=human-fixture]')")) as? Bool == true }
        }
        func measure(_ web: WKWebView) async throws -> [String: Any] {
            try await web.evaluateJavaScript("(()=>{const box=document.querySelector('.user-edit-bubble'),text=document.querySelector('.user-edit-text'),actions=document.querySelector('.user-edit-actions'),save=document.querySelector('.user-edit-save'),s=getComputedStyle(box),r=box.getBoundingClientRect(),t=text.getBoundingClientRect(),a=actions.getBoundingClientRect();return {paddingX:parseFloat(s.paddingLeft),paddingY:parseFloat(s.paddingTop),width:r.width,height:r.height,textWidth:t.width,textHeight:t.height,actionsRight:a.right,bubbleRight:r.right,saveHeight:save.getBoundingClientRect().height,saveDisabled:save.disabled,overflow:document.documentElement.scrollWidth>innerWidth+1,font:s.fontSize,bg:s.backgroundColor}})()") as! [String: Any]
        }
        let (ordinary, ordinaryResource, ordinaryBridge) = try await renderer(bot: false)
        try await apply(ordinary)
        try await wait("ordinary editor") { (try await ordinary.evaluateJavaScript("!!document.querySelector('.user-edit-text')")) as? Bool == true }
        let baseline = try await measure(ordinary)
        ordinary.configuration.userContentController.removeScriptMessageHandler(forName: "chat"); ordinary.stopLoading(); ordinaryResource.invalidate(); _ = ordinaryBridge
        let (web, resource, bridge) = try await renderer(bot: true)
        defer { web.configuration.userContentController.removeScriptMessageHandler(forName: "chat"); web.stopLoading(); resource.invalidate() }
        source["botMode"] = true; source["owner"] = ["id":"owner","name":"同事","avatarShape":"blob","avatarColor":"sage"]
        source["botParticipants"] = [["id":"peer","name":"协作者","avatarShape":"square","avatarColor":"magenta"]]
        try await apply(web)
        try await wait("Bot editor") { (try await web.evaluateJavaScript("!!document.querySelector('.user-edit-text')")) as? Bool == true }
        let short = try await measure(web)
        try JSONSerialization.data(withJSONObject: ["ordinary":baseline,"bot":short], options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("editor-layout-comparison.json"))
        precondition(short["paddingX"] as! Double == baseline["paddingX"] as! Double && short["paddingY"] as! Double == baseline["paddingY"] as! Double)
        precondition(short["textWidth"] as! Double >= 24 && short["width"] as! Double >= 50 && short["saveHeight"] as! Double >= 24 && short["saveDisabled"] as? Bool == true)
        _ = try await web.evaluateJavaScript("window.originalBotEditor=document.querySelector('.user-edit-text');true")
        let edited = "  你好，我们一起做点事情。\n" + String(repeating: "长内容用于检查自动换行和编辑框内部滚动。\n", count: 35)
        _ = try await web.callAsyncJavaScript("const e=document.querySelector('.user-edit-text');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(e,text);e.dispatchEvent(new Event('input',{bubbles:true}));return true", arguments: ["text":edited], in: nil, contentWorld: .page)
        try await wait("edit enabled") { (try await web.evaluateJavaScript("!document.querySelector('.user-edit-save').disabled")) as? Bool == true }
        source["owner"] = ["id":"owner","name":"同事","avatarShape":"heart","avatarColor":"blue"]
        try await apply(web)
        try await wait("appearance updated while editing") { (try await web.evaluateJavaScript("document.querySelector('.bot-thread').style.getPropertyValue('--bot-human-accent')==='#1084FE'")) as? Bool == true }
        let sameEditor = try await web.evaluateJavaScript("document.querySelector('.user-edit-text')===window.originalBotEditor") as? Bool
        precondition(sameEditor == true)
        window.setContentSize(.init(width: 390, height: 420))
        try await wait("compact width") { (try await web.evaluateJavaScript("innerWidth===390")) as? Bool == true }
        let compact = try await measure(web)
        let editorHeight = compact["textHeight"] as! Double
        let actionRight = compact["actionsRight"] as! Double, bubbleRight = compact["bubbleRight"] as! Double
        precondition(compact["overflow"] as? Bool == false && editorHeight <= 169 && abs(actionRight - bubbleRight) < 1)
        _ = try await web.evaluateJavaScript("document.querySelector('.user-edit-text').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',isComposing:true,keyCode:229,bubbles:true}));true")
        precondition(!bridge.messages.contains { $0["action"] as? String == "saveEdit" })
        _ = try await web.evaluateJavaScript("document.querySelector('.user-edit-save').click();true")
        try await wait("real save bridge") { bridge.messages.contains { $0["action"] as? String == "saveEdit" } }
        let save = bridge.messages.last { $0["action"] as? String == "saveEdit" }!
        precondition(save["sessionID"] as? String == "appearance-session" && save["value"] as? String == "human-fixture" && save["text"] as? String == edited)
        try await wait("portrait remains beside the reply after editor resize") {
            (try await web.evaluateJavaScript("(()=>{const a=document.querySelector('.bot-live-actor')?.getBoundingClientRect(),b=document.querySelector('.bot-actor-slot')?.getBoundingClientRect();return !!a&&!!b&&Math.abs(a.top-b.top)<2})()")) as? Bool == true
        }
        let picture = try await web.takeSnapshot(configuration: nil)
        try NSBitmapImageRep(data: picture.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("bot-editor-compact.png"))
        _ = try await web.evaluateJavaScript("document.querySelector('.user-edit-cancel').click();true")
        try await wait("cancel bridge") { bridge.messages.contains { $0["action"] as? String == "cancelEdit" && $0["value"] as? String == "human-fixture" } }
        source["editingID"] = ""; window.setContentSize(.init(width: 780, height: 650))
        var colors: [[String: Any]] = []
        for (room, dark, color) in [(false,false,"sage"),(false,false,"blue"),(false,true,"blue"),(true,false,"sage"),(true,true,"blue")] {
            source["room"] = room; source["dark"] = dark; source["owner"] = ["id":"owner","avatarColor":color]
            try await apply(web)
            let expected = room ? "#D97757" : color == "sage" ? "#84987B" : "#1084FE"
            try await wait("bubble theme") { (try await web.evaluateJavaScript("!!document.querySelector('.bot-human-message') && document.querySelector('.bot-thread').style.getPropertyValue('--bot-human-accent')==='\(expected)' && document.documentElement.dataset.mode==='\(dark ? "dark" : "light")'")) as? Bool == true }
            let sample = try await web.evaluateJavaScript("(()=>{const e=document.querySelector('.bot-human-message'),c=document.createElement('canvas'),x=c.getContext('2d');x.fillStyle=getComputedStyle(e).backgroundColor;x.fillRect(0,0,1,1);return {accent:document.querySelector('.bot-thread').style.getPropertyValue('--bot-human-accent'),rgba:[...x.getImageData(0,0,1,1).data],background:getComputedStyle(e).backgroundColor}})()") as! [String: Any]
            let rgb = sample["rgba"] as! [Int]
            if room { precondition(sample["accent"] as? String == "#D97757" && rgb[0] > rgb[1] && rgb[1] > rgb[2]) }
            else if color == "sage" { precondition(rgb[1] > rgb[0] && rgb[1] > rgb[2]) }
            else { precondition(rgb[2] > rgb[0] && rgb[2] > rgb[1]) }
            colors.append(["room":room,"dark":dark,"color":color,"sample":sample])
        }
        let result: [String: Any] = ["passed":true,"scope":"Real Chat/Bot WKWebViews, shared MessageEditor and recorded renderer actions; no native save/fork or model request","ordinaryEditor":baseline,"shortEditor":short,"compactEditor":compact,"sameEditorAcrossColorChange":true,"saveIDsAndWhitespaceRetained":true,"compositionEnterDidNotSave":true,"colors":colors]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("message-appearance.json"))
        print("PASS: Bot edit layout matches ordinary chat, short/long/compact content, retained input and original bridge identity; owner and group tints in both themes")
    }
}

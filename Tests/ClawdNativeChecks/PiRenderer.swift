import AppKit
import ScreenCaptureKit
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class PiCaptureBridge: NSObject, WKScriptMessageHandler {
    var messages: [[String: Any]] = []
    var forward: ((WKUserContentController, WKScriptMessage) -> Void)?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        messages.append(body)
        // Read-only presentation effects only. No clipboard/model/filesystem.
        if ["ready", "rendered", "viewportPosition", "openBotConversation", "trySkill"].contains(body["action"] as? String ?? "") { forward?(controller, message) }
    }
}

/// Actual production WK documents + AppStore/native action validation. All
/// identities/defaults/roster are disposable; no microphone or model request.
@main struct PiRendererChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; app.run()
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default, suite = "pi-renderer-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!, folder = fm.temporaryDirectory.appendingPathComponent(suite)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: folder) }
        let out = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build/pi-renderer")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        defaults.set("zh-CN", forKey: "interfaceLocale")
        for mode in [WorkspaceMode.chat, .code, .bot] {
            defaults.set(true, forKey: "independentRuntimeV1"); defaults.set("fixture-owner", forKey: "piProfile")
            let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("sessions.json"))
            store.profile = "fixture-owner"
            defer { store.shutdown() }
            store.botTransport = { _ in .object([
                "bots": .array([.object(["id": .string("a"), "name": .string("小满"), "role": .string("Fixture"),
                                        "sessionID": .string("canonical-a"), "workspace": .string(folder.path), "revision": .string("r1")])]),
                "rooms": .array([]), "tasks": .array([]), "activity": .array([]), "links": .array([])]) }
            store.isConnected = true; store.mode = mode
            if mode == .bot { await store.refreshBotTeam() }
            store.sessionID = "canonical-a"; store.page = .conversation
            let reply = """
            ## 把周末留给自己

            先留出 **两小时**，沿着河边走一段，剩下的时间给书店和咖啡。调整下面的预算，就能看到还能剩下多少。

            ```openui
            root = Col([Card([Title("周末预算", "md"), Slider($amount, 0, 500, 10, "餐饮", " 元"), Text("剩余 " + @Format(500 - $amount, "number", 0) + " 元"), Button("重置", @Reset($amount), "outline")])])
            $amount = 150
            ```

            计算方式也很简单。
            
            ```swift
            let remaining = 500 - amount
            ```
            """
            store.transcript.items = [.init(id:"human",kind:.user,text:"周末怎么过？我有 500 元，想放松一下。"),
                                      .init(id:"reflection",kind:.thought,text:"先分配可调整的预算，再安排步行和休息。"),
                                      .init(id:"answer",kind:.assistant,text:reply)]
            let prefs = InterfacePreferences(defaults: defaults); prefs.desktopClawdEnabled = false
            let chat = ChatTranscriptSurface.Coordinator(store: store, botSurface: mode == .bot), bridge = PiCaptureBridge()
            bridge.forward = { chat.userContentController($0, didReceive: $1) }
            let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent(); config.setURLSchemeHandler(chat, forURLScheme: "plaude-chat"); config.userContentController.add(bridge, name: "chat")
            let capture = #"window.fixtureErrors=[];addEventListener('error',e=>fixtureErrors.push(e.message));addEventListener('unhandledrejection',e=>fixtureErrors.push(String(e.reason)));"#
            config.userContentController.addUserScript(.init(source: capture, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            let web = WKWebView(frame: .zero, configuration: config); chat.surfaceView = web; web.navigationDelegate = chat
            let window = NSWindow(contentRect: .init(x: 30, y: 40, width: 780, height: 890), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = web; web.frame = window.contentView!.bounds
            // WebKit suspends the disclosure animation in fully occluded windows.
            window.orderFront(nil)
            defer { window.orderOut(nil); chat.invalidate(); web.stopLoading(); config.userContentController.removeScriptMessageHandler(forName: "chat") }
            func require(_ value: Bool, _ why: String) throws { if !value { throw RPCError(why) } }
            func wait(_ why: String, _ condition: () async throws -> Bool) async throws {
                for _ in 0..<240 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
                throw RPCError("Timed out: " + why)
            }
            func picture(_ view: WKWebView, _ name: String) async throws {
                _ = try await view.callAsyncJavaScript("await document.fonts.ready;return true", arguments: [:], in: nil, contentWorld: .page)
                let image = try await view.takeSnapshot(configuration: nil), opaque = NSImage(size: image.size)
                opaque.lockFocus(); NSColor(srgbRed: 252.0/255, green: 252.0/255, blue: 251.0/255, alpha: 1).setFill(); NSRect(origin: .zero, size: image.size).fill()
                image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1); opaque.unlockFocus()
                guard let tiff = opaque.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) else { throw RPCError("Cannot encode renderer snapshot") }
                try png.write(to: out.appendingPathComponent(name + ".png"))
            }
            chat.update(store: store, preferences: prefs, dark: false, reducedMotion: false, transcriptMode: "thinking", bottomInset: 0, dockTopInset: 0)
            web.load(URLRequest(url: chat.surfaceURL))
            let modeName = mode.rawValue
            try await wait(modeName + " prose") { (try await web.evaluateJavaScript("document.body.innerText.includes('河边') || fixtureErrors.length > 0")) as? Bool == true }
            try await Task.sleep(for:.milliseconds(480))
            try await picture(web, modeName)
            // WKWebView.takeSnapshot omits system selection highlights.
            // Capture only the fixture window, with a range inside real prose.
            window.makeFirstResponder(web)
            let selected = try await web.evaluateJavaScript("""
            (() => {
                const p=[...document.querySelectorAll('p')].find(n=>n.textContent.includes('河边'));
                if(!p)return '';
                const walker=document.createTreeWalker(p,NodeFilter.SHOW_TEXT);
                const phrase='沿着河边走一段';
                while(walker.nextNode()){
                    const text=walker.currentNode,start=text.data.indexOf(phrase);
                    if(start<0)continue;
                    const range=new Range();range.setStart(text,start);range.setEnd(text,start+phrase.length);
                    const selection=getSelection();
                    selection.removeAllRanges();selection.addRange(range);
                    p.scrollIntoView({block:'center',behavior:'instant'});
                    return selection.toString();
                }
                return '';
            })()
            """) as? String
            try require(selected == "沿着河边走一段", "Text selection lost in " + modeName)
            if #available(macOS 14.4, *) {
                try await Task.sleep(for: .milliseconds(180))
                let content = try await SCShareableContent.currentProcess
                guard let source = content.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else {
                    throw RPCError("Missing renderer window")
                }
                let filter = SCContentFilter(desktopIndependentWindow: source)
                let config = SCStreamConfiguration()
                config.width = Int(filter.contentRect.width)
                config.height = Int(filter.contentRect.height)
                config.showsCursor = false
                let shot = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let image = NSBitmapImageRep(cgImage: shot)
                let output = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Artifacts/text-selection")
                try fm.createDirectory(at: output, withIntermediateDirectories: true)
                try image.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(modeName+".png"))
            }
            let cleared = try await web.evaluateJavaScript("getSelection().removeAllRanges();getSelection().isCollapsed") as? Bool
            try require(cleared == true, "Could not clear selected text")
            let report = try await web.evaluateJavaScript("""
            (() => {
              const body=[...document.querySelectorAll('p')].find(p=>p.textContent.includes('河边'));
              const style=body&&getComputedStyle(body);
              return {surface:document.documentElement.dataset.surface||'',font:style?.fontFamily||'',size:style?.fontSize||'',line:style?.lineHeight||'',
                overflow:document.documentElement.scrollWidth>innerWidth+1, errors:fixtureErrors,
                thought:document.querySelectorAll('.activity-group').length,
                card:!!document.querySelector('.intelligent-block')?.shadowRoot?.querySelector('.iui-card'),
                fonts:[...document.fonts].filter(f=>f.status==='loaded').map(f=>f.family).slice(0,10)};
            })()
            """) as! [String:Any]
            let family = mode == .code ? "anthropic-sans" : "anthropic-serif"
            try require((report["font"] as? String)?.hasPrefix(family) == true && (report["fonts"] as? [String])?.contains(family) == true, "Missing reference font in \(modeName)")
            try require(report["size"] as? String == "16px" && report["line"] as? String == "24px" && report["thought"] as? Int == 1 && report["card"] as? Bool == true, "Unexpected layout in \(modeName)")
            _ = try await web.evaluateJavaScript("document.querySelector('.activity-group :is(button,[role=button])')?.click();true")
            // WebKit may throttle frames of an occluded test window. Wait for
            // the actual disclosure and body geometry rather than wall time.
            try await wait(modeName + " thought expansion") {
                (try await web.evaluateJavaScript("""
                (()=>{const section=document.querySelector('.activity-group'),body=section.querySelector('p');
                 return !!section.querySelector('[aria-expanded=true]') && section.clientHeight>34 && !!body &&
                    !section.querySelector('[data-starting-style],[data-animating]') &&
                    body.textContent.includes('可调整的预算') && body.getBoundingClientRect().height>0 &&
                    body.getBoundingClientRect().bottom<=section.getBoundingClientRect().bottom+1})()
                """)) as? Bool == true
            }
            try await picture(web, modeName + "-expanded")
            store.transcript.items = [.init(id:"u2",kind:.user,text:"请继续。"), .init(id:"t2",kind:.thought,text:"梳理新的预算和时间安排。")]
            store.isRunning = true
            func update() {
                chat.update(store: store, preferences: prefs, dark: true, reducedMotion: false, transcriptMode: "thinking", bottomInset: 0, dockTopInset: 0)
            }
            update()
            try await wait(modeName + " live thinking") {
                (try await web.evaluateJavaScript("!!document.querySelector('.activity-group[data-activity-live=true]')")) as? Bool == true
            }
            store.transcript.items.append(.init(id:"a2",kind:.assistant,text:"**周六**先去书店，再沿河散步，"))
            update()
            try await wait(modeName + " first prose") {
                (try await web.evaluateJavaScript("document.body.innerText.includes('周六')")) as? Bool == true
            }
            store.transcript.items[2].text += "回家前买些水果。"
            store.isRunning = false
            update()
            try await wait(modeName + " streamed completion") {
                (try await web.evaluateJavaScript("document.body.innerText.includes('买些水果') && document.body.innerText.split('周六').length===2 && !document.querySelector('.activity-group[data-activity-live=true]') && fixtureErrors.length===0")) as? Bool == true
            }
            print("PASS live thinking, streamed prose and dark finish")
            print("PASS \(modeName) — \(family) 16/24, interactive card, thought toggle")

            if mode == .chat || mode == .code {
                let names = ["video-shotcraft", "remocn", "mg-styles-15", "multiplane", "xlsx", "docx", "pdf"]
                let receipt: JSON = .object(["type":.string("skills"), "success":.bool(true),
                    "skills":.array(names.map { .object(["name":.string($0), "description":.string("技能示例")]) }),
                    "total":.number(Double(names.count)), "truncated":.bool(false)])
                store.transcript.items = [.init(id:"skill-user",kind:.user,text:"列出技能")]
                let toolResult: JSON = .object(["role":.string("toolResult"), "toolCallId":.string("list-fixture"), "toolName":.string("skills_list"),
                    "content":.array([.object(["type":.string("text"),"text":.string(receipt.pretty)])])])
                for wire in PiTranscript.history(toolResult, ordinal: 1) { store.transcript.apply(wire) }
                chat.update(store: store, preferences: prefs, dark: false, reducedMotion: true, transcriptMode: "thinking", bottomInset: 0, dockTopInset: 0)
                try await wait(modeName + " initial skills") {
                    (try await web.evaluateJavaScript("document.querySelectorAll('.skill-result-row').length===5 && document.querySelector('.skill-result-card header').textContent.includes('你的技能') && [...document.querySelectorAll('.skill-result-art [data-icon-subject]')].map(x=>x.dataset.iconSubject).join(',')==='film,layers,spark,camera,table' && getComputedStyle(document.querySelector('.skill-result-art .catalog-icon-wash')).fill!=='none'")) as? Bool == true
                }
                try await picture(web, modeName + "-skills-list")
                _ = try await web.evaluateJavaScript("document.querySelector('.skill-result-card footer button').click();true")
                try await wait(modeName + " expanded skills") {
                    (try await web.evaluateJavaScript("document.querySelectorAll('.skill-result-row').length===7")) as? Bool == true
                }
                _ = try await web.evaluateJavaScript("document.querySelector('.skill-try').click();true")
                try await wait(modeName + " skill action remains a draft") {
                    store.draft.hasPrefix("请使用「video-shotcraft」技能：") && !store.isRunning
                }
                print("PASS Pi typed skills receipt replay, 5-row card, expansion and Try draft in " + modeName)
            }
            try require(report["overflow"] as? Bool == false && (report["errors"] as? [String])?.isEmpty == true, "Renderer failed")
        }
    }
}

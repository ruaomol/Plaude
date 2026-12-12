import AppKit
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class CallRecordSurfaceBridge: NSObject, WKScriptMessageHandler {
    var messages: [[String: Any]] = []
    weak var resource: ChatTranscriptSurface.Coordinator?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        messages.append(body)
        // File preview is an AppStore read-only action against the actual
        // temporary file table. Copy RPCs are recorded without touching the
        // user's clipboard; no answer, submission or model action is forwarded.
        if ["ready", "file"].contains(body["action"] as? String ?? "") {
            resource?.userContentController(controller, didReceive: message)
        }
    }
}

/// Actual production Bot WebKit + native archive projection. All state lives
/// in disposable defaults/workspace; no microphone, audio, model or live home.
@main struct BotCallRecordSurfaceChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default
        let out = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Artifacts/bot-ui-20261115/call-record")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let folder = fm.temporaryDirectory.appendingPathComponent("plaude-call-record-surface-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let suite = "plaude.bot-call-surface." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let liveDefaults = UserDefaults(suiteName: suite + ".live")!
        defer { defaults.removePersistentDomain(forName: suite); liveDefaults.removePersistentDomain(forName: suite + ".live") }
        defaults.set(true, forKey: "independentRuntimeV1")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"))
        defer { store.shutdown() }
        let owner = store.profile, canonical = "fixture-call-record-session", botID = "fixture-record-bot", lifetime = UUID().uuidString
        let target = BotVoiceTarget.coworker(id: botID, session: canonical)
        let file = folder.appendingPathComponent("结论.md")
        try Data("# 结论\n\n这是一份隔离探针创建的真实文件。\n".utf8).write(to: file)
        let smallUser = "voice-small-user", workUser = "voice-work-user"
        let items: [TranscriptItem] = [
            .init(id: "typed-user", kind: .user, text: "先看看这次的结果。"),
            .init(id: "typed-answer", kind: .assistant, text: "好，结果会留在这里。"),
            .init(id: smallUser, kind: .user, text: "你好，今天怎么样？"),
            .init(id: "voice-small-answer", kind: .assistant, text: "我在，一起做点什么？"),
            .init(id: workUser, kind: .user, text: "把结论整理成一份文档。"),
            .init(id: "voice-write", kind: .tool, title: "write_file", status: "completed", input: .object(["path": .string(file.path)])),
            .init(id: "voice-work-answer", kind: .assistant, text: "结论已整理好。")
        ]
        let start = Date(timeIntervalSince1970: 1500), archive = BotCallArchive(defaults: defaults)
        archive.begin(owner: owner, lifetime: lifetime, target: target, revision: "fixture-r1", name: "研究搭档", at: start)
        for id in [smallUser, workUser] { archive.admit(owner: owner, lifetime: lifetime, target: target, userID: id, items: items) }
        archive.sync(owner: owner, session: canonical, items: items, speaker: botID, speakerName: "研究搭档", decision: false)
        archive.end(owner: owner, lifetime: lifetime, at: start.addingTimeInterval(52)); archive.flush()
        store.botTransport = { _ in .object(["bots": .array([.object(["id": .string(botID), "name": .string("研究搭档"), "role": .string("隔离验收"), "sessionID": .string(canonical), "workspace": .string(folder.path), "revision": .string("fixture-r1")])]), "rooms": .array([]), "tasks": .array([]), "activity": .array([])]) }
        store.isConnected = true; store.mode = .bot; store.sessionID = canonical; store.sessionTitle = "研究搭档"
        store.workspace = folder.path; store.page = .conversation; store.transcript.items = items; store.draft = "保留的文字草稿"
        await store.refreshBotTeam()
        let prefs = InterfacePreferences(defaults: defaults); prefs.desktopClawdEnabled = false
        let resource = ChatTranscriptSurface.Coordinator(store: store, botSurface: true), bridge = CallRecordSurfaceBridge()
        bridge.resource = resource
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(resource, forURLScheme: "plaude-chat"); config.userContentController.add(bridge, name: "chat")
        let capture = #"(()=>{let original;Object.defineProperty(window,'plaudeUpdate',{configurable:true,set(fn){original=fn;},get(){return snapshot=>{window.fixtureNativeSnapshot=snapshot;return original?.(snapshot);};}});window.fixtureErrors=[];addEventListener('error',e=>fixtureErrors.push(e.message));addEventListener('unhandledrejection',e=>fixtureErrors.push(String(e.reason)));})()"#
        config.userContentController.addUserScript(.init(source: capture, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: config); resource.surfaceView = web; web.navigationDelegate = resource
        web.setValue(false, forKey: "drawsBackground")
        let window = NSWindow(contentRect: .init(x: 30, y: 40, width: 850, height: 720), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = web; window.orderFront(nil)
        defer { window.orderOut(nil); web.stopLoading(); web.configuration.userContentController.removeScriptMessageHandler(forName: "chat"); resource.invalidate() }
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw RPCError(message) } }
        func wait(_ message: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<260 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
            let state = try? await web.evaluateJavaScript("({text:document.body?.innerText,errors:window.fixtureErrors})")
            throw RPCError("Timed out: " + message + " " + String(describing: state))
        }
        func update(dark: Bool = false, reduced: Bool = true) {
            resource.update(store: store, preferences: prefs, dark: dark, reducedMotion: reduced, transcriptMode: "normal", bottomInset: 0, dockTopInset: 0)
        }
        func apply(_ snapshot: [String: Any]) async throws {
            // Thumbnail metadata can publish a newer native version while a
            // screenshot is awaited. Visual variants start from that current
            // version; they must not replay the captured, retired envelope.
            _ = try await web.callAsyncJavaScript("window.plaudeUpdate({...snapshot,projectionVersion:window.fixtureNativeSnapshot.projectionVersion});return true", arguments: ["snapshot": snapshot], in: nil, contentWorld: .page)
        }
        func picture(_ name: String, dark: Bool = false) async throws {
            _ = try await web.callAsyncJavaScript("await document.fonts.ready;await new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));return true", arguments: [:], in: nil, contentWorld: .page)
            try await Task.sleep(for: .milliseconds(250))
            let image = try await web.takeSnapshot(configuration: nil)
            // ChatTranscriptSurface is transparent in production, over
            // BotWorkspaceView's Theme.canvas. Include that same native canvas
            // in evidence instead of displaying a transparent PNG as black.
            let hex = dark ? 0x151515 : 0xfcfcfb
            let opaque = NSImage(size: image.size)
            opaque.lockFocus()
            NSColor(srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1).setFill()
            NSRect(origin: .zero, size: image.size).fill()
            image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
            opaque.unlockFocus()
            guard let tiff = opaque.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) else { throw RPCError("Snapshot encoding failed") }
            try png.write(to: out.appendingPathComponent(name + ".png"))
        }
        update(); web.load(URLRequest(url: resource.surfaceURL))
        try await wait("native completed call record") { (try await web.evaluateJavaScript("document.querySelectorAll('.bot-call-record').length===1")) as? Bool == true }
        let native = try await web.evaluateJavaScript("window.fixtureNativeSnapshot") as! [String: Any]
        let records = native["callRecords"] as! [[String: Any]], hidden = Set(native["suppressedItemIDs"] as! [String])
        try require(records.count == 1 && hidden == [smallUser, "voice-small-answer", workUser], "Native call grouping hid work or exposed conversational bubbles")
        let initial = try await web.evaluateJavaScript("(()=>{const c=document.querySelector('.bot-call-record'),r=c.getBoundingClientRect();window.fixtureCard=c;return {width:r.width,height:r.height,cardBackground:getComputedStyle(c.closest('.grok-call-ui')).getPropertyValue('--sand-bg-quaternary'),transcript:document.querySelectorAll('.bot-call-record [data-speaker]').length,duration:c.innerText.includes('0:52'),smallUser:!!document.querySelector('[data-message-id=voice-small-user]'),smallAnswer:!!document.querySelector('[data-message-id=voice-small-answer]'),workUser:!!document.querySelector('[data-message-id=voice-work-user]'),workAnswer:!!document.querySelector('[data-message-id=voice-work-answer]'),output:document.querySelectorAll('[data-bot-lane=\"reply:voice-work-user\"] .bot-output').length,island:!!document.querySelector('[data-voice-call-popover],[data-voice-call-controls]'),overflow:document.documentElement.scrollWidth>innerWidth+1}})()") as! [String: Any]
        try require(initial["transcript"] as? Int == 0 && initial["duration"] as? Bool == true, "Call record did not start compact/lazy with true duration")
        try require(initial["smallUser"] as? Bool == false && initial["smallAnswer"] as? Bool == false && initial["workUser"] as? Bool == false && initial["workAnswer"] as? Bool == true && initial["output"] as? Int == 1, "Smalltalk became normal bubbles or work result/file lost its native turn")
        try require(initial["island"] as? Bool == false && initial["overflow"] as? Bool == false && (initial["height"] as? Double ?? 1000) <= 65, "Transcript duplicated the live call surface or compact layout overflowed")
        try await picture("collapsed")
        _ = try await web.evaluateJavaScript("document.querySelector('.bot-call-record [data-voice-call-toggle]').click();true")
        try await wait("expanded exact transcript") { (try await web.evaluateJavaScript("document.querySelectorAll('.bot-call-record[data-open=true] [data-speaker]').length===4")) as? Bool == true }
        let expanded = try await web.evaluateJavaScript("({lines:[...document.querySelectorAll('.bot-call-record [data-speaker]>div')].map(e=>e.textContent),roles:[...document.querySelectorAll('.bot-call-record [data-speaker]')].map(e=>e.dataset.speaker),same:window.fixtureCard===document.querySelector('.bot-call-record')})") as! [String: Any]
        try require(expanded["lines"] as? [String] == [items[2].text, items[3].text, items[4].text, items[6].text] && expanded["roles"] as? [String] == ["user", "assistant", "user", "assistant"] && expanded["same"] as? Bool == true, "Disclosure changed native lines, order or document node")
        try await picture("expanded")
        let geometry = try await web.evaluateJavaScript("(()=>{const actor=document.querySelector('.bot-live-actor').getBoundingClientRect(),slot=document.querySelector('[data-bot-lane=\"reply:voice-work-user\"] .bot-actor-slot').getBoundingClientRect(),user=document.querySelector('.bot-call-record [data-speaker=user]').getBoundingClientRect(),assistant=document.querySelector('.bot-call-record [data-speaker=assistant]').getBoundingClientRect();return {actorDelta:Math.abs(actor.y-slot.y),userRight:user.right,assistantRight:assistant.right,glyphFont:getComputedStyle(document.querySelector('.bot-call-record .grok-glyph')).fontFamily}})()") as! [String: Any]
        try require((geometry["actorDelta"] as? Double ?? 1000) < 2 && (geometry["userRight"] as? Double ?? 0) > (geometry["assistantRight"] as? Double ?? 1000), "Expanded call record displaced the work avatar or lost right-aligned user bubbles")
        _ = try await web.evaluateJavaScript("document.querySelector('.bot-call-record [data-voice-call-toggle]').click();document.querySelector('[data-bot-lane=\"reply:voice-work-user\"] button[aria-label=\"复制回复\"]').click();true")
        try await wait("native copy owner") { bridge.messages.contains { $0["action"] as? String == "copyResponse" && $0["value"] as? String == workUser && $0["sessionID"] as? String == canonical } }
        _ = try await web.evaluateJavaScript("document.querySelector('[data-bot-lane=\"reply:voice-work-user\"] .bot-output').click();true")
        try await wait("actual native file table") { store.previewFile?.url.standardizedFileURL == file.standardizedFileURL }
        store.previewFile = nil
        _ = try await web.evaluateJavaScript("document.querySelector('[data-bot-lane=\"reply:voice-work-user\"] .bot-work-record>summary').click();true")
        try await wait("original work tool remains in process disclosure") { (try await web.evaluateJavaScript("document.querySelector('[data-bot-lane=\"reply:voice-work-user\"] [data-work-id=voice-write]')?.dataset.workKind==='tool'")) as? Bool == true }
        _ = try await web.evaluateJavaScript("document.querySelector('[data-bot-lane=\"reply:voice-work-user\"] .bot-work-record>summary').click();true")
        // The active record projection has no chat card or duplicated captions;
        // microphone and island controls remain outside this renderer.
        let liveArchive = BotCallArchive(defaults: liveDefaults), liveLifetime = UUID().uuidString
        liveArchive.begin(owner: owner, lifetime: liveLifetime, target: target, revision: "fixture-r1", name: "研究搭档", at: start)
        for id in [smallUser, workUser] { liveArchive.admit(owner: owner, lifetime: liveLifetime, target: target, userID: id, items: items) }
        let live = liveArchive.projection(owner: owner, targetKey: target.key, items: items, speaker: botID, name: "研究搭档")
        var active = native; active["callRecords"] = live.records; active["suppressedItemIDs"] = live.suppressed
        try await apply(active)
        try await wait("active call absent from chat") { (try await web.evaluateJavaScript("document.querySelectorAll('.bot-call-record,[data-voice-call-popover],[data-voice-call-controls]').length===0 && !document.querySelector('[data-message-id=voice-small-user]') && !!document.querySelector('[data-message-id=voice-work-answer]')")) as? Bool == true }
        try await apply(native)
        try await wait("ended record returns once") { (try await web.evaluateJavaScript("document.querySelectorAll('.bot-call-record').length===1")) as? Bool == true }
        // Real pending question/error makes its original voice request fail open.
        let questionID = "voice-pending-question"
        store.transcript.items.append(.init(
            id: questionID, kind: .tool, title: "clarify", status: "in_progress",
            input: .object(["questions": .array([.object([
                "question": .string("选择导出格式？"),
                "choices": .array([.string("DOCX"), .string("PDF")])
            ])])])
        ))
        let request = UserQuestionRequest(rpcID: .string("fixture-original-question-rpc"), params: .object(["mode": .string("form"), "sessionId": .string(canonical), "message": .string("选择导出格式？"), "requestedSchema": .object(["properties": .object(["answer": .object(["type": .string("string"), "enum": .array([.string("DOCX"), .string("PDF")])])])])]))!
        store.questions = [.init(request: request, itemID: questionID)]
        store.transcript.items.append(.init(id: "voice-error", kind: .notice, text: "导出失败，请重试。"))
        update()
        try await wait("question and error context protected") { (try await web.evaluateJavaScript("!!document.querySelector('[data-message-id=voice-work-user]') && document.body.innerText.includes('导出失败，请重试。') && window.fixtureNativeSnapshot.questions?.[0]?.itemID==='voice-pending-question'")) as? Bool == true }
        try require(!store.questions.isEmpty && store.draft == "保留的文字草稿", "Call record UI consumed a pending request or overwrote main draft")
        store.questions = []; store.transcript.items = items
        update(dark: true)
        window.setContentSize(.init(width: 390, height: 620))
        try await wait("dark narrow record after native snapshot commit") { (try await web.evaluateJavaScript("innerWidth===390 && document.documentElement.dataset.mode==='dark' && window.fixtureNativeSnapshot.dark===true && document.querySelectorAll('.bot-call-record').length===1 && !document.querySelector('[data-message-id=voice-error]') && !document.querySelector('[data-message-id=voice-work-user]') && document.documentElement.scrollWidth<=innerWidth+1")) as? Bool == true }
        let dark = try await web.evaluateJavaScript("({mode:document.documentElement.dataset.mode,cardBackground:getComputedStyle(document.querySelector('.grok-call-ui')).getPropertyValue('--sand-bg-quaternary'),width:innerWidth,overflow:document.documentElement.scrollWidth>innerWidth+1})") as! [String: Any]
        try require(dark["cardBackground"] as? String != initial["cardBackground"] as? String, "Dark mode retained light call card tokens")
        _ = try await web.evaluateJavaScript("document.querySelector('.bot-call-record [data-voice-call-toggle]').click();true")
        try await wait("dark narrow expanded transcript") { (try await web.evaluateJavaScript("document.querySelectorAll('.bot-call-record [data-speaker]').length===4")) as? Bool == true }
        try await picture("dark-narrow", dark: true)

        let identical = "请把结论整理成一份文档。"
        var dispatched = TranscriptItem(id: "automatic-dispatch", kind: .user, text: identical)
        dispatched.botOperationalOrigin = .voiceWork
        store.transcript.items.append(dispatched)
        store.transcript.items.append(.init(id: "identical-human", kind: .user, text: identical))
        var operationalBubbles: [[String: Any]] = []
        for darkMode in [false, true] {
            update(dark: darkMode)
            let mode = darkMode ? "dark" : "light"
            try await wait("system and human bubbles in " + mode) {
                (try await web.evaluateJavaScript("document.documentElement.dataset.mode==='\(mode)' && !!document.querySelector('[data-message-id=automatic-dispatch] .operational-message-bubble') && !!document.querySelector('[data-message-id=identical-human] .bot-human-message')")) as? Bool == true
            }
            let sample = try await web.evaluateJavaScript(#"""
            (()=>{
              const row=document.querySelector('[data-message-id=automatic-dispatch]'),bubble=row.querySelector('.operational-message-bubble'),human=document.querySelector('[data-message-id=identical-human] .bot-human-message');
              const neutral=document.createElement('span');neutral.style.background='var(--cds-bg-neutral-hover)';row.append(neutral);
              const paragraph=bubble.querySelector('p'),text=paragraph?.textContent,style=getComputedStyle(bubble),bg=style.backgroundColor;
              const context=document.createElement('canvas').getContext('2d');
              const paint=value=>{context.fillStyle=value;context.fillRect(0,0,1,1);return [...context.getImageData(0,0,1,1).data.slice(0,3)];};
              const luminance=rgb=>rgb.map(value=>value/255).map(value=>value<=.04045?value/12.92:((value+.055)/1.055)**2.4).reduce((value,channel,index)=>value+channel*[.2126,.7152,.0722][index],0);
              const base=paint(style.getPropertyValue('--cds-surface-1')),pb=paint(bg),ink=paint(getComputedStyle(paragraph||bubble).color);
              const p=luminance(pb),i=luminance(ink),contrast=(Math.max(p,i)+.05)/(Math.min(p,i)+.05);
              const c={mode:document.documentElement.dataset.mode,source:row.dataset.botOperationalOrigin,label:row.getAttribute('aria-label'),sameText:!!text&&text===human.querySelector('p')?.textContent,systemPaint:bg,compositeColor:pb,canvasColor:base,contrast,neutralPaint:getComputedStyle(neutral).backgroundColor,humanPaint:getComputedStyle(human).backgroundColor,systemControls:row.querySelectorAll('button').length,overflow:document.documentElement.scrollWidth>innerWidth+1};neutral.remove();return c;
            })()
            """#) as! [String: Any]
            try require(sample["source"] as? String == "voice_work" && sample["label"] as? String == "系统" && sample["sameText"] as? Bool == true, "Identical typed and dispatched messages lost their native source or text")
            try require(sample["systemPaint"] as? String == sample["neutralPaint"] as? String && sample["systemPaint"] as? String != sample["humanPaint"] as? String,
                        "System bubble followed the human accent instead of the neutral theme")
            try require(sample["compositeColor"] as? [Int] != sample["canvasColor"] as? [Int] && (sample["contrast"] as? Double ?? 0) >= 4.5,
                        "Gray bubble is indistinguishable from the canvas or has low text contrast")
            try require(sample["systemControls"] as? Int == 0 && sample["overflow"] as? Bool == false, "System bubble showed user controls or overflowed the narrow transcript")
            operationalBubbles.append(sample)
        }
        let errors = try await web.evaluateJavaScript("window.fixtureErrors") as! [String]
        try require(errors.isEmpty, "Production Bot renderer raised errors: \(errors)")
        let evidence: [String: Any] = ["nativeArchiveProjection": true, "actualWebKit": true, "initial": initial, "expanded": expanded, "expandedGeometry": geometry, "activeHasNoChatCallCard": true, "nativeFilePreview": true, "workToolInOriginalProcess": true, "copyResponseOwner": workUser, "pendingQuestionContextPreserved": true, "nativeErrorVisible": true, "draftPreserved": true, "darkNarrow": dark, "darkNarrowNoOverflow": true, "operationalBubbles": operationalBubbles, "screenshotCanvas": "Native Theme.canvas behind transparent WebKit", "javascriptErrors": errors, "modelRequests": 0, "microphoneOpened": false, "clipboardChanged": false, "liveRuntimeChanged": false]
        try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("verification.json"))
        print("PASS: actual Bot WebKit call receipt, anchored work and user draft; identical system/human messages keep distinct paint in light/dark narrow themes; no model/audio/live home")
    }
}

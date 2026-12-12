import AppKit
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class BotRendererBridge: NSObject, WKScriptMessageHandler {
    var messages: [[String: Any]] = []
    var forward: ((WKUserContentController, WKScriptMessage) -> Void)?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        messages.append(body)
        // Read-only presentation effects only. No clipboard/model/filesystem.
        if ["ready", "rendered", "viewportPosition", "openBotConversation"].contains(body["action"] as? String ?? "") { forward?(controller, message) }
    }
}

/// Actual production WK documents + AppStore/native action validation. All
/// identities/defaults/roster are disposable; no microphone or model request.
@main struct BotConversationMotionChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; app.run()
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default, suite = "bot-renderer-owner-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!, folder = fm.temporaryDirectory.appendingPathComponent(suite)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: folder) }
        let out = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Artifacts/bot-conversation-motion-20261116")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        defaults.set(true, forKey: "independentRuntimeV1"); defaults.set("fixture-owner", forKey: "piProfile")
        let archive = BotCallArchive(defaults: defaults), lifetime = UUID().uuidString
        let baseline = [TranscriptItem(id: "human", kind: .user, text: "Question"), TranscriptItem(id: "answer", kind: .assistant, text: "Native safe **reply** with $x^2$.\n\nSecond paragraph.")]
        archive.begin(owner: "fixture-owner", lifetime: lifetime, target: .coworker(id: "a", session: "canonical-a"), revision: "r1", name: "A", timeline: baseline.map(\.id), canonicalItems: baseline)
        archive.syncVoice(owner: "fixture-owner", lifetime: lifetime, items: [.init(id: "voice-separate-user", kind: .user, text: "Foreground speech")], speaker: "a", name: "A")
        archive.end(owner: "fixture-owner", lifetime: lifetime)
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("sessions.json"))
        store.profile = "fixture-owner"
        defer { store.shutdown() }
        var roomRevision = "room-r1"
        store.botTransport = { _ in .object([
            "bots": .array(["a", "b"].map { id in .object(["id": .string(id), "name": .string(id.uppercased()), "role": .string("Fixture"), "sessionID": .string("canonical-" + id), "workspace": .string(folder.path), "revision": .string("r1")]) }),
            "rooms": .array([.object(["id": .string("fixture-room"), "name": .string("Room"), "memberIDs": .array([.string("a"), .string("b")]), "leadID": .string("a"), "revision": .string(roomRevision)])]),
            "roomLogs": .object(["fixture-room": .object(["events": .array([.object(["event_id": .string("room-line"), "kind": .string("message.member"), "payload": .object(["member_id": .string("a"), "text": .string("Actual room reply")])])])])]),
            "roomStates": .object([:]), "tasks": .array([]), "activity": .array([]), "links": .array([])]) }
        store.isConnected = true; store.mode = .bot; await store.refreshBotTeam()
        store.sessionID = "canonical-a"; store.workspace = folder.path; store.page = .conversation; store.draft = "Keep composer"
        store.transcript.items = [.init(id: "human", kind: .user, text: "Question"), .init(id: "answer", kind: .assistant, text: "Native safe **reply** with $x^2$.\n\nSecond paragraph.")]
        let prefs = InterfacePreferences(defaults: defaults); prefs.desktopClawdEnabled = false
        let chat = ChatTranscriptSurface.Coordinator(store: store, botSurface: true), bridge = BotRendererBridge()
        bridge.forward = { chat.userContentController($0, didReceive: $1) }
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent(); config.setURLSchemeHandler(chat, forURLScheme: "plaude-chat"); config.userContentController.add(bridge, name: "chat")
        let capture = #"(()=>{let update;Object.defineProperty(window,'plaudeUpdate',{configurable:true,set(fn){update=fn},get(){return s=>{window.fixtureSnapshot=s;return update?.(s)}}});window.fixtureErrors=[];addEventListener('error',e=>fixtureErrors.push(e.message));addEventListener('unhandledrejection',e=>fixtureErrors.push(String(e.reason)));const timeout=window.setTimeout;window.fixtureTimers=[];window.setTimeout=(fn,ms,...rest)=>{if(ms===160)fixtureTimers.push(fn);return timeout(fn,ms,...rest)};})()"#
        config.userContentController.addUserScript(.init(source: capture, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: config); chat.surfaceView = web; web.navigationDelegate = chat
        let window = NSWindow(contentRect: .init(x: 30, y: 40, width: 780, height: 620), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = web; window.orderFront(nil)
        defer { window.orderOut(nil); chat.invalidate(); web.stopLoading(); config.userContentController.removeScriptMessageHandler(forName: "chat") }
        func require(_ value: Bool, _ why: String) throws { if !value { throw RPCError(why) } }
        func wait(_ why: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<240 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
            let diagnostic=try? await web.evaluateJavaScript("({text:document.body.innerText,files:fixtureSnapshot.files,lanes:[...document.querySelectorAll('[data-bot-lane]')].map(e=>e.dataset.botLane),outputs:document.querySelectorAll('.bot-output').length,errors:fixtureErrors})")
            throw RPCError("Timed out: " + why + " " + String(describing:diagnostic))
        }
        func picture(_ view: WKWebView, _ name: String) async throws {
            _ = try await view.callAsyncJavaScript("await document.fonts.ready;await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));return true", arguments: [:], in: nil, contentWorld: .page)
            let image = try await view.takeSnapshot(configuration: nil), opaque = NSImage(size: image.size)
            opaque.lockFocus(); NSColor(srgbRed: 252.0/255, green: 252.0/255, blue: 251.0/255, alpha: 1).setFill(); NSRect(origin: .zero, size: image.size).fill()
            image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1); opaque.unlockFocus()
            guard let tiff = opaque.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) else { throw RPCError("Cannot encode renderer snapshot") }
            try png.write(to: out.appendingPathComponent(name + ".png"))
        }
        chat.update(store: store, preferences: prefs, dark: false, reducedMotion: false, transcriptMode: "normal", bottomInset: 0, dockTopInset: 0)
        web.load(URLRequest(url: chat.surfaceURL))
        try await wait("original message geometry") { (try await web.evaluateJavaScript("document.querySelectorAll('.sand-message[data-role=assistant]').length===1 && document.querySelectorAll('.sand-message[data-role=user]').length===1")) as? Bool == true }
        let geometry = try await web.evaluateJavaScript("({legacy:document.querySelectorAll('.bot-prose-bubble,.bot-human-bubble').length,prose:document.querySelectorAll('.sand-message[data-role=assistant] .standard-markdown').length,buttons:document.querySelectorAll('.bot-message-actions .sand-kit-icon-button').length,semantic:document.querySelector('.sand-message[data-role=assistant]').getAttribute('role'),overflow:document.documentElement.scrollWidth>innerWidth+1})") as! [String: Any]
        try require(geometry["legacy"] as? Int == 0 && geometry["prose"] as? Int == 1 && geometry["semantic"] as? String == "article" && (geometry["buttons"] as? Int ?? 0) >= 4 && geometry["overflow"] as? Bool == false, "Original geometry duplicated a bubble, parser, or lost actions/semantics")
        try await picture(web, "original-direct-messages")
        func update() { chat.update(store:store,preferences:prefs,dark:false,reducedMotion:false,transcriptMode:"normal",bottomInset:0,dockTopInset:0) }
        _ = try await web.evaluateJavaScript("window.sameActor=document.querySelector('.bot-live-actor svg');window.oldMessage=document.querySelector('[data-message-id=answer]');true")
        let restored = try await web.evaluateJavaScript("document.querySelectorAll('.bot-thread [style*=transform]').length")
        let lateFile=folder.appendingPathComponent("late-result.md"); try Data("Actual late result".utf8).write(to:lateFile)
        store.transcript.items.append(.init(id:"late-tool",kind:.tool,title:"write_file",status:"completed",input:.object(["path":.string(lateFile.path)])))
        store.transcript.items.append(.init(id:"late-result",kind:.assistant,text:"Late canonical work result")); update()
        try await wait("late native file keeps one original owner") { (try await web.evaluateJavaScript("document.querySelectorAll('.bot-output').length===1&&!!document.querySelector('[data-message-id=late-result]')")) as? Bool == true }
        _ = try await web.evaluateJavaScript("document.querySelector('[data-bot-lane=\"reply:human:late-tool\"] [aria-label=复制回复]').click();true")
        try await Task.sleep(for:.milliseconds(30))
        try require(bridge.messages.contains { $0["action"] as? String == "copyResponse" && $0["value"] as? String == "human" }, "Receipt split changed the real copy/file owner")
        store.transcript.user("A newly sent message"); let sent = store.transcript.items.last!.id
        store.isRunning = true; update()
        try await wait("new user bubble") { (try await web.evaluateJavaScript("document.querySelectorAll('.bot-human-lane').length===2")) as? Bool == true }
        try require((try await web.evaluateJavaScript("(()=>{const c=document.querySelector('.bot-call-lane'),u=[...document.querySelectorAll('.bot-human-lane')].at(-1);return !!c&&!!(c.compareDocumentPosition(u)&Node.DOCUMENT_POSITION_FOLLOWING)})()")) as? Bool == true,"An actual ended foreground call followed a later canonical message")
        let arrival = try await web.evaluateJavaScript("(()=>{const e=[...document.querySelectorAll('.bot-human-lane')].at(-1),s=getComputedStyle(e);return {transform:s.transform,opacity:Number(s.opacity),text:e.textContent,css:s.animationName}})()") as! [String:Any]
        try require((arrival["text"] as? String)?.contains("A newly sent message") == true && arrival["css"] as? String == "none", "New text waited for animation or legacy CSS entrance remained")
        store.transcript.items.append(.init(id:"streamed",kind:.assistant,text:"First visible words")); update()
        try await wait("first streamed body without waiting") { (try await web.evaluateJavaScript("document.querySelector('[data-message-id=streamed]')?.textContent.includes('First visible')")) as? Bool == true }
        var frames:[[String:Any]]=[]
        for _ in 0..<7 {
            let frame = try await web.evaluateJavaScript("(()=>{const e=document.querySelector('.bot-live-actor'),slot=document.querySelector('.bot-reply-lane.is-live .bot-actor-slot'),u=[...document.querySelectorAll('.bot-human-lane')].at(-1);return {actor:e.getBoundingClientRect().top,slot:slot.getBoundingClientRect().top,sameSVG:e.querySelector('svg')===sameActor,userTransform:getComputedStyle(u).transform}})()") as! [String:Any]
            frames.append(frame); try await Task.sleep(for:.milliseconds(25))
        }
        store.transcript.items[store.transcript.items.count-1].text += " immediately streamed"; update()
        // Retarget during the prior flight and retain one figure.
        store.transcript.user("Interrupting next turn"); store.transcript.items.append(.init(id:"next-answer",kind:.assistant,text:"The next answer")); update()
        try await wait("same actor reaches newest reply") {
            (try await web.evaluateJavaScript("(()=>{const a=document.querySelector('.bot-live-actor'),s=[...document.querySelectorAll('.bot-actor-slot')].at(-1);return a.querySelector('svg')===sameActor&&Math.abs(a.getBoundingClientRect().top-s.getBoundingClientRect().top)<1})()")) as? Bool == true
        }
        store.isRunning=false; update(); try await Task.sleep(for:.milliseconds(250))
        let end=try await web.evaluateJavaScript("({users:document.querySelectorAll('.bot-human-lane').length,actors:document.querySelectorAll('.bot-live-actor svg').length,legacy:document.querySelectorAll('.bot-prose-bubble').length,first:!!document.querySelector('[data-message-id=streamed]'),errors:fixtureErrors})") as! [String:Any]
        try require(end["actors"] as? Int == 1 && end["legacy"] as? Int == 0 && end["first"] as? Bool == true && (end["errors"] as? [String])?.isEmpty == true,"Animated handoff duplicated a figure or remounted the safe renderer")
        try require((try await web.evaluateJavaScript("(()=>{const c=document.querySelector('.bot-call-lane'),u=[...document.querySelectorAll('.bot-human-lane')].at(-1);return !!c&&!!(c.compareDocumentPosition(u)&Node.DOCUMENT_POSITION_FOLLOWING)})()")) as? Bool == true,"The ended receipt chased the newest typed message")
        let image = try await web.takeSnapshot(configuration: nil)
        try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("call-before-typed-messages.png"))
        chat.update(store:store,preferences:prefs,dark:false,reducedMotion:true,transcriptMode:"normal",bottomInset:0,dockTopInset:0)
        try await wait("reduced projection") { (try await web.evaluateJavaScript("document.documentElement.dataset.reducedMotion==='true'")) as? Bool == true }
        let report:[String:Any] = ["passed":true,"arrival":arrival,"frames":frames,"final":end,"restored":restored ?? NSNull(),"userID":sent,"textImmediate":true,"retargetedSameSVG":true,"endedForegroundCallStaysBeforeLaterMessages":true,"lateFileAndCopyKeepOneNativeOwner":true,"reduced":true,"models":0]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("verification.json"))
        print("PASS: actual WK new-message springs, immediate streaming, interrupted same-SVG handoff, no legacy CSS and reduced motion")
    }
}

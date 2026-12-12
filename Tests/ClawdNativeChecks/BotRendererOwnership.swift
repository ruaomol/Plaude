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
@main struct BotRendererOwnershipChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; app.run()
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default, suite = "bot-renderer-owner-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!, folder = fm.temporaryDirectory.appendingPathComponent(suite)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: folder) }
        let out = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Artifacts/bot-renderer-ownership-20261115")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        defaults.set(true, forKey: "independentRuntimeV1"); defaults.set("fixture-owner", forKey: "piProfile")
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
        store.sessionID = "canonical-a"; store.page = .conversation; store.draft = "Keep composer"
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
            throw RPCError("Timed out: " + why)
        }
        func picture(_ view: WKWebView, _ name: String) async throws {
            _ = try await view.callAsyncJavaScript("await document.fonts.ready;await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));return true", arguments: [:], in: nil, contentWorld: .page)
            let image = try await view.takeSnapshot(configuration: nil), opaque = NSImage(size: image.size)
            opaque.lockFocus(); NSColor(srgbRed: 252.0/255, green: 252.0/255, blue: 251.0/255, alpha: 1).setFill(); NSRect(origin: .zero, size: image.size).fill()
            image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1); opaque.unlockFocus()
            guard let tiff = opaque.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) else { throw RPCError("Cannot encode renderer snapshot") }
            try png.write(to: out.appendingPathComponent(name + ".png"))
        }
        chat.update(store: store, preferences: prefs, dark: false, reducedMotion: true, transcriptMode: "normal", bottomInset: 0, dockTopInset: 0)
        web.load(URLRequest(url: chat.surfaceURL))
        try await wait("original message geometry") { (try await web.evaluateJavaScript("document.querySelectorAll('.sand-message[data-role=assistant]').length===1 && document.querySelectorAll('.sand-message[data-role=user]').length===1")) as? Bool == true }
        let geometry = try await web.evaluateJavaScript("({legacy:document.querySelectorAll('.bot-prose-bubble,.bot-human-bubble').length,prose:document.querySelectorAll('.sand-message[data-role=assistant] .standard-markdown').length,buttons:document.querySelectorAll('.bot-message-actions .sand-kit-icon-button').length,semantic:document.querySelector('.sand-message[data-role=assistant]').getAttribute('role'),overflow:document.documentElement.scrollWidth>innerWidth+1})") as! [String: Any]
        try require(geometry["legacy"] as? Int == 0 && geometry["prose"] as? Int == 1 && geometry["semantic"] as? String == "article" && (geometry["buttons"] as? Int ?? 0) >= 4 && geometry["overflow"] as? Bool == false, "Original geometry duplicated a bubble, parser, or lost actions/semantics")
        try await picture(web, "original-direct-messages")
        // Capture actual React control and actual delayed scroll closure, then
        // return to the same canonical string through a different visit.
        let before = bridge.messages.count
        let initialToken = try await web.evaluateJavaScript("window.fixtureSnapshot.renderToken") as! String
        _ = try await web.evaluateJavaScript("(()=>{const button=document.querySelector('[aria-label=复制回复]'),key=Object.keys(button).find(k=>k.startsWith('__reactProps'));window.oldControl=button[key].onClick;document.querySelector('.bot-thread').dispatchEvent(new Event('scroll',{bubbles:true}));window.oldTimer=fixtureTimers.at(-1);window.actualSnapshot=fixtureSnapshot;const original=structuredClone(fixtureSnapshot);window.plaudeUpdate({...original,sessionID:'canonical-b',renderToken:'visit-b',partialItems:false});window.plaudeUpdate({...original,renderToken:'visit-a-again',partialItems:false});oldControl();oldTimer();return true})()")
        try await Task.sleep(for: .milliseconds(220))
        try require(!bridge.messages.dropFirst(before).contains { $0["action"] as? String == "copyResponse" || $0["action"] as? String == "viewportPosition" && $0["renderToken"] as? String == initialToken }, "Retired A→B→A control or timer reached native bridge")
        _ = try await web.evaluateJavaScript("window.plaudeUpdate(window.actualSnapshot);true")
        try await Task.sleep(for: .milliseconds(220))
        // Validate native defenses separately from the JS closure: old packets
        // really reach WKScriptMessageHandler, with one valid control first.
        let packet = #"(({profile,renderToken,sessionID})=>window.webkit.messageHandlers.chat.postMessage({action:'viewportPosition',value:'',profile,renderToken,sessionID,top:17,pinned:false}))(window.actualSnapshot);true"#
        _ = try await web.evaluateJavaScript(packet)
        try await wait("valid captured native owner") { store.transcriptPositions["canonical-a"]?["top"] as? Double == 17 }
        _ = try await web.evaluateJavaScript("for(const patch of[{profile:'foreign'},{renderToken:'old-token'},{sessionID:'canonical-b'}])window.webkit.messageHandlers.chat.postMessage({...window.actualSnapshot,action:'viewportPosition',value:'',top:991,pinned:true,...patch});true")
        try await Task.sleep(for: .milliseconds(100))
        try require(store.transcriptPositions["canonical-a"]?["top"] as? Double == 17 && store.transcriptPositions["canonical-b"] == nil, "Native accepted a foreign profile, retired visit, or another canonical packet")
        // Real room document and native four-part guard. The allowed action is
        // a read-only peek; it cannot submit a task or model request.
        store.openBotRoom("fixture-room"); store.draft = "Keep room draft"
        let room = SidebarWebSurface.Coordinator(store: store, role: "botRoom"), roomBridge = BotRendererBridge(), roomWeb = room.makeWebView()
        room.sidebar = roomWeb; roomBridge.forward = { room.userContentController($0, didReceive: $1) }
        roomWeb.configuration.userContentController.removeScriptMessageHandler(forName: "sidebar"); roomWeb.configuration.userContentController.add(roomBridge, name: "sidebar")
        roomWeb.configuration.userContentController.addUserScript(.init(source: #"(()=>{let f;Object.defineProperty(window,'plaudeSidebarUpdate',{configurable:true,set(v){f=v},get(){return s=>{window.fixtureRoom=s;return f?.(s)}}})})()"#, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let roomWindow = NSWindow(contentRect: .init(x: 60, y: 70, width: 660, height: 540), styleMask: [.titled], backing: .buffered, defer: false); roomWindow.isReleasedWhenClosed = false; roomWindow.contentView = roomWeb; roomWindow.orderFront(nil)
        defer { roomWindow.orderOut(nil); room.invalidate(); roomWeb.stopLoading(); roomWeb.configuration.userContentController.removeScriptMessageHandler(forName: "sidebar") }
        room.update(store: store, dark: false, reduced: true, filter: ""); roomWeb.reload()
        try await wait("real room author") { (try await roomWeb.evaluateJavaScript("!!document.querySelector('.grok-native-author .bot-author') && !!window.fixtureRoom?.renderToken")) as? Bool == true }
        try await picture(roomWeb, "original-room-messages")
        _ = try await roomWeb.evaluateJavaScript("document.querySelector('.grok-native-author .bot-author').click();true")
        try await wait("valid room peek") { store.botPeekID == "a" }
        store.botPeekID = nil
        _ = try await roomWeb.evaluateJavaScript("for(const patch of[{profile:'foreign'},{roomID:'other-room'},{roomRevision:'old-revision'},{renderToken:'retired'}])window.webkit.messageHandlers.sidebar.postMessage({...window.fixtureRoom,action:'openBotConversation',value:'a',...patch});true")
        try await Task.sleep(for: .milliseconds(100)); try require(store.botPeekID == nil, "Room native guard accepted stale profile/room/revision/visit")
        let oldRoom = try await roomWeb.evaluateJavaScript("window.fixtureRoom") as! [String: Any]
        roomRevision = "room-r2"; await store.refreshBotTeam(); room.update(store: store, dark: false, reduced: true, filter: "")
        _ = try await roomWeb.callAsyncJavaScript("window.webkit.messageHandlers.sidebar.postMessage({...old,action:'openBotConversation',value:'a'});return true", arguments: ["old": oldRoom], in: nil, contentWorld: .page)
        try await Task.sleep(for: .milliseconds(100)); try require(store.botPeekID == nil && store.draft == "Keep room draft" && store.botRailPreview(kind: "coworker", id: "a")?["text"] as? String == "Keep composer", "Late old room packet or read-only renderer changed the room/parked composer")
        let errors = try await web.evaluateJavaScript("window.fixtureErrors") as! [String]
        try require(errors.isEmpty, "Renderer raised errors: \(errors)")
        let evidence: [String: Any] = ["actualProductionWebKit": true, "originalGeometry": geometry, "oldControlAndTimerRetiredAcrossABA": true, "nativeProfileCanonicalVisitValidation": true, "nativeRoomProfileIDRevisionVisitValidation": true, "lateRoomRevisionRejected": true, "draftPreserved": true, "javascriptErrors": errors, "modelRequests": 0, "clipboardChanged": false]
        try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("verification.json"))
        print("PASS: actual original Grok messages, one safe renderer, native scoped actions, A→B→A controls/timers, late room revision, no model/clipboard/draft mutation")
    }
}

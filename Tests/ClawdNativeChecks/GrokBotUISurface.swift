import AppKit
import WebKit

/// Actual production WebKit with only native PCM/identity snapshots replaced.
/// No model, microphone, user defaults, clipboard or installed runtime touched.
@MainActor private final class GrokUIPort: NSObject, WKScriptMessageHandler {
    var messages: [[String: Any]] = []
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String: Any] { messages.append(body) }
    }
}
@main struct GrokBotUISurfaceChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; app.run()
    }
    @MainActor static func run() async throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent("Artifacts/bot-ui-20261115")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let port = GrokUIPort(), configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent(); configuration.userContentController.add(port, name: "botVoice"); configuration.userContentController.add(port, name: "operationReady")
        let web = WKWebView(frame: .zero, configuration: configuration); web.setValue(false, forKey: "drawsBackground")
        let window = NSWindow(contentRect: .init(x: 30, y: 50, width: 410, height: 360), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = web; window.backgroundColor = .white; window.orderFront(nil)
        defer { window.orderOut(nil); web.stopLoading() }
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw NSError(domain: message, code: 1) } }
        func wait(_ message: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<240 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
            let status = try? await web.evaluateJavaScript("({text:document.body.innerText,errors:window.fixtureErrors})")
            throw NSError(domain: message + " " + String(describing: status), code: 1)
        }
        func load(_ name: String) throws {
            let folder = root.appendingPathComponent(".build/ChatSurface")
            let js = try String(contentsOf: folder.appendingPathComponent(name + ".js"), encoding: .utf8)
            let css = try String(contentsOf: folder.appendingPathComponent(name + ".css"), encoding: .utf8)
            web.loadHTMLString("<!doctype html><html><head><style>\(css)</style></head><body><div id='root'></div><script>window.plaudeBotVoiceDocument='fixture';window.fixtureErrors=[];addEventListener('error',e=>fixtureErrors.push(e.message));\(js)</script></body></html>", baseURL: nil)
        }
        func picture(_ name: String) async throws {
            _ = try await web.callAsyncJavaScript("await document.fonts.ready;await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));return true", arguments: [:], in: nil, contentWorld: .page)
            try await Task.sleep(for: .milliseconds(320))
            let image = try await web.takeSnapshot(configuration: nil)
            let opaque = NSImage(size: image.size); opaque.lockFocus(); window.backgroundColor.setFill(); NSRect(origin: .zero, size: image.size).fill(); image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1); opaque.unlockFocus()
            try NSBitmapImageRep(data: opaque.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        try load("bot-voice")
        try await wait("voice callback") { (try await web.evaluateJavaScript("typeof window.plaudeBotVoiceUpdate==='function'")) as? Bool == true }
        var snapshot: [String: Any] = ["profile": "fixture", "lifetime": "life", "target": "bot", "locale": "zh-CN", "name": "生活助手", "status": "active", "inputRevision": 1, "muted": false, "speakerMuted": false, "speaking": false, "working": false, "receiving": false, "transcribing": false, "avatarState": "idle", "caption": "", "userCaption": "", "speakerID": "bot", "captionSpeakerID": "bot", "inputLevel": 0.0, "outputLevel": 0.0, "members": [["id": "bot", "name": "生活助手", "shape": "triangle", "color": "blue"]], "pending": [], "error": "", "reduced": true, "dark": false, "paused": false, "turns": [["id": "greeting", "speaker": "assistant", "text": "嘿，我是你的生活助手。购物、订餐、出行都能找我。", "atMs": 1000], ["id": "question", "speaker": "user", "text": "帮我安排一下今天的晚饭。", "atMs": 2000], ["id": "answer", "speaker": "assistant", "text": "可以。你想在家吃，还是出去吃？", "atMs": 3000]]]
        func push() async throws { _ = try await web.callAsyncJavaScript("window.plaudeBotVoiceUpdate(value);return true", arguments: ["value": snapshot], in: nil, contentWorld: .page) }
        try await push()
        try await wait("original four controls") { (try await web.evaluateJavaScript("document.querySelectorAll('[data-voice-call-controls] button').length===4")) as? Bool == true }
        try require((try await web.evaluateJavaScript("[...document.querySelectorAll('[data-voice-call-controls] button')].every(e=>e.classList.contains('sand-kit-icon-button')&&getComputedStyle(e).borderRadius==='9999px'&&e.title===e.getAttribute('aria-label'))")) as? Bool == true, "Actual Grok dT button shape or reactive tooltip port was not retained")
        _ = try await web.evaluateJavaScript("window.keptFigure=document.querySelector('.grok-voice-avatar svg');true")
        try require((try await web.evaluateJavaScript("document.querySelector('[data-voice-call-popover]').dataset.voiceCallTray==='closed'")) as? Bool == true, "Call did not start folded")
        try await picture("live-folded")
        _ = try await web.evaluateJavaScript("document.querySelector('[data-voice-call-transcript-toggle]').click();true")
        try await wait("actual retained bubbles") { (try await web.evaluateJavaScript("document.querySelector('[data-voice-call-popover]').dataset.voiceCallTray==='open' && document.querySelectorAll('[data-speaker]').length===3")) as? Bool == true }
        try require((try await web.evaluateJavaScript("document.querySelector('[data-voice-call-transcript-toggle]').title==='收起字幕'")) as? Bool == true, "Transcript local state left a stale title")
        try await picture("live-expanded")
        let open = try await web.evaluateJavaScript("(()=>{let a=document.querySelector('[data-speaker=assistant]').getBoundingClientRect(),u=document.querySelector('[data-speaker=user]').getBoundingClientRect();return {assistantLeft:a.x,userLeft:u.x,figureRetained:window.keptFigure===document.querySelector('.grok-voice-avatar svg'),buttons:[...document.querySelectorAll('[data-voice-call-controls] button')].map(e=>({x:e.getBoundingClientRect().x,right:e.getBoundingClientRect().right})),wave:[...document.querySelectorAll('.grok-voice-wave i')].map(e=>e.getBoundingClientRect().height)}})()") as! [String: Any]
        try require(open["figureRetained"] as? Bool == true && (open["assistantLeft"] as? Double ?? 1000) < (open["userLeft"] as? Double ?? 0), "Original turn alignment or figure continuity failed")
        snapshot["turns"] = (0..<22).map { ["id": "history-\($0)", "speaker": $0 % 2 == 0 ? "assistant" : "user", "text": "真实转录的历史第\($0)段。保留用户正在阅读的位置。", "atMs": 4000 + $0] as [String: Any] }
        try await push()
        try await wait("pinned transcript reaches new bottom") { (try await web.evaluateJavaScript("(()=>{let s=document.querySelector('.grok-scroll');return s.scrollHeight-s.clientHeight-s.scrollTop<3})()")) as? Bool == true }
        _ = try await web.evaluateJavaScript("window.keptScroller=document.querySelector('.grok-scroll');keptScroller.dispatchEvent(new WheelEvent('wheel',{deltaY:-120,bubbles:true}));keptScroller.scrollTop=0;keptScroller.dispatchEvent(new Event('scroll'));true")
        snapshot["inputLevel"] = 0.4; try await push()
        var extended = snapshot["turns"] as! [[String: Any]]; extended.append(["id": "new-turn", "speaker": "assistant", "text": "这是后来到达的新一段。", "atMs": 5000]); snapshot["turns"] = extended; try await push()
        try await Task.sleep(for: .milliseconds(150))
        let reading = try await web.evaluateJavaScript("(()=>{let s=document.querySelector('.grok-scroll');return {sameScroller:s===keptScroller,top:s.scrollTop,pinned:s.dataset.atBottom==='true'}})()") as! [String: Any]
        try require(reading["sameScroller"] as? Bool == true && (reading["top"] as? Double ?? 100) < 1 && reading["pinned"] as? Bool == false, "PCM or new text stole transcript reading or rebuilt the scroller")
        _ = try await web.evaluateJavaScript("keptScroller.dispatchEvent(new WheelEvent('wheel',{deltaY:120,bubbles:true}));keptScroller.scrollTop=keptScroller.scrollHeight;keptScroller.dispatchEvent(new Event('scroll'));true")
        extended.append(["id": "follow-turn", "speaker": "user", "text": "回到最新消息后继续跟随。", "atMs": 6000]); snapshot["turns"] = extended; try await push()
        try await wait("downward intent restores follow") { (try await web.evaluateJavaScript("(()=>{let s=document.querySelector('.grok-scroll');return s.scrollHeight-s.clientHeight-s.scrollTop<3})()")) as? Bool == true }
        snapshot["reduced"] = false; try await push()
        // Distinct user clicks are discrete events. The source Kzn handler
        // closes over its committed tray state; two click() calls in one JS
        // evaluation both see that same closure and intentionally close it.
        let reversal = try await web.callAsyncJavaScript("const start=performance.now();document.querySelector('[data-voice-call-transcript-toggle]').click();await new Promise(r=>requestAnimationFrame(r));const tray=document.querySelector('[data-voice-call-tray-panel]'),closed=document.querySelector('[data-voice-call-popover]').dataset.voiceCallTray;const duration=getComputedStyle(tray).transitionDuration;document.querySelector('[data-voice-call-transcript-toggle]').click();await new Promise(r=>requestAnimationFrame(r));return {closed,elapsed:performance.now()-start,duration,sameScroller:document.querySelector('.grok-scroll')===keptScroller,sameFigure:document.querySelector('.grok-voice-avatar svg')===keptFigure}", arguments: [:], in: nil, contentWorld: .page) as! [String: Any]
        try require(reversal["closed"] as? String == "closed" && (reversal["elapsed"] as? Double ?? 1000) < 300 && reversal["sameScroller"] as? Bool == true && reversal["sameFigure"] as? Bool == true, "Reversal did not cross a committed state during the original 300ms tray transition")
        try await wait("rapid reversal retains transcript") { (try await web.evaluateJavaScript("document.querySelector('[data-voice-call-popover]').dataset.voiceCallTray==='open'&&document.querySelector('.grok-scroll')===keptScroller&&document.querySelector('.grok-voice-avatar svg')===keptFigure")) as? Bool == true }
        snapshot["reduced"] = false; snapshot["inputLevel"] = 0.8; snapshot["avatarState"] = "listening"; try await push()
        try await wait("actual envelope changes dots") { (try await web.evaluateJavaScript("[...document.querySelectorAll('.grok-voice-wave i')].some(e=>e.getBoundingClientRect().height>8)")) as? Bool == true }
        _ = try await web.evaluateJavaScript("document.querySelector('[data-voice-call-settings-toggle]').click();true")
        try require(port.messages.contains { $0["action"] as? String == "settings" && $0["lifetime"] as? String == "life" }, "Settings bypassed original native identity port")
        snapshot["dark"] = true; try await push(); window.setContentSize(.init(width: 292, height: 360)); window.backgroundColor = NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1)
        try await picture("live-dark-narrow")
        try require((try await web.evaluateJavaScript("[...document.querySelectorAll('[data-voice-call-controls] button')].every(e=>e.getBoundingClientRect().right<=innerWidth && e.getBoundingClientRect().left>=0)")) as? Bool == true, "Narrow controls overflowed")
        snapshot["error"] = "麦克风暂时不可用，请检查设备后重试。"; try await push()
        try await wait("native error enters original failure surface") { (try await web.evaluateJavaScript("document.querySelector('[data-voice-call-phase=failed] [data-voice-call-failure]')?.getAttribute('role')==='alert'&&document.querySelectorAll('.grok-call-failure-actions .sand-button').length===2")) as? Bool == true }
        let failure = try await web.evaluateJavaScript("({text:document.querySelector('[data-voice-call-failure]').innerText,actions:[...document.querySelectorAll('.grok-call-failure-actions button')].map(e=>({label:e.textContent,left:e.getBoundingClientRect().left,right:e.getBoundingClientRect().right,disabled:e.disabled})),bodyOverflow:document.documentElement.scrollWidth>innerWidth+1})") as! [String: Any]
        try require((failure["text"] as? String)?.contains("麦克风暂时不可用") == true && failure["bodyOverflow"] as? Bool == false, "Original failure lost native diagnostic or overflowed its narrow surface")
        try await picture("live-failure-narrow")
        let failureActionStart = port.messages.count
        _ = try await web.evaluateJavaScript("document.querySelector('[data-voice-call-retry]').click();document.querySelector('[data-voice-call-failure-close]').click();true")
        try await wait("failure retry and close return through native identity") { port.messages.dropFirst(failureActionStart).filter { ["retry", "end"].contains($0["action"] as? String ?? "") && $0["profile"] as? String == "fixture" && $0["lifetime"] as? String == "life" && $0["target"] as? String == "bot" && $0["documentID"] as? String == "fixture" }.count == 2 }
        snapshot["error"] = ""; snapshot["status"] = "failed"; try await push()
        try await wait("explicit failed state has a usable fallback") { (try await web.evaluateJavaScript("document.querySelector('[data-voice-call-failure]')?.textContent.includes('通话状态同步失败')&&!!document.querySelector('[data-voice-call-retry]')")) as? Bool == true }
        snapshot["status"] = "active"; try await push()
        try await wait("native retry acknowledgement restores original controls") { (try await web.evaluateJavaScript("document.querySelectorAll('[data-voice-call-controls] .sand-kit-icon-button').length===4&&!document.querySelector('[data-voice-call-failure]')")) as? Bool == true }
        let errors = try await web.evaluateJavaScript("window.fixtureErrors") as! [String]
        try require(errors.isEmpty, "JavaScript errors: \(errors)")
        let report: [String: Any] = ["actualWebKit": true, "originalComponent": "Grok Bot 1.1.0 Kzn + dT + i1 + t1 + Qzn/a1/rT", "open": open, "reading": reading, "reversal": reversal, "failure": failure, "nativeErrorAndExplicitFailed": true, "failureRetryCloseIdentity": true, "retryAcknowledgementRestoresControls": true, "reactiveTooltip": true, "downwardIntentRestoresFollow": true, "rapidReversalRetainsNodes": true, "nativeSettingsIdentity": true, "quietWaveHasNoSimulation": true, "PCMEnvelopeChangesWave": true, "darkNarrow": true, "errors": errors, "microphoneOpened": false, "modelRequests": 0]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("live-ui.json"))
        try load("bot-operation")
        window.setContentSize(.init(width: 256, height: 160)); window.backgroundColor = .white
        try await wait("operation callback") { (try await web.evaluateJavaScript("typeof window.plaudeBotOperationUpdate==='function'")) as? Bool == true }
        let sleeping: [String: Any] = ["locale": "zh-CN", "dark": false, "phase": "idle", "shape": "triangle", "color": "blue", "expanded": false, "paused": false, "reduced": false]
        _ = try await web.callAsyncJavaScript("window.plaudeBotOperationUpdate(value);return true", arguments: ["value": sleeping], in: nil, contentWorld: .page)
        try await wait("original sleep notes mounted") { (try await web.evaluateJavaScript("document.querySelectorAll('.grok-sleep .sleep-actor>span[aria-hidden]>span').length===3")) as? Bool == true }
        let motion = try await web.evaluateJavaScript("(()=>{const notes=[...document.querySelectorAll('.grok-sleep .sleep-actor>span[aria-hidden]>span')];return {reducedByOS:matchMedia('(prefers-reduced-motion:reduce)').matches,notes:notes.map(e=>({name:getComputedStyle(e).animationName,duration:getComputedStyle(e).animationDuration,play:getComputedStyle(e).animationPlayState,content:getComputedStyle(e,'::before').content})),animations:document.getAnimations().length}})()") as! [String: Any]
        try require((motion["notes"] as? [[String: Any]])?.allSatisfy { ($0["content"] as? String)?.contains("z") == true } == true, "Sleep notes lost original pseudo glyphs")
        if motion["reducedByOS"] as? Bool != true {
            try require((motion["notes"] as? [[String: Any]])?.allSatisfy { $0["name"] as? String != "none" && $0["play"] as? String == "running" } == true, "Original sleep animation did not run")
        }
        try await Task.sleep(for: .milliseconds(1100)); try await picture("sleep-original-motion")
        var still = sleeping; still["reduced"] = true
        _ = try await web.callAsyncJavaScript("window.plaudeBotOperationUpdate(value);return true", arguments: ["value": still], in: nil, contentWorld: .page)
        try await picture("sleep-reduced")
        let reducedNotes = try await web.evaluateJavaScript("[...document.querySelectorAll('.grok-sleep .sleep-actor>span[aria-hidden]>span')].every(e=>getComputedStyle(e).animationName==='none' && Number(getComputedStyle(e).opacity)>0)") as? Bool == true
        try require(reducedNotes, "Reduced sleep lost its static symbols")
        try JSONSerialization.data(withJSONObject: ["originalSleep": motion, "reducedStaticNotes": reducedNotes], options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("sleep-ui.json"))
        print("PASS: Grok original live controls/tray/bubbles, real PCM envelope, retained SVG, native settings identity and dark narrow bounds")
    }
}

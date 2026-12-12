import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Production RootView/WebKit presentation and RPC identity checks only.
/// No real profiles, conversations or model requests are created.
@main struct BotConversationProcessChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-process-20261115")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "plaude.bot-process." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = folder.appendingPathComponent("fixture-index.json")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        var replies: [JSON] = []
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index,
            questionReply: { id, result in replies.append(.object(["id": id, "result": result])) })
        defer { store.shutdown() }
        func json(_ text: String) throws -> JSON { try JSONDecoder().decode(JSON.self, from: Data(text.utf8)) }
        store.botTransport = { _ in try json(#"{"bots":[{"id":"process-colleague","name":"Plaude","role":"团队协调","sessionID":"process-session","workspace":"/tmp","revision":"process-1"},{"id":"process-recipient","name":"测试同事","role":"核对","sessionID":"process-recipient-session","workspace":"/tmp","revision":"process-2"}],"rooms":[],"tasks":[],"activity":[]}"#) }
        store.isConnected = true; store.mode = .bot; await store.refreshBotTeam()
        store.newConversation(.bot); store.sessionID = "process-session"; store.sessionTitle = "Plaude"; store.page = .conversation
        store.transcript = Transcript(); store.transcript.user("创建一位同事。")
        let source: [TranscriptItem] = [
            .init(id: "process-thought", kind: .thought, text: "查看原生工具与当前同事名单。\n\n分别核对现有同事的身份、职责和会话，再检查可用的创建流程。保持原始请求与投递回执，以便之后核对实际结果。\n\n先确认现有会话是否可用，再读取工具要求的字段。职责和名字需要使用实际输入，完成后回读同一位同事的资料，并保留创建结果。\n\n如果某一步失败，应保留原始请求，核对返回结果后继续处理；不能把一次投递确认当作同事已经完成任务。"),
            .init(id: "process-intro", kind: .assistant, text: "先查看同事管理工具和流程。"),
            .init(id: "process-skill", kind: .tool, title: "skill_view: pi-agent", status: "completed"),
            .init(id: "process-check", kind: .assistant, text: "先看现有同事，再确认职责和名字。"),
            .init(id: "process-describe", kind: .tool, title: "tool_describe", status: "completed"),
            .init(id: "process-question", kind: .tool, title: "clarify", status: "completed", input: try json(#"{"questions":[{"question":"这位同事主要负责什么？","choices":["通用助手","设计"]}],"answers":{"这位同事主要负责什么？":"通用助手"}}"#)),
            .init(id: "process-failure", kind: .tool, title: "terminal", status: "failed", input: .object(["command": .string("fixture-only")])),
            .init(id: "process-retry", kind: .tool, title: "tool_call: bot_team", status: "completed", input: try json(#"{"calls":[{"name":"bot_team","arguments":{"action":"list"}}]}"#)),
            .init(id: "unconfirmed-create", kind: .tool, title: "bot_team", status: "completed", input: try json(#"{"action":"create","name":"测试同事"}"#)),
            .init(id: "unconfirmed-delete", kind: .tool, title: "bot_team", status: "completed", input: try json(#"{"action":"delete","bot_id":"unknown-coworker"}"#)),
            .init(id: "unconfirmed-delivery", kind: .tool, title: "message_agent", status: "completed", input: try json(#"{"target":"unknown-coworker"}"#)),
            .init(id: "process-answer", kind: .assistant, text: "同事已经准备好了。\n\n接下来想一起做什么？")
        ]
        store.transcript.items.append(contentsOf: source)
        let prefs = InterfacePreferences(defaults: defaults); prefs.desktopClawdEnabled = false; prefs.appearance = "light"; prefs.motion = "system"
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs))
        let window = NSWindow(contentRect: .init(x: 20, y: 45, width: 1060, height: 750), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.title = "Isolated Bot conversation checks"; window.contentView = host; window.orderFront(nil)
        defer { window.orderOut(nil) }
        @MainActor func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
        @MainActor func wait(_ check: () async throws -> Bool, line: UInt = #line) async throws {
            for _ in 0..<200 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(30)) }
            throw RPCError("Bot process presentation did not settle at line \(line)")
        }
        @MainActor func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(200)); host.layoutSubtreeIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        var web: WKWebView?
        try await wait { web = views(host).compactMap { $0 as? WKWebView }.first { $0.url?.lastPathComponent == "bot-chat.html" }; return (try await web?.evaluateJavaScript("!!document.querySelector('.bot-work-record')")) as? Bool == true }
        let chat = web!
        let compact = try await chat.evaluateJavaScript("(()=>{const flow=document.querySelector('.bot-reply-flow'),live=document.querySelector('.bot-live-actor').getBoundingClientRect(),slot=document.querySelector('.bot-actor-slot').getBoundingClientRect();window.processActor=document.querySelector('.bot-live-actor svg');window.processAnswer=document.querySelector('[data-message-id=process-answer]');return {bubbles:flow.querySelectorAll('.sand-message[data-role=assistant]').length,text:flow.textContent,records:document.querySelectorAll('.bot-work-record').length,lazy:!document.querySelector('.bot-work-events'),tools:flow.querySelectorAll('.bot-tool-step,.bot-reasoning').length,forms:flow.querySelectorAll('[data-ask-user-question]').length,avatarError:Math.abs(live.y-slot.y)}})()") as! [String: Any]
        precondition(compact["bubbles"] as? Int == 1 && compact["records"] as? Int == 1 && compact["lazy"] as? Bool == true && compact["tools"] as? Int == 0 && compact["forms"] as? Int == 0)
        precondition(!(compact["text"] as? String ?? "").contains("先查看同事管理"))
        precondition(!(compact["text"] as? String ?? "").contains("未收到同事操作回执"), "Missing tool receipts entered the conversation")
        precondition(store.transcript.items.suffix(source.count).map(\.id) == source.map(\.id), "Presentation changed stored events")
        try await capture("conversation-quiet-light")
        _ = try await chat.evaluateJavaScript("window.watchRecordToggle=()=>{window.recordToggleFrames=[];window.recordToggleWatching=true;const prose=document.querySelector('[data-message-id=process-answer]'),actor=document.querySelector('.bot-live-actor svg');requestAnimationFrame(function sample(){if(!window.recordToggleWatching)return;window.recordToggleFrames.push({y:prose.getBoundingClientRect().y,same:prose===document.querySelector('[data-message-id=process-answer]')&&actor===document.querySelector('.bot-live-actor svg')});if(window.recordToggleFrames.length<120)requestAnimationFrame(sample)});};window.watchRecordToggle();true")
        _ = try await chat.evaluateJavaScript("document.querySelector('.bot-work-record>summary').click();true")
        try await wait { (try await chat.evaluateJavaScript("document.querySelector('.bot-work-record').open && document.querySelectorAll('.bot-work-event').length===11 && document.querySelectorAll('[data-work-id^=unconfirmed-]').length===3 && !document.querySelector('.bot-reply-footer [data-morph]')")) as? Bool == true }
        let openingFrames = try await chat.evaluateJavaScript("window.recordToggleWatching=false;window.recordToggleFrames") as! [[String: Any]]
        let openingY = openingFrames.compactMap { $0["y"] as? Double }
        let openingJitter = (openingY.max() ?? 0) - (openingY.min() ?? 0)
        precondition(openingFrames.allSatisfy { $0["same"] as? Bool == true } && openingJitter < 1.2, "Opening record moved or remounted the reply: \(openingFrames)")
        let expanded = try await chat.evaluateJavaScript("(()=>{const live=document.querySelector('.bot-live-actor').getBoundingClientRect(),slot=document.querySelector('.bot-actor-slot').getBoundingClientRect();return {proseRetained:window.processAnswer===document.querySelector('[data-message-id=process-answer]'),actorRetained:window.processActor===document.querySelector('.bot-live-actor svg'),avatarError:Math.abs(live.y-slot.y),failure:!!document.querySelector('.bot-record-warning'),question:document.querySelector('.bot-work-events').textContent.includes('通用助手'),overflow:document.documentElement.scrollWidth>innerWidth+1}})()") as! [String: Any]
        precondition(expanded["proseRetained"] as? Bool == true && expanded["actorRetained"] as? Bool == true && expanded["failure"] as? Bool == true && expanded["question"] as? Bool == true && expanded["overflow"] as? Bool == false && (expanded["avatarError"] as? Double ?? 99) < 1.2)
        try await capture("conversation-record-open")
        // Fade only the edges with more content; never cover the controls,
        // rail or scrollbar. Real WebKit scrolling must retain the same actor.
        let fadeAtTop = try await chat.evaluateJavaScript("(()=>{const v=document.querySelector('.bot-work-viewport'),s=v.querySelector('.bot-work-events'),t=v.querySelector('.transcript-top-fade'),b=v.querySelector('.transcript-bottom-fade');return {top:t.classList.contains('is-visible'),bottom:b.classList.contains('is-visible'),scrollable:s.scrollHeight>s.clientHeight+8,scrollRange:s.scrollHeight-s.clientHeight,passThrough:getComputedStyle(t).pointerEvents==='none'&&getComputedStyle(b).pointerEvents==='none',scrollbarClear:v.getBoundingClientRect().right-b.getBoundingClientRect().right>=11}})()") as! [String: Any]
        precondition(fadeAtTop["top"] as? Bool == false && fadeAtTop["bottom"] as? Bool == true && fadeAtTop["scrollable"] as? Bool == true && fadeAtTop["passThrough"] as? Bool == true && fadeAtTop["scrollbarClear"] as? Bool == true)
        precondition((fadeAtTop["scrollRange"] as? Double ?? 0) > 32, "Fixture must cover both scroll edges: \(fadeAtTop)")
        _ = try await chat.evaluateJavaScript("window.recordFadeFrames=[];document.querySelector('.bot-work-events').scrollTop=(document.querySelector('.bot-work-events').scrollHeight-document.querySelector('.bot-work-events').clientHeight)/2;requestAnimationFrame(function sample(){const v=document.querySelector('.bot-work-viewport');window.recordFadeFrames.push(Number(getComputedStyle(v.querySelector('.transcript-top-fade')).opacity));if(window.recordFadeFrames.length<16)requestAnimationFrame(sample)});true")
        try await wait { (try await chat.evaluateJavaScript("window.recordFadeFrames.length===16 && document.querySelectorAll('.bot-work-fade.is-visible').length===2")) as? Bool == true }
        let fadeFrames = try await chat.evaluateJavaScript("window.recordFadeFrames") as! [Double]
        precondition(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || fadeFrames.contains { $0 > 0.01 && $0 < 0.99 }, "Record edge opacity snapped: \(fadeFrames)")
        try await capture("conversation-record-middle")
        _ = try await chat.evaluateJavaScript("document.querySelector('.bot-work-events').scrollTop=document.querySelector('.bot-work-events').scrollHeight;true")
        try await wait { (try await chat.evaluateJavaScript("document.querySelector('.bot-work-viewport .transcript-top-fade').classList.contains('is-visible')&&!document.querySelector('.bot-work-viewport .transcript-bottom-fade').classList.contains('is-visible')")) as? Bool == true }
        try await capture("conversation-record-bottom")
        _ = try await chat.evaluateJavaScript("window.watchRecordToggle();true")
        _ = try await chat.evaluateJavaScript("document.querySelector('.bot-work-record>summary').click();true")
        try await wait { (try await chat.evaluateJavaScript("!document.querySelector('.bot-work-record').open && !document.querySelector('.bot-reply-footer [data-morph]')")) as? Bool == true }
        let closingFrames = try await chat.evaluateJavaScript("window.recordToggleWatching=false;window.recordToggleFrames") as! [[String: Any]]
        let closingY = closingFrames.compactMap { $0["y"] as? Double }
        let closingJitter = (closingY.max() ?? 0) - (closingY.min() ?? 0)
        precondition(closingFrames.allSatisfy { $0["same"] as? Bool == true } && closingJitter < 1.2, "Closing record moved or remounted the reply: \(closingFrames)")
        window.setContentSize(.init(width: 650, height: 610)); prefs.appearance = "dark"; prefs.motion = "reduced"
        try await capture("conversation-quiet-compact-dark")
        let compactFits = try await chat.evaluateJavaScript("document.documentElement.scrollWidth<=innerWidth+1") as? Bool
        precondition(compactFits == true)
        _ = try await chat.evaluateJavaScript("document.querySelector('.bot-work-record>summary').click();true")
        try await wait { (try await chat.evaluateJavaScript("document.querySelector('.bot-work-record').open&&!document.querySelector('.bot-reply-footer [data-morph]')")) as? Bool == true }
        _ = try await chat.evaluateJavaScript("const s=document.querySelector('.bot-work-events');s.scrollTop=(s.scrollHeight-s.clientHeight)/2;true")
        try await wait { (try await chat.evaluateJavaScript("document.querySelectorAll('.bot-work-fade.is-visible').length===2&&getComputedStyle(document.querySelector('.bot-work-fade')).transitionDuration==='0s'")) as? Bool == true }
        try await capture("conversation-record-dark")
        _ = try await chat.evaluateJavaScript("document.querySelector('.bot-work-record>summary').click();true")
        window.setContentSize(.init(width: 1060, height: 750)); prefs.appearance = "light"; prefs.motion = "system"

        // Current prose is immediate. Only a real subsequent tool moves it
        // into the record, using the existing DS-Bot height spring.
        store.transcript = Transcript(); store.transcript.user("请继续检查。")
        store.transcript.items.append(.init(id: "live-intro", kind: .assistant, text: "我来核对一下当前资料。\n\n确认需要的信息后，再继续安排后面的事情。")); store.isRunning = true
        try await wait { (try await chat.evaluateJavaScript("!!document.querySelector('[data-message-id=live-intro]')")) as? Bool == true }
        try await wait { (try await chat.evaluateJavaScript("Math.abs(document.querySelector('.bot-live-actor').getBoundingClientRect().y-document.querySelector('.bot-actor-slot').getBoundingClientRect().y)<1.2")) as? Bool == true }
        _ = try await chat.evaluateJavaScript("window.processFrames=[];window.captureProcess=true;window.beforeProcessActor=document.querySelector('.bot-live-actor svg');requestAnimationFrame(function sample(t){if(!window.captureProcess)return;const f=document.querySelector('.bot-reply-flow'),a=document.querySelector('.bot-live-actor');window.processFrames.push({t,h:f.getBoundingClientRect().height,y:a.getBoundingClientRect().y,same:window.beforeProcessActor===a.querySelector('svg')});if(window.processFrames.length<120)requestAnimationFrame(sample)});true")
        store.transcript.apply(try json(#"{"sessionUpdate":"tool_call","toolCallId":"live-inspect","title":"tool_describe","status":"in_progress","rawInput":{"names":["bot_team"]}}"#))
        try await wait { (try await chat.evaluateJavaScript("!document.querySelector('[data-message-id=live-intro]') && !document.querySelector('.bot-work-record') && !document.querySelector('.bot-reply-flow[data-morph]')")) as? Bool == true }
        let frames = try await chat.evaluateJavaScript("window.captureProcess=false;window.processFrames") as! [[String: Any]]
        precondition(frames.allSatisfy { $0["same"] as? Bool == true })
        let heights = Set(frames.compactMap { $0["h"] as? Double }.map { ($0 * 10).rounded() })
        precondition(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || heights.count >= 3, "Interim prose snapped away: \(frames)")
        // The record stays absent through a real final streamed message and
        // appears only on the native running -> settled edge. Its own layout
        // entrance must not remount/reanimate the answer or the actor.
        store.transcript.items.append(.init(id: "live-final", kind: .assistant, text: "检查已经完成。"))
        try await wait { (try await chat.evaluateJavaScript("!!document.querySelector('[data-message-id=live-final]') && !document.querySelector('.bot-work-record')")) as? Bool == true }
        store.transcript.items[store.transcript.items.count - 1].text += "这是最终回复。"
        try await wait { (try await chat.evaluateJavaScript("document.querySelector('[data-message-id=live-final]')?.textContent.includes('最终回复') && !document.querySelector('.bot-work-record')")) as? Bool == true }
        _ = try await chat.evaluateJavaScript("window.recordArrivalFrames=[];window.arrivalAnswer=document.querySelector('[data-message-id=live-final]');window.arrivalActor=document.querySelector('.bot-live-actor svg');window.recordArrivalWatching=true;requestAnimationFrame(function sample(t){if(!window.recordArrivalWatching)return;const e=document.querySelector('.bot-record-arrival');window.recordArrivalFrames.push({t,h:e?.getBoundingClientRect().height||0,opacity:e?Number(getComputedStyle(e).opacity):0,same:window.arrivalAnswer===document.querySelector('[data-message-id=live-final]')&&window.arrivalActor===document.querySelector('.bot-live-actor svg')});if(window.recordArrivalFrames.length<120)requestAnimationFrame(sample)});true")
        store.isRunning = false
        try await wait { (try await chat.evaluateJavaScript("(()=>{const e=document.querySelector('.bot-record-arrival');return !!e&&e.getBoundingClientRect().height>15&&Number(getComputedStyle(e).opacity)>.99})()")) as? Bool == true }
        try await Task.sleep(for: .milliseconds(200))
        let recordArrivalFrames = try await chat.evaluateJavaScript("window.recordArrivalWatching=false;window.recordArrivalFrames") as! [[String: Any]]
        precondition(recordArrivalFrames.allSatisfy { $0["same"] as? Bool == true }, "Record entrance remounted the answer or actor")
        let recordHeights = Set(recordArrivalFrames.compactMap { $0["h"] as? Double }.map { ($0 * 10).rounded() })
        precondition(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || recordHeights.count >= 3, "Record entrance snapped to its final height: \(recordArrivalFrames)")
        try JSONSerialization.data(withJSONObject: recordArrivalFrames, options: [.prettyPrinted]).write(to: folder.appendingPathComponent("record-arrival-frames.json"))
        _ = try await chat.evaluateJavaScript("document.querySelector('.bot-work-record>summary').click();true")
        try await wait { (try await chat.evaluateJavaScript("document.querySelector('.bot-work-record').open&&!document.querySelector('.bot-reply-footer [data-morph]')&&document.querySelectorAll('.bot-work-fade.is-visible').length===0")) as? Bool == true }
        let shortRecordClear = try await chat.evaluateJavaScript("document.querySelector('.bot-work-events').scrollHeight<=document.querySelector('.bot-work-events').clientHeight+1") as? Bool
        precondition(shortRecordClear == true)
        _ = try await chat.evaluateJavaScript("document.querySelector('.bot-work-record>summary').click();true")

        // Pending questions stay in the real native dock, with their exact
        // ACP identity. Archival question details never become a second form.
        store.isRunning = true
        store.client.onUpdate?("process-session", try json(#"{"sessionUpdate":"tool_call","toolCallId":"live-question","title":"clarify","status":"in_progress","rawInput":{"questions":[{"question":"接下来先做什么？","choices":["检查提醒","检查页面"]}]}}"#))
        store.client.onQuestion?(.number(9107), try json(#"{"sessionId":"process-session","mode":"form","message":"接下来先做什么？","requestedSchema":{"properties":{"answer":{"type":"string","enum":["检查提醒","检查页面"]}}}}"#))
        var dock: WKWebView?
        try await wait {
            for candidate in views(host).compactMap({ $0 as? WKWebView }) where candidate.url?.lastPathComponent == "controls.html" {
                if (try await candidate.evaluateJavaScript("!!document.querySelector('.question-dock')")) as? Bool == true { dock = candidate; return true }
            }; return false
        }
        let duplicateForms = try await chat.evaluateJavaScript("document.querySelectorAll('.bot-reply-flow [data-ask-user-question]').length") as? Int
        precondition(duplicateForms == 0)
        try await capture("conversation-active-question")
        _ = try await dock!.evaluateJavaScript("document.querySelector('.question-dock-option').click();true")
        try await wait { replies.count == 1 && store.activeQuestionPayload == nil }
        precondition(replies[0]["id"].integer == 9107 && replies[0]["result"]["content"]["answer"].string == "检查提醒")
        store.isRunning = false
        // Feed the installed Pi Markdown display form and its structured
        // receipt through the normal ACP item/update path. A repeated ACK
        // confirms the existing delivery without rendering a second handoff.
        store.transcript = Transcript(); store.transcript.user("请测试同事核对一下。")
        for callID in ["receipt-original", "receipt-replay"] {
            store.transcript.apply(.object([
                "sessionUpdate": .string("tool_call"), "toolCallId": .string(callID),
                "title": .string("tool_call: message_agent"),
                "rawInput": try json(#"{"calls":[{"name":"message_agent","arguments":{"target":"process-recipient","message":"测试交接"}}]}"#)
            ]))
            store.transcript.apply(.object([
                "sessionUpdate": .string("tool_call_update"), "toolCallId": .string(callID), "status": .string("completed"),
                "content": try json(#"[{"type":"content","content":{"type":"text","text":"tool_call result\n- **status:** queued"}}]"#),
                "_meta": try json(#"{"plaude":{"botToolReceipt":{"tool":"message_agent","action":"message","status":"queued","deliveryID":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}}"#)
            ]))
        }
        store.transcript.items.append(.init(id: "receipt-answer", kind: .assistant, text: "已请测试同事核对。"))
        try await wait { (try await chat.evaluateJavaScript("document.querySelectorAll('.bot-reply-flow .bot-collaboration').length===1 && document.querySelector('.bot-collaboration [data-bot-id=process-recipient] .bot-exchange-name')?.textContent==='测试同事' && !!document.querySelector('[data-message-id=receipt-answer]')")) as? Bool == true }
        let receiptShown = try await chat.evaluateJavaScript("document.querySelector('.bot-exchange').dataset.botExchangePhase") as? String
        precondition(receiptShown == "queued", "A structured ACK displayed as an unconfirmed result")
        let result: [String: Any] = ["passed": true, "scope": "Isolated production RootView/WebKit presentation and native question RPC fixture; no real model/profile mutations", "compact": compact, "expanded": expanded, "interimMorphFrames": frames, "interimMorphPositions": heights.count, "recordOpeningFrames": openingFrames, "recordClosingFrames": closingFrames, "recordOpeningJitter": openingJitter, "recordClosingJitter": closingJitter, "recordFadeAtTop": fadeAtTop, "recordFadeOpacityFrames": fadeFrames, "recordFadeAtMiddleAndBottom": true, "shortRecordClear": true, "darkReducedRecordFades": true, "nativeEventsPreserved": true, "liveProseImmediate": true, "nativeQuestionIdentity": 9107, "singleQuestionDock": true, "compactDark": true]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("verification.json"))
        print("PASS: quiet Bot conversation, on-demand work record, continuous interim prose collapse, stable avatar and native question identity")
    }
}

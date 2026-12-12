import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class QuestionMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?, onError: ((String) -> Void)?, onStatus: ((String) -> Void)?, onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?, onSpeechStart: (() -> Void)?, onEndpoint: (() -> Void)?
    var starts = 0, cancels = 0
    func start() { starts += 1; onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() { cancels += 1 }
}

@main struct CallQuestionChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let suite = "call-question-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        let prefs = InterfacePreferences(defaults: defaults); prefs.motion = "reduced"; prefs.clawdSounds = false; prefs.clawdCallTopics = false
        var held: CheckedContinuation<JSON, Error>?, replies = [JSON](), fail = true, attempts = 0
        let transport = ClawdSessionTransport(request: { method, _, _ in
            if method == "session/new" { return .object(["sessionId": .string(suite)]) }
            if method == "_plaude/companion" { return .object([:]) }
            precondition(method == "session/prompt")
            return try await withCheckedThrowingContinuation { held = $0 }
        }, notify: { _, _ in let old = held; held = nil; old?.resume(returning: .object(["stopReason": .string("cancelled")])) },
            bridge: { method, _, _ in method == "call_tasks" ? .array([]) : .null })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index, companionTransport: transport, questionReply: { id, result in
            attempts += 1
            if fail { throw RPCError("连接暂时中断，请重试。") }
            replies.append(.object(["id": id, "result": result]))
        })
        store.isConnected = true; store.sessionID = "main"; store.draft = "保留主窗口草稿"
        let mic = QuestionMicrophone(), voice = VoiceInput(requestMicrophone: { true }, makeSession: { mic })
        let call = ClawdCallController(store: store, preferences: prefs, voice: voice, soundOutput: ClawdAudio(preferences: prefs, dryRun: true))
        defer { call.end(); let old = held; held = nil; old?.resume(returning: .object(["stopReason": .string("cancelled")])) }
        func wait(_ label: String, _ check: () -> Bool) async throws {
            for _ in 0..<500 { if check() { return }; try await Task.sleep(for: .milliseconds(20)) }
            throw RPCError("Timeout: " + label)
        }
        func tool(_ session: String, _ id: String, _ questions: JSON) {
            store.client.onUpdate?(session, .object(["sessionUpdate": .string("tool_call"), "toolCallId": .string(id), "title": .string("clarify"), "status": .string("in_progress"), "rawInput": .object(["questions": questions])]))
        }
        func ask(_ session: String, _ question: JSON, _ rpc: Int) {
            let choices = question["choices"], multiple = question["multi_select"] == .bool(true)
            let item: JSON = .object(["type": .string("string"), "enum": choices])
            store.client.onQuestion?(.number(Double(rpc)), .object(["sessionId": .string(session), "mode": .string("form"), "message": question["question"], "requestedSchema": .object(["properties": .object(["answer": multiple ? .object(["type": .string("array"), "items": item]) : item])])]))
        }
        call.startText(); try await wait("connected", { call.phase == .connected })
        call.typed = "请确认需求再继续"; call.sendTyped(); try await wait("prompt", { held != nil })
        call.enableVoice(); try await wait("microphone", { voice.phase == .listening })
        let questions: JSON = .array([
            .object(["question": .string("先做什么？"), "choices": .array([.string("检查页面"), .string("整理文件")])]),
            .object(["question": .string("需要哪些部分？"), "multi_select": .bool(true), "choices": .array((1...12).map { .string("内容 \($0)") })]),
            .object(["question": .string("还有什么要求？"), "choices": .array([])])])
        tool("main", "main-question", .array([questions.array[0]])); ask("main", questions.array[0], 1900)
        try await Task.sleep(for: .milliseconds(160))
        precondition(call.pendingQuestion == nil && voice.phase == .listening, "Main-window questions leaked into the call")
        if CommandLine.arguments.contains("--side") {
            let caption="先确认一下范围，再继续检查这个页面。"+String(repeating:"请按当前问题选择所需的内容，已输入的答案会保留。",count:8)
            store.client.onUpdate?(suite,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(caption)])]))
        }
        tool(suite, "call-question", questions); ask(suite, questions.array[0], 1901)
        try await wait("question and microphone hold", { call.pendingQuestion != nil && voice.phase == .idle })
        let revision = call.controlRevision, starts = mic.starts
        mic.onSpeechStart?(); mic.onEndpoint?(); mic.onUtterance?("不应打断提问")
        precondition(call.controlRevision == revision && mic.starts == starts)
        let island = ClawdCallIslandPresentation(); island.sharingChanged(true); island.decisionChanged(call.pendingDecisionID)
        precondition(island.tray == .approval && island.expanded)
        let companion = ClawdCompanionPresentation()
        var askedForFocus = false
        companion.onShow = { askedForFocus = $0 }; companion.showDecision()
        precondition(companion.visible && companion.pinned && !askedForFocus,"A pending question requested keyboard focus without user input")
        let width:CGFloat=CommandLine.arguments.contains("--portrait") ? 208:340
        var native:ClawdCallWindow?,standalone:NSWindow?
        func webs(_ view:NSView)->[WKWebView] { (view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webs) }
        func surfaces()->[WKWebView] {
            if let window=native?.window { return (window.childWindows ?? []).compactMap(\.contentView).flatMap(webs) }
            return standalone?.contentView.map(webs) ?? []
        }
        if CommandLine.arguments.contains("--side") {
            let owner=ClawdCallWindow(controller:call,presentation:island,observeGlobalClicks:{_ in nil})
            native=owner;owner.show();island.showIsland()
        } else {
            let host=NSHostingView(rootView:ClawdCallQuestionPane(call:call,maximumHeight:240).frame(width:width).environmentObject(prefs))
            let window=NSWindow(contentRect:CGRect(x:40,y:40,width:width,height:260),styleMask:.borderless,backing:.buffered,defer:false)
            standalone=window;window.isReleasedWhenClosed=false;window.contentView=host;window.orderFrontRegardless()
        }
        defer { native?.close();standalone?.orderOut(nil) }
        var surface: WKWebView?
        for _ in 0..<300 {
            for web in surfaces() where (try? await web.evaluateJavaScript("document.querySelectorAll('.question-dock-option').length === 2")) as? Bool == true { surface = web }
            if surface != nil { break }; try await Task.sleep(for: .milliseconds(30))
        }
        guard let web = surface else { throw RPCError("Call question deck did not mount") }
        let fits=try await web.evaluateJavaScript("document.documentElement.scrollWidth<=innerWidth+1") as? Bool
        precondition(fits == true,"Question overflowed horizontally")
        if let window=native?.window {
            try await Task.sleep(for:.milliseconds(800))
            let strip=window.childWindows!.first{$0.identifier?.rawValue == "PlaudeClawdSideFlyout"}!
            precondition(window.frame.width == 64 && strip.frame.width>strip.frame.height && strip.frame.height<=300 && island.caption != nil,"Question and live caption exceeded the compact side window")
        }
        func js(_ code: String) async throws { _ = try await web.evaluateJavaScript(code + ";void 0"); try await Task.sleep(for: .milliseconds(150)) }
        try await js("document.querySelectorAll('.question-dock-option')[1].click()")
        try await js("document.querySelectorAll('.question-dock-option')[0].click()")
        precondition(store.companionQuestionPayload(suite)?["draft"]["page"].integer == 1)
        let multi: NSImage = try await withCheckedThrowingContinuation { continuation in
            web.takeSnapshot(with: nil) { image, error in
                if let image { continuation.resume(returning: image) }
                else { continuation.resume(throwing: error ?? RPCError("Missing question snapshot")) }
            }
        }
        try NSBitmapImageRep(data: multi.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "Artifacts/call-flow-20261115/call-question-multi.png"))
        try await js("document.querySelector('[aria-label=下一题]').click()")
        try await js("var t=document.querySelector('textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'保留来源');t.dispatchEvent(new Event('input',{bubbles:true}))")
        try await js("document.querySelector('[aria-label=提交回答]').click()")
        precondition(attempts == 1 && replies.isEmpty && call.pendingQuestion != nil && voice.phase == .idle, "Failed ACK discarded the question or resumed capture")
        fail = false
        try await js("[...document.querySelectorAll('button')].find(b=>b.textContent==='重试').click()")
        try await wait("capture resumed", { call.pendingQuestion == nil && voice.phase == .listening })
        precondition(replies.count == 1 && replies[0]["id"].integer == 1901 && replies[0]["result"]["content"]["answer"].string == "整理文件")
        ask(suite, questions.array[1], 1902); ask(suite, questions.array[2], 1903)
        precondition(replies.count == 3 && replies[1]["id"].integer == 1902 && replies[1]["result"]["content"]["answer"].array == [.string("内容 1")] && replies[2]["id"].integer == 1903 && replies[2]["result"]["content"]["answer"].string == "保留来源")
        precondition(!store.answerCompanionQuestionBatch(session: suite, requestID: "1901", itemID: "call-question", replies: []))
        precondition(store.activeQuestionPayload != nil && store.sessionID == "main" && store.draft == "保留主窗口草稿")
        precondition(call.active && mic.starts > starts && call.controlRevision == revision && call.activity != .awaitingInput)
        print("PASS: original question deck in companion WebKit; single/multiple/custom answers, drafts, failed ACK retry, exact sequential RPC IDs, microphone hold/resume, island decision, stale rejection and main-window question/draft isolation; no device/model calls")
    }
}

import AppKit
import PiKit
@testable import Plaude

@MainActor private final class RealtimeMic: DictationSession {
    var onPartial: ((String) -> Void)?, onError: ((String) -> Void)?, onStatus: ((String) -> Void)?, onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?, onSpeechStart: (() -> Void)?, onEndpoint: (() -> Void)?
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}
@MainActor private final class RealtimeOutput: BotVoiceOutput {
    var onSpeaking: ((Bool, String) -> Void)?, onLevel: ((Float) -> Void)?, onError: ((String) -> Void)?
    var isDrained = true
    var lines: [String] = []
    func enqueue(_ text: String, speaker: String) { lines.append(text); isDrained = false; onSpeaking?(true, speaker) }
    func stop() { isDrained = true; onSpeaking?(false, "") }
    func setMuted(_ muted: Bool) { if muted { stop() } }
    func drain() { isDrained = true; onSpeaking?(false, "bot-a") }
}
@main struct BotVoiceChecks {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); NSApp.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; NSApp.run()
    }
    @MainActor static func run() async throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-realtime-20261115")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "plaude.realtime." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func require(_ value: Bool, _ text: String) throws { if !value { throw RPCError(text) } }
        func wait(_ text: String, _ value: () -> Bool) async throws {
            for _ in 0..<250 { if value() { return }; try await Task.sleep(for: .milliseconds(10)) }; throw RPCError("Timeout: " + text)
        }
        var prompt: CheckedContinuation<JSON, Error>?, beginnings: [[String: JSON]] = [], routes: [String] = [], cancelled: [String] = []
        var admission = JSON.null, ends = 0
        var storeLifetime = ""
        let transport = ClawdSessionTransport(request: { method, fields, _ in
            routes.append(method)
            if method == "_plaude/bot_voice" {
                if fields["action"]?.string == "end" { ends += 1; return .object([:]) }
                try require(fields["nativeDesktop"] == .bool(true), "Desktop call did not enable the native worker")
                return .object(["sessionId": .string("foreground-a")])
            }
            if method == "session/load" { return .object([:]) }
            if method == "session/prompt" {
                try require(fields["sessionId"]?.string == "foreground-a", "Voice submitted to the busy canonical session")
                try require(fields["_plaudeDailyVoice"] == .bool(true) && fields["_plaudeDesktopScope"]?.string == storeLifetime,
                            "The real human prompt lost its local desktop scope")
                try require(!(fields["_plaudeDesktopUserIntent"]?.string ?? "").isEmpty, "Original speech was not bound to the turn")
                admission = fields["_plaudeVoiceTurn"] ?? .null
                return try await withCheckedThrowingContinuation { prompt = $0 }
            }
            throw RPCError("Unexpected route " + method)
        }, notify: { _, fields in cancelled.append(fields["sessionId"]!.string) }, bridge: { method, _, fields in
            if method == "begin" { beginnings.append(fields) }
            return .object([:])
        })
        let index = folder.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: index) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index, companionTransport: transport)
        defer { store.shutdown(); prompt?.resume(returning: .object(["stopReason": .string("cancelled")])) }
        let bot: JSON = .object(["id": .string("bot-a"), "name": .string("Plaude"), "sessionID": .string("canonical-a"), "workspace": .string(folder.path), "revision": .string("r1")])
        let activity: JSON = .object(["sessionID": .string("canonical-a"), "pending": .array([.object(["status": .string("started")])])])
        store.botTransport = { _ in .object(["bots": .array([bot]), "rooms": .array([]), "tasks": .array([]), "links": .array([]), "activity": .array([activity])]) }

        store.isConnected = true; await store.refreshBotTeam()
        store.newConversation(.bot); store.sessionID = "canonical-a"; store.transcript.user("后台任务"); store.draft = "用户原草稿"
        await store.openBot("bot-a"); store.isRunning = true
        func delta(_ text: String) {
            store.client.onUpdate?("foreground-a", .object(["sessionUpdate": .string("agent_message_chunk"), "content": .object(["type": .string("text"), "text": .string(text)])]))
        }
        let mic = RealtimeMic(), output = RealtimeOutput(), voice = VoiceInput(requestMicrophone: { true }, makeSession: { mic })
        let call = BotVoiceController(store: store, target: .coworker(id: "bot-a", session: "canonical-a"), voice: voice, output: output)
        storeLifetime = call.lifetime
        store.botVoice = call; call.start()
        try await wait("foreground prepared", { call.foregroundSession == "foreground-a" && call.phase == .active })
        let submitted = ProcessInfo.processInfo.systemUptime
        mic.onUtterance?("你好")
        try await wait("foreground prompt while background is busy", { prompt != nil })
        let admissionMS = (ProcessInfo.processInfo.systemUptime - submitted) * 1000
        try require(call.working && store.isRunning, "Background task state was altered")
        delta("你好，我在。")
        try await wait("first audio during stream", { !output.lines.isEmpty })
        try require(prompt != nil && store.isRunning, "Speech waited for either turn to finish")
        // Barge-in only interrupts the foreground conversational session.
        let beforeInterruption = output.lines
        mic.onSpeechStart?()
        try require(!call.speaking && cancelled == ["foreground-a"], "Verified input did not cut output and foreground synchronously")
        let revision = call.inputRevision
        mic.onEndpoint?(); mic.onSpeechStart?()
        try require(call.inputRevision == revision && call.receiving && !call.transcribing, "Continued speech changed utterance ownership")
        delta("不应扩写旧字幕。")
        call.refresh()
        try require(call.visibleTranscript().contains { $0["text"] as? String == "你好，我在。" } && output.lines == beforeInterruption,
            "Interrupted subtitle or audio continued after cutoff")
        try require(store.botVoiceTranscript(call).contains { ($0["text"] as? String)?.contains("不应扩写旧字幕") == true },
            "Live projection discarded the actual native transcript")
        mic.onUtterance?("我只是说拜拜这个词")
        try require(cancelled == ["foreground-a"] && call.pending.count == 1 && store.isRunning, "Barge-in cancelled work or lost speech")
        let first = prompt; prompt = nil; first?.resume(returning: .object(["stopReason": .string("cancelled")]))
        try await wait("next foreground turn", { prompt != nil && call.pending.isEmpty })
        if let action=store.client.onBotVoiceAction {
            let rejected=await action("foreground-a",call.lifetime,"end","我只是说拜拜这个词")
            try require(rejected["ok"] == .bool(false), "Mentioning a word incorrectly authorized hangup")
            let foreign=await action("foreground-a",UUID().uuidString,"work","交给组里协作处理")
            try require(foreign["state"].string == "expired", "An unrelated scope admitted work")
        }
        delta("知道了，拜拜是个告别词。")
        let second = prompt; prompt = nil; second?.resume(returning: .object(["stopReason": .string("end_turn")]))
        try await wait("ordinary mention completes", { output.lines.count >= 2 })
        output.drain(); call.refresh()
        try require(call.active, "A goodbye word hung up without a native tool")

        let oldAdmission = admission
        mic.onUtterance?("这轮还没收到回复")
        try await wait("silent foreground prompt", { prompt != nil && call.pending.isEmpty })
        mic.onSpeechStart?(); mic.onUtterance?("")
        let beforeLate = output.lines
        delta("首段已经迟到。")
        call.refresh()
        try require(call.caption.isEmpty && !call.visibleTranscript().contains { $0["text"] as? String == "首段已经迟到。" } && output.lines == beforeLate,
            "Cancelled first token leaked into the active call after a blank interjection")
        try require(store.botVoiceTranscript(call).contains { $0["text"] as? String == "首段已经迟到。" }, "Late native item was not archived")
        let cancelledPrompt = prompt; prompt = nil; cancelledPrompt?.resume(returning: .object(["stopReason": .string("cancelled")]))

        // The final-only microphone fallback admits the next turn; the actual
        // native end-call receipt settles before PCM without early hangup.
        mic.onUtterance?("我到站了，回去再聊。")
        try await wait("farewell prompt", { prompt != nil })
        func finish(_ value: JSON, reason: String = "farewell", offset: Int = 0) -> Bool {
            guard case .object(var fields) = value else { return false }
            fields["reason"] = .string(reason)
            fields["toolCallID"] = .string("tool-proof")
            if offset != 0 { fields["inputRevision"] = .number(Double(call.inputRevision) + Double(offset)) }
            return store.client.onVoiceEnding?("foreground-a", .object(fields)) == true
        }
        try require(!finish(oldAdmission) && !finish(admission, reason: "boundary") && !finish(admission, offset: -1),
                    "Stale turn, wrong reason or previous input hung up")
        try require(finish(admission) && !finish(admission), "Expected one native confirmation")
        mic.onSpeechStart?(); mic.onUtterance?("迟到的声音")
        try require(call.ending && !voice.active && call.pending.isEmpty, "Late audio interrupted confirmed farewell")
        delta("好，回头聊。")
        try await wait("farewell PCM queued", { output.lines.count >= 3 })
        let third = prompt; prompt = nil; third?.resume(returning: .object(["stopReason": .string("end_turn")]))
        try await Task.sleep(for: .milliseconds(60)); call.refresh()
        try require(call.active && !output.isDrained, "Call ended before farewell PCM drained")
        output.drain()
        try await wait("native farewell hangs up", { call.phase == .ended && ends == 1 })
        try require(store.isRunning && store.draft == "用户原草稿" && !voice.active, "Hangup changed background work, draft or microphone")
        try require(beginnings.allSatisfy { $0["profile"]?.string == "bot-a" && $0["companionStyle"]?.string == "" }, "Small C persona or wrong Bot profile entered the realtime lane")
        try require(store.botVoiceTranscript(call).filter { ($0["speaker"] as? String) == "user" }.count == 4, "Realtime archive lost exact native inputs")
        let report: [String: Any] = ["passed": true, "controlledTransportAdmissionMS": admissionMS,
            "backgroundStayedBusy": true, "foregroundStreamingAudio": true, "foregroundOnlyBargeIn": true,
            "continuedSpeechKeepsRevision": true, "lateCaptionsAndAudioFenced": true,
            "nativeGoodbyeReceiptAndPCMDrain": true, "wordMentionDoesNotHangup": true, "realTranscriptArchive": true,
            "scope": "Production AppStore/VoiceInput/controller; controlled native transport and PCM sink",
            "unverified": ["physical microphone and speaker", "real provider latency", "long hosted-room conversation"]]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("native-realtime.json"))
        print("PASS: realtime foreground admission \(admissionMS) ms during busy canonical work; streaming, barge-in, native farewell after PCM, archive and drafts")
    }
}

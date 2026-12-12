import AppKit
import PiKit
@testable import Plaude

@MainActor private final class FollowOnMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?, onError: ((String) -> Void)?, onStatus: ((String) -> Void)?, onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?, onSpeechStart: (() -> Void)?, onEndpoint: (() -> Void)?
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}

@main struct CallFollowOnChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let suite = "call-follow-on-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        let prefs = InterfacePreferences(defaults: defaults); prefs.clawdSounds = false; prefs.clawdCallTopics = false
        var held: CheckedContinuation<JSON, Error>?, prompts = [String](), cancels = 0
        let transport = ClawdSessionTransport(request: { method, params, _ in
            if method == "session/new" { return .object(["sessionId": .string(suite)]) }
            if method == "_plaude/companion" { return .object([:]) }
            precondition(method == "session/prompt")
            prompts.append(params["prompt"]!.array[0]["text"].string)
            return try await withCheckedThrowingContinuation { held = $0 }
        }, notify: { _, _ in
            cancels += 1
            let old = held; held = nil
            old?.resume(returning: .object(["stopReason": .string("cancelled")]))
        }, bridge: { operation, _, _ in operation == "call_tasks" ? .array([]) : .null })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index, companionTransport: transport)
        store.isConnected = true; store.sessionID = "main"; store.draft = "保留工作草稿"
        let mic = FollowOnMicrophone(), output = ClawdAudio(preferences: prefs, dryRun: true)
        let call = ClawdCallController(store: store, preferences: prefs,
            voice: VoiceInput(requestMicrophone: { true }, makeSession: { mic }), soundOutput: output)
        defer { call.end(); let old = held; held = nil; old?.resume(returning: .object(["stopReason": .string("cancelled")])) }
        func wait(_ label: String, _ check: () -> Bool) async throws {
            for _ in 0..<600 { if check() { return }; try await Task.sleep(for: .milliseconds(10)) }
            throw RPCError("Timeout: " + label)
        }
        func finishPrompt() {
            let pending = held; held = nil
            pending?.resume(returning: .object(["stopReason": .string("end_turn")]))
        }
        func delta(_ text: String) {
            store.client.onUpdate?(suite, .object(["sessionUpdate": .string("agent_message_chunk"), "content": .object(["type": .string("text"), "text": .string(text)])]))
        }
        call.startText(); try await wait("connected", { call.phase == .connected })
        call.typed = "原来的问题"; call.sendTyped(); try await wait("first request", { held != nil })
        call.enableVoice(); try await wait("microphone", { call.voice.phase == .listening })
        mic.onSpeechStart?()
        precondition(cancels == 1, "Verified barge-in must cancel the native reply before policy processing")
        mic.onPartial?("补充内容")
        let revision = call.controlRevision
        try await wait("dropped once", { cancels == 1 && held == nil })
        mic.onSpeechStart?()
        precondition(call.controlRevision == revision, "A continuation revised the same utterance twice")
        try await Task.sleep(for: .milliseconds(4300))
        precondition(prompts.count == 1 && call.inputActivity == .receiving, "The old Soniox timer replied over ongoing speech")
        mic.onEndpoint?()
        try await Task.sleep(for: .milliseconds(4300))
        precondition(prompts.count == 1 && call.inputActivity == .transcribing, "The native finalization deadline was cut short")
        mic.onUtterance?("补充内容已说完")
        try await wait("combined follow-on", { prompts.count == 2 && held != nil })
        precondition(prompts.last == "原来的问题\n补充内容已说完" && call.active)
        finishPrompt()
        try await wait("prior reply settled", { !call.busy })

        var capture: CheckedContinuation<ClawdCapturedContext, Error>?
        let lateFile = index.appendingPathExtension("png")
        defer {
            capture?.resume(throwing: CancellationError())
            try? FileManager.default.removeItem(at: lateFile)
        }
        store.companionConfiguration = .object(["screenContext": .bool(true)])
        call.captureContext = { try await withCheckedThrowingContinuation { capture = $0 } }
        call.typed = "先看窗口"; call.sendTyped()
        try await wait("optional screen capture", { capture != nil })
        precondition(prompts.count == 2)
        store.companionConfiguration = .null
        mic.onSpeechStart?(); mic.onPartial?("继续说"); mic.onUtterance?("继续说清楚")
        try await wait("follow-on while older screenshot is held", { prompts.count == 3 && held != nil })
        precondition(prompts.last == "先看窗口\n继续说清楚" && cancels == 1 && call.active)
        try Data("late fixture screenshot".utf8).write(to: lateFile)
        let oldCapture = capture; capture = nil
        oldCapture?.resume(returning: .init(file: .init(url: lateFile, block: .null), metadata: .null))
        try await wait("late screenshot removed", { !FileManager.default.fileExists(atPath: lateFile.path) })
        finishPrompt()
        try await wait("newer reply settled", { !call.busy })

        var failedCaptures = 0
        store.companionConfiguration = .object(["screenContext": .bool(true)])
        call.captureContext = {
            failedCaptures += 1
            throw RPCError("Fixture screen capture denied")
        }
        call.typed = "失败时保留草稿"; call.sendTyped()
        try await wait("capture failure preserves the draft", { failedCaptures == 1 && call.typed == "失败时保留草稿" && !call.busy })
        store.companionConfiguration = .null
        call.typed = "接着聊"; call.sendTyped()
        try await wait("next input after a capture failure", { prompts.count == 4 && held != nil })
        precondition(prompts.last == "接着聊" && failedCaptures == 1 && call.active)
        finishPrompt()
        try await wait("recovered reply settled", { !call.busy })

        prefs.clawdSounds = true; prefs.clawdVoice = true; call.toggleSpeaker()
        call.typed = "上一件事"; call.sendTyped()
        try await wait("voiced turn accepted", { prompts.count == 5 && call.showingLiveReply })
        delta("我来回答。")
        try await wait("first voice actually starts", { call.speaking && call.subtitle.hasSuffix("。") })
        let voiceStart = output.onVoiceUnit
        output.onVoiceUnit = nil
        let priorUnits = output.scheduledUnits, priorCancels = cancels
        call.typed = "下一件事"; call.sendTyped()
        precondition(!call.speaking, "The first interruption did not stop audible output")
        try await wait("first interruption opens a new turn", { prompts.count == 6 && call.showingLiveReply })
        precondition(prompts.last == "下一件事" && cancels == priorCancels + 1)
        delta("让我想想。")
        try await wait("new reply is buffered without a playback callback", { output.scheduledUnits > priorUnits && call.subtitle.hasSuffix("。") })
        precondition(!call.speaking)
        mic.onSpeechStart?(); mic.onPartial?("再补一句"); mic.onUtterance?("再补一句")
        try await wait("second interruption remains a follow-on", { prompts.count == 7 && call.showingLiveReply })
        precondition(prompts.last == "下一件事\n再补一句" && cancels == priorCancels + 2, "Stopped audio was treated as playback of the next reply")
        output.onVoiceUnit = voiceStart
        finishPrompt()
        try await wait("second interruption settled", { !call.busy })

        call.typed = "打开页面并填入测试文字"; call.sendTyped()
        try await wait("native operation admitted", { prompts.count == 8 && held != nil })
        store.client.onUpdate?(suite, .object(["sessionUpdate":.string("tool_call"),"toolCallId":.string("native-input"),
            "title":.string("ego_browser"),"status":.string("in_progress"),"rawInput":.object(["action":.string("fill")])]))
        let previousCancels = cancels
        mic.onSpeechStart?()
        precondition(cancels == previousCancels + 1 && call.voice.active)
        mic.onUtterance?("换到第二个标签")
        try await wait("tool interruption continues", { prompts.count == 9 && held != nil })
        precondition(prompts.last == "换到第二个标签" && call.session == suite && call.voice.active)
        precondition(store.companionTranscript(suite).contains { $0.id == "native-input" })
        finishPrompt()
        try await wait("tool interruption settled", { !call.busy })

        var queuedCaptures = 0
        store.companionConfiguration = .object(["screenContext": .bool(true)])
        call.captureContext = {
            queuedCaptures += 1
            throw RPCError("Fixture capture reached")
        }
        call.typed = "先发一条"; call.sendTyped()
        call.typed = "立刻再发一条"; call.sendTyped()
        try await wait("current queued reply reaches capture", { call.typed == "立刻再发一条" && !call.busy })
        precondition(queuedCaptures == 1, "A queued reply requested optional capture after it was superseded")
        precondition(store.sessionID == "main" && store.draft == "保留工作草稿")
        print("PASS: immediate cancellation, consecutive interruptions, original Eidolon follow-on, held or superseded capture, capture failure recovery and independent work draft; no device/model calls")
    }
}

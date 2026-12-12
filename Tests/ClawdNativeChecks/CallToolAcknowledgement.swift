import AppKit
import PiKit
@testable import Plaude

@MainActor private final class AcknowledgementMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?, onError: ((String) -> Void)?, onStatus: ((String) -> Void)?, onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?, onSpeechStart: (() -> Void)?, onEndpoint: (() -> Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}

/// Actual controller/ACP projection and native PCM scheduler, with held tool
/// work. No model, microphone capture, audible device or external UI is used.
@main struct CallToolAcknowledgementChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let suite = "plaude.tool-ack." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.clawdSounds = true; preferences.clawdVoice = true
        preferences.clawdSoundVolume = 0.35; preferences.clawdCallTopics = false

        var gate = ClawdToolAcknowledgement(language: "zh")
        gate.userSpoke("请帮我打开客户端，搜索一首歌")
        precondition(gate.language == "zh")
        precondition(gate.candidate(turn: "one", at: 0) == "我来弄。")
        gate.didPlay(turn: "one", at: 0)
        precondition(gate.candidate(turn: "one", at: 500) == nil, "Long tool work repeated its courtesy")
        precondition(gate.candidate(turn: "two", at: 29) == nil, "A follow-up immediately repeated the courtesy")
        gate.userSpoke("Please open the application and search for a song")
        precondition(gate.language == "en" && gate.candidate(turn: "two", at: 31) == "One moment.")
        gate.userSpoke("アプリを開いて曲を探してください")
        precondition(gate.language == "ja")
        gate.userSpoke("现在切回中文，帮我打开这个应用")
        precondition(gate.language == "zh", "The preceding language leaked into the new utterance")
        gate.userSpoke("Bilibili")
        precondition(gate.language == "zh", "An isolated app name changed the conversation language")
        gate.userSpoke("Por favor, abre la aplicación y busca una canción en español.")
        precondition(gate.candidate(turn: "unsupported", at: 100) == nil, "An unsupported language fell back to a mismatched voice courtesy")

        var rows = [[String: Any]]()
        let audio = ClawdAudio(preferences: preferences, dryRun: true); audio.setShown(true)
        let speech = ClawdSpeechPlayback(audio: audio, preferences: preferences)
        for language in ["zh", "en", "ja"] {
            for phrase in ClawdToolAcknowledgement.phrases(for: language) {
                let original = await withCheckedContinuation { continuation in
                    ClawdPhonemizer.shared.units(phrase, language: language) { continuation.resume(returning: $0) }
                }
                let cached = ClawdToolAcknowledgement.prepared(phrase, language: language)!
                func signature(_ unit: ClawdSpeechUnit) -> String {
                    "\(unit.at)|\(unit.key)|\(unit.tone)|\(unit.stress)|\(unit.weak)|\(unit.position)|\(unit.count)|\(unit.ending)|\(unit.language)"
                }
                precondition(original.map(signature) == cached.map(signature), "Cached phrase diverged from the original phonemizer: \(phrase)")
                speech.begin("")
                let before = audio.scheduledUnits, start = ProcessInfo.processInfo.systemUptime
                precondition(speech.acknowledge(phrase, language: language))
                let schedulingMS = (ProcessInfo.processInfo.systemUptime - start) * 1000
                precondition(audio.scheduledUnits == before + cached.count, "Courtesy queued a pronunciation request instead of scheduling cached units")
                speech.stop()
                rows.append(["language": language, "units": cached.count, "scheduleMS": schedulingMS, "originalUnitsMatch": true])
            }
        }
        speech.begin("")
        precondition(!speech.acknowledge("not cached", language: "en"), "A cache miss started synthesis")
        speech.begin("正文正在准备。")
        precondition(!speech.acknowledge("我来弄。", language: "zh"), "Courtesy stole the live prose synthesis slot")
        speech.stop()
        preferences.clawdSounds = false
        precondition(!speech.acknowledge("我来弄。", language: "zh"))
        preferences.clawdSounds = true; preferences.clawdVoice = false
        precondition(!speech.acknowledge("我来弄。", language: "zh"))
        preferences.clawdVoice = true; preferences.clawdSoundVolume = 0
        precondition(!speech.acknowledge("我来弄。", language: "zh"))
        preferences.clawdSoundVolume = 0.35
        precondition(speech.acknowledge("我来弄。", language: "zh"))
        speech.append("正文来了。")
        precondition(!speech.isAcknowledging, "Model prose waited for the courtesy to finish")
        speech.reveal(0..<6); speech.flush()
        try await Task.sleep(for: .milliseconds(200))
        speech.stop()
        var lateAudio = 0; audio.onVoiceUnit = { lateAudio += 1 }
        speech.begin(""); precondition(speech.acknowledge("On it.", language: "en"))
        speech.stop()
        try await Task.sleep(for: .milliseconds(250))
        precondition(lateAudio == 0, "A cancelled courtesy emitted late audio")

        var held: CheckedContinuation<JSON, Error>?
        let transport = ClawdSessionTransport(request: { method, _, _ in
            if method == "session/new" { return .object(["sessionId": .string(suite)]) }
            if method == "_plaude/companion" { return .object([:]) }
            precondition(method == "session/prompt")
            return try await withCheckedThrowingContinuation { held = $0 }
        }, notify: { _, _ in
            let old = held; held = nil; old?.resume(returning: .object(["stopReason": .string("cancelled")]))
        }, bridge: { operation, _, _ in operation == "call_tasks" ? .array([]) : .null })
        let index = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer { try? FileManager.default.removeItem(at: index) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index, companionTransport: transport)
        store.isConnected = true; store.sessionID = "main"; store.draft = "保留工作草稿"
        let mic = AcknowledgementMicrophone(), output = ClawdAudio(preferences: preferences, dryRun: true)
        let call = ClawdCallController(store: store, preferences: preferences,
            voice: VoiceInput(requestMicrophone: { true }, makeSession: { mic }), soundOutput: output)
        defer { call.end(); let old = held; held = nil; old?.resume(returning: .object(["stopReason": .string("cancelled")])) }
        func wait(_ label: String, _ predicate: () -> Bool) async throws {
            for _ in 0..<600 { if predicate() { return }; try await Task.sleep(for: .milliseconds(10)) }
            throw RPCError("Timeout: " + label)
        }
        func tool(_ id: String, status: String = "in_progress", action: String = "focus_app") {
            store.client.onUpdate?(suite, .object(["sessionUpdate": .string("tool_call"), "toolCallId": .string(id), "title": .string("clawd_control_computer"), "status": .string(status), "rawInput": .object(["action": .string(action), "app": .string("Synthetic App")])]))
        }
        func delta(_ text: String) {
            store.client.onUpdate?(suite, .object(["sessionUpdate": .string("agent_message_chunk"), "content": .object(["type": .string("text"), "text": .string(text)])]))
        }
        call.startText(); try await wait("text connected", { call.phase == .connected })
        call.typed = "文字模式里打开应用"; call.sendTyped()
        try await wait("text-only turn", { held != nil && call.showingLiveReply })
        tool("text-operation")
        try await Task.sleep(for: .milliseconds(100))
        precondition(output.scheduledUnits == 0, "Text-only work emitted a courtesy")
        let textComplete = held; held = nil; textComplete?.resume(returning: .object(["stopReason": .string("end_turn")]))
        try await wait("text work settled", { !call.busy })
        call.enableVoice(); try await wait("voice ready", { call.voice.phase == .listening })
        call.typed = "帮我打开应用并搜索歌曲"; call.sendTyped()
        try await wait("held tool turn", { held != nil && call.showingLiveReply })
        tool("read-only-observation", status: "pending", action: "capture")
        try await Task.sleep(for: .milliseconds(100))
        precondition(output.scheduledUnits == 0, "A simple observation emitted an operation courtesy")
        call.toggleSpeaker(); tool("muted-operation")
        try await Task.sleep(for: .milliseconds(100))
        precondition(output.scheduledUnits == 0, "Speaker-muted work emitted a courtesy")
        call.toggleSpeaker()
        let started = ProcessInfo.processInfo.systemUptime
        tool("first-operation", status: "pending") // Real Pi tool.start's projected status.
        try await wait("immediate cached courtesy", { call.speaking && output.scheduledUnits > 0 })
        let firstVoiceMS = (ProcessInfo.processInfo.systemUptime - started) * 1000
        precondition(held != nil && call.replying && call.subtitle.isEmpty, "Courtesy waited for the result or fabricated model text")
        let courtesyUnits = output.scheduledUnits
        for i in 0..<6 { tool("step-\(i)", action: "click") }
        delta("[EMO happy]")
        try await Task.sleep(for: .milliseconds(200))
        precondition(output.scheduledUnits == courtesyUnits, "Each tool repeated the courtesy")
        precondition(call.expression == .neutral, "Courtesy offsets advanced an unspoken model expression")
        delta("打开了。")
        try await wait("ordinary prose", { call.subtitle.contains("打开") && output.scheduledUnits > courtesyUnits })
        let complete = held; held = nil; complete?.resume(returning: .object(["stopReason": .string("end_turn")]))
        try await wait("ordinary voice drained", { !call.busy && !call.speaking })
        call.typed = "继续搜下一首"; call.sendTyped()
        try await wait("next turn", { held != nil && call.showingLiveReply })
        let beforeFollowup = output.scheduledUnits
        tool("followup-operation")
        try await Task.sleep(for: .milliseconds(150))
        precondition(output.scheduledUnits == beforeFollowup, "Follow-up work immediately repeated a courtesy")
        let stopped = output.cancellations
        mic.onSpeechStart?()
        precondition(output.cancellations > stopped && !call.speaking && call.inputActivity == .receiving)
        try await wait("interruption cancels the real tool owner", { held == nil })
        tool("obsolete-operation")
        try await Task.sleep(for: .milliseconds(150))
        precondition(output.scheduledUnits == beforeFollowup, "A stale tool spoke over the user")
        call.end(); tool("after-hangup")
        try await Task.sleep(for: .milliseconds(150))
        precondition(output.scheduledUnits == beforeFollowup && !call.voice.active)
        precondition(store.sessionID == "main" && store.draft == "保留工作草稿")

        // Fresh owners make the courtesy actually play in each exit case;
        // the preceding follow-up cooldown must not mask a cancellation bug.
        var exitRows = [[String: Any]]()
        for exitMode in ["barge-in", "hangup", "text", "speaker-mute"] {
            let sid = suite + "-" + exitMode
            var pending: CheckedContinuation<JSON, Error>?, cancelCount = 0
            let heldTransport = ClawdSessionTransport(request: { method, _, _ in
                if method == "session/new" { return .object(["sessionId": .string(sid)]) }
                if method == "_plaude/companion" { return .object([:]) }
                return try await withCheckedThrowingContinuation { pending = $0 }
            }, notify: { _, _ in
                cancelCount += 1
                let old = pending; pending = nil; old?.resume(returning: .object(["stopReason": .string("cancelled")]))
            }, bridge: { operation, _, _ in operation == "call_tasks" ? .array([]) : .null })
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(sid + ".json")
            defer { try? FileManager.default.removeItem(at: path) }
            let owner = AppStore(starting: false, defaults: defaults, sessionIndexURL: path, companionTransport: heldTransport)
            owner.isConnected = true
            let microphone = AcknowledgementMicrophone(), sound = ClawdAudio(preferences: preferences, dryRun: true)
            let activeCall = ClawdCallController(store: owner, preferences: preferences,
                voice: VoiceInput(requestMicrophone: { true }, makeSession: { microphone }), soundOutput: sound)
            activeCall.startText(); try await wait("\(exitMode) connect", { activeCall.phase == .connected })
            activeCall.enableVoice(); try await wait("\(exitMode) microphone", { activeCall.voice.phase == .listening })
            activeCall.typed = "帮我打开应用搜索内容"; activeCall.sendTyped()
            try await wait("\(exitMode) owned turn", { pending != nil && activeCall.showingLiveReply })
            owner.client.onUpdate?(sid, .object(["sessionUpdate": .string("tool_call"), "toolCallId": .string("active-courtesy"), "title": .string("clawd_control_computer"), "status": .string("in_progress"), "rawInput": .object(["action": .string("focus_app"), "app": .string("Synthetic App")])]))
            try await wait("\(exitMode) courtesy playing", { activeCall.speaking && sound.scheduledUnits > 0 })
            let units = sound.scheduledUnits, cancellations = sound.cancellations, lifetime = activeCall.lifetime
            let stopAt = ProcessInfo.processInfo.systemUptime
            switch exitMode {
            case "barge-in": microphone.onSpeechStart?()
            case "hangup": activeCall.end()
            case "text": activeCall.useText()
            default: activeCall.toggleSpeaker()
            }
            let synchronousStopMS = (ProcessInfo.processInfo.systemUptime - stopAt) * 1000
            precondition(!activeCall.speaking && sound.cancellations > cancellations, "\(exitMode) failed to synchronously stop the active courtesy")
            if exitMode == "barge-in" || exitMode == "hangup" {
                try await wait("\(exitMode) native owner cancelled", { cancelCount == 1 && pending == nil })
            } else {
                precondition(pending != nil && activeCall.active && activeCall.lifetime == lifetime, "A medium/mute switch discarded the actual work")
            }
            try await Task.sleep(for: .milliseconds(250))
            precondition(sound.scheduledUnits == units && !activeCall.speaking, "\(exitMode) let a late courtesy callback speak")
            exitRows.append(["mode": exitMode, "courtesyWasPlaying": true, "synchronousStopMS": synchronousStopMS,
                             "realToolCancelled": cancelCount == 1, "noLateAudio": true])
            activeCall.end()
            let old = pending; pending = nil; old?.resume(returning: .object(["stopReason": .string("cancelled")]))
        }

        let folder = URL(fileURLWithPath: "Artifacts/call-tool-acknowledgement-20261116")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let report: [String: Any] = ["passed": true, "phrases": rows, "activeCourtesyExitCases": exitRows, "toolStartToFirstVoiceMS": firstVoiceMS,
            "oneCourtesyForMultipleTools": true, "followupCooldown": true, "bodyPreemptsCourtesy": true,
            "interruptionAndHangupFence": true, "textAndMutePolicy": true, "courtesyCannotAdvanceModelOffsets": true,
            "interruptionCancelsRealTool": true, "modelRequests": 0, "microphoneCaptured": false, "audibleDeviceOpened": false]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("native.json"))
        print("PASS: original cached zh/en/ja units; synchronous native voice scheduling; no prefetch/live-synthesis contention; one courtesy for real tool work; body priority; follow-up cooldown; interruption/hangup/stale callbacks fenced; no device/model")
    }
}

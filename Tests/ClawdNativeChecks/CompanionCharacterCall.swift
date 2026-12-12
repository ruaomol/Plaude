import AppKit
import PiKit
@testable import Plaude

@MainActor
private final class FixtureMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?
    var onSpeechStart: (() -> Void)?
    var onEndpoint: (() -> Void)?

    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}

@main
struct CompanionCharacterCallChecks {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await run()
                application.terminate(nil)
            } catch {
                fputs("FAIL: \(error)\n", stderr)
                exit(1)
            }
        }
        application.run()
    }

    @MainActor static func run() async throws {
        let arguments = CommandLine.arguments
        let selected = arguments.firstIndex(of: "--character").flatMap { index in
            arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
        } ?? "iroha"
        guard let character = CompanionCallCharacter(rawValue: selected) else {
            throw RPCError("Unknown character: " + selected)
        }
        let greeting: String
        switch character {
        case .iroha: greeting = "はい、聞いてますよ、先輩。"
        case .yukino: greeting = "ええ、聞いているわ。"
        case .yui: greeting = "うん、聞いてるよ！"
        }
        let suite = "character-call-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let index = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: index)
        }
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.clawdSounds = true
        preferences.clawdVoice = true
        preferences.clawdCallTopics = false
        var held: CheckedContinuation<JSON, Error>?
        var creations: [[String: JSON]] = []
        var preparations: [[String: JSON]] = []
        var admissions: [[String: JSON]] = []
        var prompts: [String] = []
        var cancellations = 0
        let transport = ClawdSessionTransport(request: { method, params, _ in
            switch method {
            case "session/new":
                creations.append(params)
                return .object(["sessionId": .string(suite)])
            case "_plaude/companion":
                preparations.append(params)
                return .object([:])
            case "session/prompt":
                prompts.append(params["prompt"]?.array.first?["text"].string ?? "")
                return try await withCheckedThrowingContinuation { held = $0 }
            default:
                throw RPCError("Unexpected fixture request: " + method)
            }
        }, notify: { _, _ in
            cancellations += 1
            let old = held
            held = nil
            old?.resume(returning: .object(["stopReason": .string("cancelled")]))
        }, bridge: { operation, _, fields in
            if operation == "begin" { admissions.append(fields) }
            return operation == "call_tasks" ? .array([]) : .null
        })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index,
                             companionTransport: transport)
        store.isConnected = true
        store.sessionID = "work"
        store.draft = "工作草稿"
        let microphone = FixtureMicrophone()
        let voice = VoiceInput(requestMicrophone: { true }, makeSession: { microphone })
        let audio = ClawdAudio(preferences: preferences, dryRun: true)
        let call = ClawdCallController(store: store, preferences: preferences, voice: voice, soundOutput: audio)
        defer {
            call.end()
            let old = held
            held = nil
            old?.resume(returning: .object(["stopReason": .string("cancelled")]))
        }

        func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
            if !condition() { throw RPCError(message) }
        }
        func wait(_ label: String, seconds: Double = 8, until condition: () -> Bool) async throws {
            let deadline = ProcessInfo.processInfo.systemUptime + seconds
            while ProcessInfo.processInfo.systemUptime < deadline {
                if condition() { return }
                if call.characterSpeechUnavailable { throw RPCError("Voice process failed while waiting for " + label) }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw RPCError("Timed out waiting for \(label) (\(call.error ?? "no call error"))")
        }
        func delta(_ text: String) {
            store.client.onUpdate?(suite, .object([
                "sessionUpdate": .string("agent_message_chunk"),
                "content": .object(["type": .string("text"), "text": .string(text)])
            ]))
        }

        call.start(character: character)
        try await wait("greeting") { call.phase == .connected && voice.phase == .listening && held != nil }
        let lifetime = call.lifetime
        try require(creations.count == 1, "Expected one native session")
        let context = creations[0]["_meta"]?["plaude"]
        try require(context?["call_character"].string == selected && context?["callLifetime"].string == lifetime,
                    "Creation lost the role or call lifetime")
        try require(store.companionCallCharacter(suite) == character, "Session lost the role")

        delta("<ja>[EMO amused]" + greeting.dropLast())
        try await Task.sleep(for: .milliseconds(200))
        try require(!call.speaking && call.subtitle.isEmpty, "An incomplete Japanese sentence triggered output")
        let japaneseAt = ProcessInfo.processInfo.systemUptime
        delta(String(greeting.suffix(1)))
        try await wait("Japanese speech before its tag closes", seconds: 31) { call.speaking }
        let greetingMS = (ProcessInfo.processInfo.systemUptime - japaneseAt) * 1000
        try await wait("the expression of the first sentence when it starts playing") { call.expression == .amused }
        try require(call.subtitle.isEmpty, "Japanese or control tags leaked into Chinese captions")
        delta("</ja><zh>嗯，我在听。")
        try await wait("complete Chinese sentence before the closing tag") { call.subtitle == "嗯，我在听。" }
        delta("先輩は元気ですか？</zh>")
        try await Task.sleep(for: .milliseconds(120))
        try require(call.subtitle == "嗯，我在听。", "Japanese text inside the caption lane reached the call")

        let stoppedAt = ProcessInfo.processInfo.systemUptime
        let priorStops = audio.cancellations
        microphone.onSpeechStart?()
        let stopMS = (ProcessInfo.processInfo.systemUptime - stoppedAt) * 1000
        try require(!call.speaking && audio.cancellations > priorStops && cancellations == 1,
                    "Speech admission did not synchronously stop audio and cancel the active turn")
        delta("<ja>これは古い声です。</ja><zh>上一轮迟到的字幕。</zh>")
        try await Task.sleep(for: .milliseconds(350))
        try require(!call.speaking && !call.subtitle.contains("迟到"), "Retired output resumed after interruption")

        let followOn = "接着聊好吗"
        microphone.onPartial?(followOn)
        microphone.onUtterance?(followOn)
        try await wait("follow-on admission") { prompts.count == 2 && held != nil }
        try require(prompts.last == followOn, "Greeting was incorrectly merged with the user's input")
        try require(admissions.count == 2 && admissions.allSatisfy {
            $0["call_character"]?.string == selected && $0["callLifetime"]?.string == lifetime
        }, "Turn admission lost the original call role or lifetime")
        try require(preparations.count == 2 && preparations.allSatisfy {
            $0["lifetime"]?.string == lifetime && $0["medium"]?.string == "voice"
        }, "Model preparation lost the native call binding")

        if ClawdCallStageAssets.installed {
            try require(admissions.last?["callWardrobe"] == .bool(true), "Turn omitted the installed wardrobe")
            let observation = ClawdDesktopObservation(token: store.companionControlToken)
            observation.applyWardrobe = { call.applyVoiceOutfit($0) }
            let directory = ClawdDesktopObservation.channelPath(token: store.companionControlToken).deletingLastPathComponent()
            let request = directory.appendingPathComponent("wardrobe.json")
            let ack = directory.appendingPathComponent("wardrobe.ack")
            defer {
                observation.applyWardrobe = nil
                try? FileManager.default.removeItem(at: directory)
            }
            func wardrobe(_ expected: String, outfit: ClawdCallOutfit? = nil, changes: [String: JSON] = [:]) async throws {
                let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
                let admission = admissions.last!
                var event: [String: JSON] = [
                    "token": .string(store.companionControlToken), "nonce": .string(nonce),
                    "at": .number(Date.now.timeIntervalSince1970),
                    "sessionID": .string(suite), "character": .string(selected),
                    "outfit": .string("seihuku"), "turnToken": admission["companionTurnToken"]!,
                    "inputRevision": admission["companionInputRevision"]!, "ordinal": admission["ordinal"]!,
                    "lifetime": .string(lifetime)
                ]
                event.merge(changes) { _, change in change }
                try JSONEncoder().encode(JSON.object(event)).write(to: request, options: .atomic)
                try await wait("native wardrobe receipt", seconds: 1.4) {
                    guard let data = try? Data(contentsOf: ack),
                          let result = try? JSONDecoder().decode(JSON.self, from: data) else { return false }
                    return result["nonce"].string == nonce && result["lifetime"] == event["lifetime"] &&
                        result["status"].string == expected && result["outfit"] == (outfit.map { .string($0.rawValue) } ?? .null)
                }
            }
            try await wardrobe("stale", changes: ["lifetime": .string("previous-call")])
            try await wardrobe("stale", changes: ["inputRevision": .number(-1)])
            try await wardrobe("stale", changes: ["character": .string("clawd")])
            try await wardrobe("unavailable", changes: ["outfit": .string("unknown")])
            try require(preferences.callOutfit(for: character) == .casual, "Invalid wardrobe request changed the outfit")
            try await wardrobe("selected", outfit: .uniform)
            try require(preferences.callOutfit(for: character) == .uniform && call.character == character &&
                        call.lifetime == lifetime && prompts.count == 2 && cancellations == 1,
                        "Native wardrobe application interrupted or replaced the call turn")
            try await wardrobe("already_selected", outfit: .uniform)
            try await wardrobe("selected", outfit: .casual, changes: ["outfit": .string("other")])
            try require(preferences.callOutfit(for: character) == .casual, "Generic wardrobe request did not change to the other outfit")
        }

        let followOnAt = ProcessInfo.processInfo.systemUptime
        delta("<ja>もちろんですよ。</ja><zh>当然可以呀。</zh>")
        try await wait("new Japanese speech and Chinese caption") { call.speaking && call.subtitle == "当然可以呀。" }
        let followOnMS = (ProcessInfo.processInfo.systemUptime - followOnAt) * 1000
        let active = held
        held = nil
        active?.resume(returning: .object(["stopReason": .string("end_turn")]))
        try await wait("settled follow-on") { !call.busy && !call.speaking }
        try require(call.active && store.draft == "工作草稿" && store.sessionID == "work",
                    "Call interaction disturbed the working conversation")

        func finishReply() {
            let active = held
            held = nil
            active?.resume(returning: .object(["stopReason": .string("end_turn")]))
        }
        func switchReceipt(character: String, stale: Bool = false) {
            let fields = admissions.last!
            let receipt: [String: JSON] = [
                "turnToken": fields["companionTurnToken"]!,
                "lifetime": stale ? .string(UUID().uuidString) : fields["callLifetime"]!,
                "inputRevision": fields["companionInputRevision"]!,
                "ordinal": fields["ordinal"]!,
                "character": .string(character),
                "toolCallID": .string("switch")
            ]
            store.client.onUpdate?(suite, .object([
                "sessionUpdate": .string("agent_message_chunk"),
                "content": .object(["type": .string("text"), "text": .string("")]),
                "_meta": .object(["plaude": .object(["callSwitch": .object(receipt)])])
            ]))
        }
        let next = character == .yui ? CompanionCallCharacter.iroha : .yui
        microphone.onSpeechStart?()
        microphone.onUtterance?("找另一个人过来接着聊。")
        try await wait("switch request") { prompts.count == 3 && held != nil }
        switchReceipt(character: next.rawValue, stale: true)
        try require(call.character == character, "An old call changed the speaker")
        switchReceipt(character: next.rawValue)
        try await wait("new skin before old response closes") { call.character == next }
        try require(call.artwork("clawd-call-listening.svg").path.contains("Uniform"), "New skin asset was unavailable")
        finishReply()
        try await wait("one voice handoff") { prompts.count == 4 && held != nil }
        try require(prompts.last == CompanionDialogue.callHandoff &&
                    admissions.last?["call_handoff"] == .bool(true) &&
                    admissions.last?["call_character"] == .string(next.rawValue), "The wrong speaker got the handoff")
        delta("<ja>うん、聞いてるよ！</ja><zh>嗯，我在听呢！</zh>")
        try await wait("new Japanese voice and caption", seconds: 31) { call.speaking && call.subtitle == "嗯，我在听呢！" }

        let stopsOnSwitch = audio.cancellations
        call.selectCharacter(nil)
        try require(!call.speaking && audio.cancellations > stopsOnSwitch, "Manual switch did not cut the previous voice")
        try await wait("manual switch handoff") { prompts.count == 5 && held != nil }
        try require(admissions.last?["call_character"] == .string("clawd"), "Could not switch back to Small C")
        microphone.onSpeechStart?()
        microphone.onUtterance?("刚才那段接着说。")
        try await wait("barge into handoff") { prompts.count == 6 && held != nil }
        try require(prompts.last == "刚才那段接着说。", "Handoff instruction entered the user's turn")
        delta("好，接着刚才那句说。")
        try await wait("Small C resumes in its original voice") { call.speaking || call.subtitle.contains("接着") }
        microphone.onSpeechStart?()
        try require(!call.speaking && voice.phase == .listening && call.lifetime == lifetime &&
                    creations.count == 1 && store.draft == "工作草稿", "Switching broke duplex or created another session")
        let projected = store.companionTranscript(suite).filter { $0.kind == .assistant }.map(\.text).joined(separator: "\n")
        try require(!projected.contains("<ja>") && projected.contains("嗯，我在听"), "Mixed-role history lost the Chinese caption")

        let report: [String: Any] = [
            "passed": true,
            "character": selected,
            "japaneseBeforeCaption": true,
            "greetingTextToVoiceScheduledMS": greetingMS,
            "followOnTextToVoiceScheduledMS": followOnMS,
            "speechAdmissionToStopReturnMS": stopMS,
            "cancelledTurns": cancellations,
            "lateAudioAndCaptionRejected": true,
            "oneSessionAndLifetime": true,
            "naturalAndManualHandoffs": true,
            "bargeIntoHandoff": true,
            "actualLocalSynthesis": true,
            "physicalMicrophone": false,
            "physicalSpeaker": false,
            "livePi": false
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        if let flag = CommandLine.arguments.firstIndex(of: "--report"),
           CommandLine.arguments.indices.contains(flag + 1) {
            try data.write(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
        }
        print(String(decoding: data, as: UTF8.self))
    }
}

import AppKit
import PiKit
@testable import Plaude

@MainActor private final class RecordMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?, onError: ((String) -> Void)?, onStatus: ((String) -> Void)?, onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?, onSpeechStart: (() -> Void)?, onEndpoint: (() -> Void)?
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}
@MainActor private final class RecordSpeaker: BotVoiceOutput {
    var onSpeaking: ((Bool, String) -> Void)?, onLevel: ((Float) -> Void)?, onError: ((String) -> Void)?
    func enqueue(_ text: String, speaker: String) {}
    func stop() {}
    func setMuted(_ muted: Bool) {}
}
@main struct BotVoiceOwnershipChecks {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); NSApp.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }
        NSApp.run()
    }
    @MainActor static func run() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-voice-record-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "plaude.voice-ownership." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        func require(_ value: Bool, _ message: String) throws { if !value { throw RPCError(message) } }
        func wait(_ name: String, _ condition: () -> Bool) async throws {
            for _ in 0..<200 { if condition() { return }; try await Task.sleep(for: .milliseconds(20)) }
            throw RPCError("Timeout: " + name)
        }
        var prompts: [String: CheckedContinuation<JSON, Error>] = [:], sends = 0, foregroundIndex = 0
        let transport = ClawdSessionTransport(request: { method, fields, _ in
            if method == "_plaude/bot_voice" {
                if fields["action"]?.string == "end" { return .object([:]) }
                foregroundIndex += 1
                return .object(["sessionId": .string("foreground-" + String(foregroundIndex))])
            }
            if method == "session/prompt" { return try await withCheckedThrowingContinuation { prompts[fields["sessionId"]!.string] = $0 } }
            if method == "session/load" { return .object([:]) }
            throw RPCError("Unexpected route " + method)
        }, notify: { _, _ in }, bridge: { _, _, _ in .object([:]) })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"), companionTransport: transport)
        defer { store.shutdown(); for prompt in prompts.values { prompt.resume(returning: .object(["stopReason": .string("cancelled")])) } }
        let bots: [JSON] = ["a", "b"].map { id in .object(["id": .string("bot-" + id), "name": .string("Bot " + id), "sessionID": .string("canonical-" + id), "workspace": .string(folder.path), "revision": .string("r1")]) }
        var events: [JSON] = [], members = ["bot-a", "bot-b"], roomBusy = false
        store.botTransport = { fields in
            if fields["action"]?.string == "message" {
                sends += 1
                events.append(.object(["event_id": fields["request_id"] ?? .null, "kind": .string("message.user"), "payload": .object(["text": fields["text"] ?? .null])]))
                return .object(["event_id": fields["request_id"] ?? .null])
            }
            return .object(["bots": .array(bots), "rooms": .array([.object(["id": .string("room"), "name": .string("Team"), "leadID": .string("bot-a"), "memberIDs": .array(members.map(JSON.string)), "revision": .string("room-r1")])]), "tasks": .array([]), "links": .array([]), "activity": .array([]),
                "roomLogs": .object(["room": .object(["events": .array(events)])]), "roomStates": .object(["room": .object(["driver_status": .object(["working": .bool(roomBusy)])])])])
        }
        store.isConnected = true; await store.refreshBotTeam()
        store.newConversation(.bot); store.sessionID = "canonical-a"; store.transcript.user("Typed history"); store.transcript.endTurn(); store.draft = "Protected draft"
        await store.openBot("bot-a")
        let target = BotVoiceTarget.coworker(id: "bot-a", session: "canonical-a")
        let mic = RecordMicrophone(), voice = VoiceInput(requestMicrophone: { true }, makeSession: { mic })
        let call = BotVoiceController(store: store, target: target, voice: voice, output: RecordSpeaker())
        store.botVoice = call; call.start()
        try await wait("capture", { call.phase == .active })
        mic.onUtterance?("一句语音")
        try await wait("foreground ingress", { prompts["foreground-1"] != nil })
        store.client.onUpdate?("foreground-1", .object(["sessionUpdate": .string("agent_message_chunk"), "messageId": .string("voice-a"), "content": .object(["type": .string("text"), "text": .string("我在。")])]))
        var projection = store.botCallProjection(session: "canonical-a", items: store.transcript.items, decision: false)
        call.refresh()
        projection = store.botCallProjection(session: "canonical-a", items: store.transcript.items, decision: false)
        try require(projection.suppressed.isEmpty && store.botVoiceTranscript(call).count == 2, "Foreground archive altered canonical history or lost native lines")
        call.end()
        projection = store.botCallProjection(session: "canonical-a", items: store.transcript.items, decision: false)
        try require(projection.records.count == 1 && projection.records[0]["endedAt"] is Double, "Hangup did not persist one ended call record")
        store.client.onUpdate?("canonical-a", .object(["sessionUpdate": .string("tool_call"), "toolCallId": .string("actual-execution"), "title": .string("write_file"), "status": .string("in_progress")]))
        store.client.onUpdate?("canonical-a", .object(["sessionUpdate": .string("agent_message_chunk"), "messageId": .string("result-a"), "content": .object(["type": .string("text"), "text": .string("任务结果。")])]))
        projection = store.botCallProjection(session: "canonical-a", items: store.transcript.items, decision: false)
        try require(projection.suppressed.isEmpty, "Work after hangup was folded into voice conversation")
        prompts.removeValue(forKey: "foreground-1")?.resume(returning: .object(["stopReason": .string("end_turn")]))
        try await wait("turn settled", { !store.isRunning && !store.isSubmitting })
        let oldCount = store.transcript.items.count
        do { try await store.submitBotVoiceInput("stale", revision: 1, target: target, owner: call.owner, lifetime: call.lifetime); throw RPCError("Ended lifetime admitted input") } catch is CancellationError {}
        try require(store.transcript.items.count == oldCount && store.draft == "Protected draft", "Ended admission changed canonical transcript/draft")
        store.openBotRoom("room"); await store.refreshBotTeam()
        let groupMic = RecordMicrophone(), groupVoice = VoiceInput(requestMicrophone: { true }, makeSession: { groupMic })
        let groupTarget = BotVoiceTarget.room(id: "room", members: members)
        let group = BotVoiceController(store: store, target: groupTarget, voice: groupVoice, output: RecordSpeaker())
        store.botVoice = group; group.start(); try await wait("room capture", { group.phase == .active })
        groupMic.onUtterance?("同事们好")
        try await wait("room foreground native ingress", { group.pending.isEmpty && prompts["foreground-2"] != nil })
        events.append(.object(["event_id": .string("room-answer"), "kind": .string("message.member"), "payload": .object(["member_id": .string("bot-b"), "text": .string("真实后台结果。")])]))
        await store.refreshBotTeam()
        let roomProjection = store.botRoomSurfaceSnapshot()
        try require(store.botVoiceTranscript(group).contains { ($0["text"] as? String) == "同事们好" }, "Hosted-room polling erased foreground call archive")
        try require((roomProjection["suppressedItemIDs"] as? [String] ?? []).isEmpty, "Hosted room did not use native discussion event identity")
        roomBusy = true; await store.refreshBotTeam(); groupMic.onUtterance?("尚未发出的补充")
        try require(group.pending.count == 1, "Busy room discarded voice draft")
        let owner = store.profile
        store.profile = "different-owner"
        try require(!group.active && !groupVoice.active, "Profile change retained old microphone lifetime")
        try require((store.botRoomSurfaceSnapshot()["callRecords"] as? [[String: Any]])?.isEmpty == true, "Old profile call record leaked")
        do { try await store.submitBotVoiceInput("late", revision: 1, target: groupTarget, owner: owner, lifetime: group.lifetime); throw RPCError("Stale profile admitted room input") } catch is CancellationError {}
        try require(sends == 0, "Stale profile submitted hosted work")
        store.profile = owner; store.openBotRoom("room")
        try require(store.draft.contains("尚未发出的补充"), "Profile switch lost pending voice draft")
        members = ["bot-a"]; await store.refreshBotTeam()
        do { try await store.submitBotVoiceInput("wrong members", revision: 1, target: groupTarget, owner: owner, lifetime: group.lifetime); throw RPCError("Old roster admitted room input") } catch is CancellationError {}
        print("PASS: production AppStore voice ingress, exact call grouping, post-hangup task visibility, ended/stale profile/lifetime/room guards and unsent draft preservation; controlled transport and microphone")
    }
}

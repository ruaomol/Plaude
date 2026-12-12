import AppKit
import PiKit
@testable import Plaude

@main struct CallProjectionLatencyChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let suite = "local.plaude.call-projection." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let folder = URL(fileURLWithPath: "Artifacts/call-latency-20261115")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite) }
        let ids = (0..<64).map { "latency-history-\($0)" }, target = "latency-active-call"
        var metadata = Dictionary(uniqueKeysWithValues: ids.map { ($0, SessionMetadata(mode: .chat, cwd: "/tmp", realtimeCall: true)) })
        metadata[target] = SessionMetadata(mode: .chat, cwd: "/tmp", realtimeCall: true)
        defaults.set(true, forKey: "independentRuntimeV1")
        defaults.set(try JSONEncoder().encode(metadata), forKey: "sessionMetadata")
        weak var weakStore: AppStore?
        let transport = ClawdSessionTransport(request: { method, params, _ in
            precondition(method == "session/load")
            let id = params["sessionId"]!.string
            weakStore?.client.onUpdate?(id, .object(["sessionUpdate": .string("user_message_chunk"), "content": .object(["type": .string("text"), "text": .string("历史消息")])]))
            weakStore?.client.onUpdate?(id, .object(["sessionUpdate": .string("agent_message_chunk"), "content": .object(["type": .string("text"), "text": .string(String(repeating: "历史会话保留完整内容和原始表情解析。", count: 160))])]))
            return .object([:])
        }, notify: { _, _ in }, bridge: { _, _, _ in .null })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("unused-projection-index.json"), companionTransport: transport)
        weakStore = store; store.isConnected = true
        defer { store.shutdown() }
        for id in ids { try await store.loadCompanionHistory(id) }
        store.sessionID = target; store.transcript.user("你好"); store.transcript.apply(.object(["sessionUpdate": .string("agent_message_chunk"), "content": .object(["type": .string("text"), "text": .string("我在")])]))
        let all = store.companionConversations(), single = store.companionConversation(target)
        precondition(all.count == 65 && single?.reply == all.first(where: { $0.id == target })?.reply && single?.turnID == all.first(where: { $0.id == target })?.turnID)
        var old: [Double] = [], direct: [Double] = []
        for _ in 0..<30 {
            var start = ProcessInfo.processInfo.systemUptime; _ = store.companionConversations().first(where: { $0.id == target }); old.append((ProcessInfo.processInfo.systemUptime-start)*1000)
            start = ProcessInfo.processInfo.systemUptime; _ = store.companionConversation(target); direct.append((ProcessInfo.processInfo.systemUptime-start)*1000)
        }
        old.sort(); direct.sort()
        precondition(direct[15] * 4 < old[15], "Targeted call projection still scans unrelated histories")
        precondition(store.companionConversation("not-loaded") == nil, "Unknown conversation borrowed the selected one")
        let trace = CallLatencyTrace(directory: folder.appendingPathComponent("trace-fixture"))
        trace.record("speech.endpoint", call: "fixture-only", revision: 1); trace.record("speech.final", call: "fixture-only", revision: 1, milliseconds: 14); await trace.flush()
        let events = try String(contentsOf: folder.appendingPathComponent("trace-fixture/call-timing.jsonl"), encoding: .utf8).split(separator: "\n").map { try JSONDecoder().decode(JSON.self, from: Data($0.utf8)) }
        precondition(events.count == 2 && events[0]["event"].string == "speech.endpoint" && events[1]["milliseconds"] == .number(14))
        let report: [String: Any] = ["passed": true, "scope": "Production AppStore main-thread projection, 64 loaded synthetic histories and one active call; 30 alternating samples", "histories": 64, "oldAllRowsMedianMS": old[15], "targetOnlyMedianMS": direct[15], "oldAllRowsP95MS": old[28], "targetOnlyP95MS": direct[28], "sameReplyAndIdentity": true, "timingJournalHasNoTextOrAudio": true]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]); try data.write(to: folder.appendingPathComponent("projection-latency.json")); print(String(decoding: data, as: UTF8.self))
    }
}

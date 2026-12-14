import Foundation
import CryptoKit
import PiKit

// The first two cases preserve the v1 Bot archive's encoded shape. Workspace
// receipts share the projection without becoming callable Bot destinations.
enum CallRecordTarget: Codable, Equatable {
    case coworker(id: String, session: String)
    case room(id: String, members: [String])
    case workspace(mode: WorkspaceMode, session: String)

    init(_ target: BotVoiceTarget) {
        switch target {
        case let .coworker(id, session): self = .coworker(id: id, session: session)
        case let .room(id, members): self = .room(id: id, members: members)
        }
    }
    var key: String {
        switch self {
        case let .coworker(id, session): BotVoiceTarget.coworker(id: id, session: session).key
        case let .room(id, members): BotVoiceTarget.room(id: id, members: members).key
        case let .workspace(mode, session): "workspace:" + mode.rawValue + ":" + session
        }
    }
    var isDuet: Bool { if case .workspace(.duet, _) = self { return true }; return false }
    var isWorkspace: Bool { if case .workspace = self { return true }; return false }
}

struct BotCallRecord: Codable, Equatable, Identifiable {
    struct Line: Codable, Equatable {
        var id: String, role: String, text: String, speakerID: String, speakerName: String
        var timestamp: Double?
        var snapshot: [String: Any] {
            var value: [String: Any] = ["id": id, "role": role, "text": text, "speakerID": speakerID, "speakerName": speakerName]
            if let timestamp { value["timestamp"] = timestamp }; return value
        }
    }
    struct Turn: Codable, Equatable {
        var id: String
        var ordinal: Int?
        var prefix: String
        var lines: [Line] = []
        var suppressed: [String] = []
        var work = false
        var steeredWork: Bool?
    }
    var id: String { lifetime }
    var lifetime: String, profile: String, target: CallRecordTarget, targetRevision: String, name: String
    var startedAt: Date
    var endedAt: Date? = nil
    // Foreground voice ids belong to another Pi session. Pin its receipt
    // to the canonical timeline at admission, independently of those ids.
    var anchorAfterItemID: String? = nil
    var anchorAtStart: Bool? = nil
    var anchorUserCount: Int? = nil
    var anchorUserPrefix: String? = nil
    var turns: [Turn] = []
    var itemIDs: [String] { turns.flatMap(\.suppressed) }
    var snapshot: [String: Any] {
        var value: [String: Any] = ["id": id, "lifetime": lifetime, "target": target.key, "name": name,
            "startedAt": startedAt.timeIntervalSince1970 * 1000,
            "duration": max(0, (endedAt ?? .now).timeIntervalSince(startedAt)),
            "turnIDs": turns.map(\.id), "workTurnIDs": turns.filter(\.work).map(\.id),
            "itemIDs": itemIDs, "transcript": turns.flatMap(\.lines).map(\.snapshot)]
        value["endedAt"] = endedAt.map { $0.timeIntervalSince1970 * 1000 } ?? NSNull()
        if let first = turns.first?.id { value["anchorItemID"] = first }
        if let anchorAfterItemID { value["anchorAfterItemID"] = anchorAfterItemID }
        if let anchorAtStart { value["anchorAtStart"] = anchorAtStart }
        return value
    }
}

@MainActor final class BotCallArchive {
    private let defaults: UserDefaults
    private var loaded = Set<String>()
    private var records: [String: [BotCallRecord]] = [:]
    private var saveTask: Task<Void, Never>?
    private(set) var revision: UInt64 = 0
    init(defaults: UserDefaults) { self.defaults = defaults }
    private func key(_ owner: String) -> String { "botCallRecords.v1." + SHA256.hash(data: Data(owner.utf8)).map { String(format: "%02x", $0) }.joined() }
    private func load(_ owner: String) {
        guard loaded.insert(owner).inserted else { return }
        guard let data = defaults.data(forKey: key(owner)),
              let stored = try? JSONDecoder().decode([BotCallRecord].self, from: data) else { records[owner] = []; return }
        records[owner] = stored.filter { $0.profile == owner && UUID(uuidString: $0.lifetime) != nil }.map { record in
            // A process restart cannot leave an old microphone call active.
            var value = record; if value.endedAt == nil { value.endedAt = value.startedAt }; return value
        }
    }
    private func changed(immediate: Bool = false) {
        revision &+= 1
        saveTask?.cancel()
        if immediate { flush(); return }
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }; self?.flush()
        }
    }
    func flush() {
        saveTask?.cancel(); saveTask = nil
        for (owner, rows) in records {
            if let data = try? JSONEncoder().encode(rows) { defaults.set(data, forKey: key(owner)) }
        }
    }
    func begin(owner: String, lifetime: String, target: BotVoiceTarget, revision: String, name: String, at: Date = .now, timeline: [String]? = nil, canonicalItems: [TranscriptItem]? = nil) {
        begin(owner: owner, lifetime: lifetime, destination: .init(target), revision: revision, name: name,
              at: at, timeline: timeline, canonicalItems: canonicalItems)
    }
    func begin(owner: String, lifetime: String, destination target: CallRecordTarget, revision: String, name: String, at: Date, timeline: [String]?, canonicalItems: [TranscriptItem]?) {
        load(owner)
        guard UUID(uuidString: lifetime) != nil, records[owner]?.contains(where: { $0.lifetime == lifetime }) != true else { return }
        let users = canonicalItems?.filter { $0.kind == .user }
        records[owner, default: []].append(.init(lifetime: lifetime, profile: owner, target: target, targetRevision: revision, name: name, startedAt: at,
            anchorAfterItemID: timeline?.last, anchorAtStart: timeline.map(\.isEmpty),
            anchorUserCount: users?.count, anchorUserPrefix: users.map(Self.userPrefix)))
        changed()
    }
    func activated(owner: String, lifetime: String, at: Date) {
        mutate(owner, lifetime) { record in guard record.endedAt == nil else { return }; record.startedAt = at }
    }
    func end(owner: String, lifetime: String, at: Date = .now) {
        mutate(owner, lifetime, immediate: true) { record in if record.endedAt == nil { record.endedAt = at } }
    }
    /// Foreground voice has its own Pi session; these exact native item
    /// IDs are archived without suppressing unrelated canonical work results.
    func voiceTranscript(owner: String, lifetime: String) -> [[String: Any]] {
        load(owner)
        return records[owner, default: []].first { $0.lifetime == lifetime }?.turns.flatMap(\.lines).map { line in
            ["id": line.id, "speaker": line.role, "text": line.text, "atMs": (line.timestamp ?? 0) * 1000] as [String: Any]
        } ?? []
    }
    func syncVoice(owner: String, lifetime: String, items: [TranscriptItem], speaker: String, name: String) {
        let groups = ConversationTurn.group(items)
        mutate(owner, lifetime) { record in
            for group in groups where group.user != nil {
                let lines = ([group.user! ] + group.items.filter { $0.kind == .assistant }).map { item in
                    BotCallRecord.Line(id: item.id, role: item.kind == .user ? "user" : "assistant", text: item.text,
                        speakerID: item.kind == .user ? "" : speaker, speakerName: item.kind == .user ? "" : name,
                        timestamp: item.timestamp?.timeIntervalSince1970)
                }
                let turn = BotCallRecord.Turn(id: group.id, ordinal: nil, prefix: "voice", lines: lines)
                if let index = record.turns.firstIndex(where: { $0.id == group.id }) { record.turns[index] = turn }
                else { record.turns.append(turn) }
            }
        }
    }
    func admit(owner: String, lifetime: String, target: BotVoiceTarget, userID: String, items: [TranscriptItem]) {
        admit(owner: owner, lifetime: lifetime, destination: .init(target), userID: userID, items: items)
    }
    func retract(owner: String, lifetime: String, userID: String) {
        mutate(owner, lifetime) { $0.turns.removeAll { $0.id == userID } }
    }
    func admit(owner: String, lifetime: String, destination target: CallRecordTarget, userID: String, items: [TranscriptItem], steering: Bool = false) {
        let identity = Self.identity(items)
        guard let ordinal = identity.groups.firstIndex(where: { $0.id == userID && $0.user != nil }) else { return }
        mutate(owner, lifetime) { record in
            guard record.target == target, !record.turns.contains(where: { $0.id == userID }) else { return }
            // Spoken follow-ups are still speech. Keep a steered answer in
            // the thread only when it belongs to real work or a typed prompt.
            let previous = ordinal > 0 ? identity.groups[ordinal - 1] : nil
            let steeredWork = steering && previous.map { group in
                group.items.contains(where: Self.isWork) || !record.turns.contains { $0.id == group.id && $0.steeredWork != true }
            } == true
            record.turns.append(.init(id: userID, ordinal: ordinal, prefix: identity.prefixes[ordinal], steeredWork: steeredWork ? true : nil))
        }
    }
    func admitRoom(owner: String, lifetime: String, target: BotVoiceTarget, eventID: String) {
        mutate(owner, lifetime) { record in
            guard record.target == CallRecordTarget(target), !record.turns.contains(where: { $0.id == eventID }) else { return }
            record.turns.append(.init(id: eventID, ordinal: nil, prefix: ""))
        }
    }
    private func mutate(_ owner: String, _ lifetime: String, immediate: Bool = false, _ body: (inout BotCallRecord) -> Void) {
        load(owner)
        guard let index = records[owner]?.firstIndex(where: { $0.lifetime == lifetime }), let before = records[owner]?[index] else { return }
        body(&records[owner]![index])
        if before != records[owner]?[index] { changed(immediate: immediate) }
    }
    /// Ordinal plus the full canonical user-prefix digest is a replay identity
    /// binding, not a fuzzy text classifier. Rewritten/truncated prefixes fail
    /// closed and never suppress another input with the same words.
    private static func identity(_ items: [TranscriptItem]) -> (groups: [ConversationTurn], prefixes: [String]) {
        let groups = ConversationTurn.group(items)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        var digest = SHA256(), prefixes: [String] = []
        for turn in groups {
            let value = JSON.object(["kind": .string(turn.user?.kind.rawValue ?? "boundary"), "text": .string(turn.user?.text ?? ""), "content": .array(turn.user?.content ?? [])])
            digest.update(data: (try? encoder.encode(value)) ?? Data())
            digest.update(data: Data([0]))
            prefixes.append(digest.finalize().map { String(format: "%02x", $0) }.joined())
        }
        return (groups, prefixes)
    }
    private static func userPrefix(_ users: [TranscriptItem]) -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let rows = users.map { JSON.object(["text": .string($0.text), "content": .array($0.content)]) }
        return SHA256.hash(data: (try? encoder.encode(rows)) ?? Data()).map { String(format: "%02x", $0) }.joined()
    }
    private static let contextTools: Set<String> = ["end_voice_call", "skills_list", "skill_view", "skill_read", "read_skill", "tool_describe", "get_intelligent_ui_guide", "todo", "todo_list", "think", "reasoning"]
    static func isWork(_ item: TranscriptItem) -> Bool {
        guard item.kind == .tool, !item.isQuestion else { return false }
        func decoded(_ value: JSON) -> JSON {
            guard case .string(let text) = value, text.utf8.count < 256 * 1024,
                  let data = text.data(using: .utf8), let parsed = try? JSONDecoder().decode(JSON.self, from: data) else { return value }
            return parsed
        }
        func context(_ name: String, _ input: JSON) -> Bool {
            contextTools.contains(name) || name == "read_file" && (input["path"].string + input["file_path"].string).hasSuffix("/SKILL.md")
        }
        let input = decoded(item.input)
        guard item.toolName == "tool_call" else { return !context(item.toolName, input) }
        // Deferred Pi dispatch keeps its outer tool_call identity. Inspect
        // actual calls[] names; metadata-only batches remain conversation,
        // while mixed or unrecognized batches conservatively retain results.
        let raw = decoded(input["calls"])
        let entries: [JSON]
        if raw.isNull { entries = [input] }
        else if case .object = raw { entries = [raw] }
        else { entries = raw.array }
        return entries.isEmpty || entries.contains { !context($0["name"].string, decoded($0["arguments"])) }
    }
    private static func reconcile(_ record: BotCallRecord, identity: (groups: [ConversationTurn], prefixes: [String]), speaker: String, speakerName: String, decision: Bool) -> BotCallRecord {
        var result = record
        let groups = identity.groups
        for index in result.turns.indices {
            let saved = result.turns[index]
            guard let ordinal = saved.ordinal, groups.indices.contains(ordinal),
                  identity.prefixes[ordinal] == saved.prefix, let user = groups[ordinal].user else {
                result.turns[index].suppressed = []; continue
            }
            let turn = groups[ordinal]
            let protected = turn.items.contains { $0.isQuestion || $0.kind == .notice || $0.status == "failed" } || decision && ordinal == groups.count - 1
            let endsCall = turn.items.contains { $0.kind == .tool && $0.toolName == "end_voice_call" }
            let work = (saved.steeredWork == true && !endsCall) || turn.items.contains(where: isWork)
            result.turns[index].id = user.id
            result.turns[index].work = work
            result.turns[index].lines = ([user] + turn.items).filter { $0.kind == .user || $0.kind == .assistant }.map { item in
                .init(id: item.id, role: item.kind == .user ? "user" : "assistant", text: item.text,
                      speakerID: item.kind == .user ? "":speaker, speakerName: item.kind == .user ? "":speakerName,
                      timestamp: item.timestamp.map { $0.timeIntervalSince1970 * 1000 })
            }
            result.turns[index].suppressed = protected && !record.target.isWorkspace ? [] : ([user] + turn.items.filter { $0.kind == .assistant && (!work || record.target.isDuet) || $0.kind == .thought ||
                $0.kind == .tool && $0.toolName == "end_voice_call" }).map(\.id)
        }
        return result
    }
    func sync(owner: String, session: String, items: [TranscriptItem], speaker: String, speakerName: String, decision: Bool) {
        load(owner)
        guard records[owner, default: []].contains(where: { $0.target.key == "bot:" + session }) else { return }
        let identity = Self.identity(items)
        var touched = false
        for index in records[owner, default: []].indices {
            guard case .coworker(_, let canonical) = records[owner]![index].target, canonical == session else { continue }
            let before = records[owner]![index]
            records[owner]![index] = Self.reconcile(before, identity: identity, speaker: speaker, speakerName: speakerName, decision: decision)
            touched = touched || before != records[owner]![index]
        }
        if touched { changed() }
    }
    func syncRoom(owner: String, roomID: String, events: [JSON], tasks: [JSON], names: [String: String], decision: Bool) {
        load(owner); var touched = false
        for index in records[owner, default: []].indices {
            guard case .room(let canonical, let members) = records[owner]![index].target, canonical == roomID else { continue }
            let before = records[owner]![index]
            for turnIndex in records[owner]![index].turns.indices {
                // Realtime foreground items are not hosted-room events. Room
                // polling must never replace their immutable native archive.
                guard records[owner]![index].turns[turnIndex].prefix != "voice" else { continue }
                let id = records[owner]![index].turns[turnIndex].id
                let owned = events.filter { $0["event_id"].string == id && $0["kind"].string == "message.user" || $0["payload"]["discussion_event_id"].string == id }
                let messages = owned.filter { $0["kind"].string == "message.user" || $0["kind"].string == "message.member" && members.contains($0["payload"]["member_id"].string) }
                let taskIDs = Set(owned.map { $0["payload"]["task_id"].string }.filter { !$0.isEmpty })
                let work = messages.contains { !$0["payload"]["attachments"].array.isEmpty } || tasks.contains { task in
                    guard taskIDs.contains(task["id"].string) else { return false }
                    let result = task["result"]
                    return ["artifacts", "files", "outputs"].contains { !result[$0].array.isEmpty } || result["tool_calls"].array.contains { !Self.contextTools.contains($0["name"].string) }
                }
                let protected = decision || owned.contains { ["turn.failed", "turn.cancelled", "turn.deferred"].contains($0["kind"].string) }
                records[owner]![index].turns[turnIndex].work = work
                records[owner]![index].turns[turnIndex].lines = messages.map { event in
                    let human = event["kind"].string == "message.user", speaker = event["payload"]["member_id"].string
                    return .init(id: event["event_id"].string, role: human ? "user":"assistant", text: event["payload"]["text"].string,
                                 speakerID: human ? "":speaker, speakerName: human ? "":names[speaker] ?? speaker, timestamp: nil)
                }
                records[owner]![index].turns[turnIndex].suppressed = protected ? [] : messages.filter { !work || $0["kind"].string == "message.user" }.map { $0["event_id"].string }
            }
            touched = touched || before != records[owner]![index]
        }
        if touched { changed() }
    }
    /// Read just the matching ended calls' final utterances. Hover cards must
    /// not materialize every archived transcript via projection().
    func latestVisibleLine(owner: String, targetKey: String, allowedSpeakers: Set<String>? = nil) -> BotRailPreviewEntry? {
        load(owner)
        for record in records[owner, default: []].reversed() where record.target.key == targetKey && record.endedAt != nil {
            for turn in record.turns.suffix(4).reversed() {
                for line in turn.lines.suffix(8).reversed() where line.role == "assistant" || line.role == "user" {
                    if line.role == "assistant", let allowedSpeakers, !allowedSpeakers.contains(line.speakerID) { continue }
                    let value = BotRailPreviewEntry(source: "call", text: line.text,
                        atMs: (line.timestamp ?? record.endedAt?.timeIntervalSince1970 ?? record.startedAt.timeIntervalSince1970) * 1000,
                        role: line.role, speakerID: line.speakerID, speakerName: line.speakerName)
                    if value.visible { return value }
                }
            }
        }
        return nil
    }
    func projection(owner: String, targetKey: String, items: [TranscriptItem]? = nil, speaker: String = "", name: String = "", decision: Bool = false) -> (records: [[String: Any]], suppressed: [String]) {
        load(owner)
        let owned = records[owner, default: []].filter { $0.target.key == targetKey }
        guard !owned.isEmpty else { return ([], []) }
        let identity = items.map(Self.identity)
        let rows = owned.map { record in
            identity.map { Self.reconcile(record, identity: $0, speaker: speaker, speakerName: name, decision: decision) } ?? record
        }
        let snapshots = rows.map { record -> [String: Any] in
            var value = record.snapshot
            if let items, let anchor = record.anchorAfterItemID, !items.contains(where: { $0.id == anchor }),
               let count = record.anchorUserCount, let prefix = record.anchorUserPrefix {
                let users = items.filter { $0.kind == .user }
                if count >= 0, count <= users.count, Self.userPrefix(Array(users.prefix(count))) == prefix {
                    if count < users.count { value["anchorBeforeItemID"] = users[count].id }
                    else if let last = items.last { value["anchorAfterItemID"] = last.id }
                }
            }
            return value
        }
        return (snapshots, rows.flatMap(\.itemIDs))
    }
    func ended(owner: String, target: CallRecordTarget) -> [BotCallRecord] {
        load(owner)
        return records[owner, default: []].reversed().filter { $0.target == target && $0.endedAt != nil }
    }
    func hasRecord(owner: String, target: CallRecordTarget) -> Bool {
        load(owner)
        return records[owner, default: []].contains { $0.target == target }
    }
    func remove(owner: String, sessionIDs: Set<String> = [], roomID: String? = nil) {
        load(owner); let before = records[owner, default: []]
        records[owner] = before.filter { record in
            switch record.target { case .coworker(_, let id), .workspace(_, let id): return !sessionIDs.contains(id); case .room(let id, _): return id != roomID }
        }
        if before != records[owner] { changed(immediate: true) }
    }
}

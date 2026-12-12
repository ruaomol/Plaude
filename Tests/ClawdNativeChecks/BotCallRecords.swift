import AppKit
import PiKit
@testable import Plaude

@main struct BotCallRecordChecks {
    @MainActor static func main() throws {
        let suite = "plaude.bot-call-records." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func require(_ test: Bool, _ message: String) throws { if !test { throw RPCError(message) } }
        var origins = Transcript()
        origins.user("请整理资料")
        let handoff: JSON = .object(["sessionUpdate": .string("user_message_chunk"), "messageId": .string(UUID().uuidString),
                                    "content": .object(["type": .string("text"), "text": .string("请整理资料")]),
                                    "_meta": .object(["plaude": .object(["botOperationalOrigin": .string("voice_work")])])])
        origins.apply(handoff); origins.apply(handoff)
        try require(origins.items.count == 2, "Live and replay duplicated a native handoff")
        try require(origins.items.first?.botOperationalOrigin == nil && origins.items.last?.botOperationalOrigin == .voiceWork,
                    "Identical text acquired the system source without a native origin")
        try require(origins.items.last?.kind == .user && origins.items.last?.isDialogueBoundary == true,
                    "A display source changed native turn ownership")
        try require(BotRailPreviewEntry.latest(items: origins.items, speaker: "bot", name: "Bot")?.role == "system",
                    "The collaboration preview attributed a dispatch to the user")
        let archive = BotCallArchive(defaults: defaults), owner = "owner-a"
        try require(!BotCallArchive.isWork(.init(kind: .tool, title: "tool_call", input: .object(["calls": .array([.object(["name": .string("skills_list"), "arguments": .object([:])])])]))), "Deferred skills_list misclassified conversation as work")
        try require(!BotCallArchive.isWork(.init(kind: .tool, title: "read_file", input: .object(["path": .string("/skills/example/SKILL.md")]))), "Skill reference read misclassified conversation as work")
        try require(BotCallArchive.isWork(.init(kind: .tool, title: "tool_call", input: .object(["calls": .array([.object(["name": .string("skills_list")]), .object(["name": .string("write_file")])])]))), "Mixed deferred execution lost main-chat result")
        let target = BotVoiceTarget.coworker(id: "bot-a", session: "canonical-a"), call = UUID().uuidString
        let start = Date(timeIntervalSince1970: 1500)
        let foreground = UUID().uuidString
        let canonicalBefore = [TranscriptItem(id: "earlier-user", kind: .user, text: "Canonical before"), TranscriptItem(id: "earlier-canonical", kind: .assistant, text: "Earlier reply")]
        archive.begin(owner: owner, lifetime: foreground, target: .coworker(id: "foreground", session: "foreground-canonical"), revision: "r1", name: "Foreground", at: start, timeline: canonicalBefore.map(\.id), canonicalItems: canonicalBefore)
        archive.syncVoice(owner: owner, lifetime: foreground, items: [.init(id: "different-session-user", kind: .user, text: "Call")], speaker: "foreground", name: "Foreground")
        archive.end(owner: owner, lifetime: foreground, at: start.addingTimeInterval(1))
        let pinned = BotCallArchive(defaults: defaults).projection(owner: owner, targetKey: "bot:foreground-canonical").records.first!
        try require(pinned["anchorAfterItemID"] as? String == "earlier-canonical", "Foreground receipt lost its durable canonical boundary after reload")
        var canonicalReplay = canonicalBefore
        for index in canonicalReplay.indices { canonicalReplay[index].id = "replayed-\(index)" }
        canonicalReplay.append(.init(id: "typed-after-end", kind: .user, text: "After hanging up"))
        let replayedCall = BotCallArchive(defaults: defaults).projection(owner: owner, targetKey: "bot:foreground-canonical", items: canonicalReplay).records.first!
        try require(replayedCall["anchorBeforeItemID"] as? String == "typed-after-end", "Replayed native IDs pushed the ended call below a later user message")
        archive.begin(owner: owner, lifetime: call, target: target, revision: "native-r1", name: "研究搭档", at: start)
        archive.begin(owner: owner, lifetime: call, target: target, revision: "native-r1", name: "duplicate")
        var transcript = Transcript()
        transcript.user("先前的文字消息"); transcript.items.append(.init(id: "old-assistant", kind: .assistant, text: "历史")); transcript.endTurn()
        transcript.user("你好，今天怎么样？")
        let voiceUser = transcript.items.last!.id
        archive.admit(owner: owner, lifetime: call, target: .coworker(id: "other", session: "other"), userID: voiceUser, items: transcript.items)
        try require(archive.projection(owner: owner, targetKey: target.key).suppressed.isEmpty, "Stale target acquired voice admission")
        archive.admit(owner: owner, lifetime: call, target: target, userID: voiceUser, items: transcript.items)
        archive.admit(owner: owner, lifetime: call, target: target, userID: voiceUser, items: transcript.items)
        transcript.items.append(.init(id: "skill-list", kind: .tool, title: "skills_list", status: "completed"))
        transcript.items.append(.init(id: "voice-answer", kind: .assistant, text: "我在。"))
        archive.sync(owner: owner, session: "canonical-a", items: transcript.items, speaker: "bot-a", speakerName: "研究搭档", decision: false)
        var projected = archive.projection(owner: owner, targetKey: target.key, items: transcript.items, speaker: "bot-a", name: "研究搭档")
        try require(projected.records.count == 1 && Set(projected.suppressed) == [voiceUser, "voice-answer"], "Pure call speech leaked to ordinary bubbles, duplicated, or hid actual tool status")
        try require((projected.records[0]["transcript"] as? [[String: Any]])?.count == 2, "Exact call transcript omitted a line")
        try require((projected.records[0]["workTurnIDs"] as? [String])?.isEmpty == true, "skills_list incorrectly classified smalltalk as work")
        try require(projected.records[0]["endedAt"] is NSNull, "An active call rendered an ended card")
        archive.end(owner: owner, lifetime: call, at: start.addingTimeInterval(4.5))
        projected = archive.projection(owner: owner, targetKey: target.key)
        try require(projected.records[0]["duration"] as? Double == 4.5 && projected.records[0]["endedAt"] as? Double == 1504500, "Call time did not use numeric milliseconds/duration seconds")
        let revision = archive.revision
        archive.end(owner: owner, lifetime: call, at: start.addingTimeInterval(100))
        try require(archive.revision == revision, "Duplicate hangup rewrote the call lifetime")

        // A real execution receipt arriving after hangup remains main-chat work,
        // while its admitted voice input stays in the existing call record.
        transcript.items.append(.init(id: "write-file", kind: .tool, title: "write_file", status: "completed", input: .object(["path": .string("/tmp/actual-result.md")])))
        transcript.items.append(.init(id: "task-result", kind: .assistant, text: "文档已完成。"))
        archive.sync(owner: owner, session: "canonical-a", items: transcript.items, speaker: "bot-a", speakerName: "研究搭档", decision: false)
        projected = archive.projection(owner: owner, targetKey: target.key)
        try require(projected.suppressed == [voiceUser], "Late work was hidden with conversational output")
        try require(projected.records[0]["workTurnIDs"] as? [String] == [voiceUser], "Actual native work did not retain original native turn ID")
        let exact = projected.records[0]["transcript"] as? [[String: Any]] ?? []
        try require(exact.last?["id"] as? String == "task-result" && exact.last?["text"] as? String == "文档已完成。", "Record lost exact late task output")
        let protected = archive.projection(owner: owner, targetKey: target.key, items: transcript.items, decision: true)
        try require(protected.suppressed.isEmpty, "Approval context was suppressed")
        transcript.items.append(.init(id: "question-native", kind: .tool, title: "clarify", status: "in_progress", input: .object(["questions": .array([.object(["question": .string("选哪一个？")])])])))
        try require(archive.projection(owner: owner, targetKey: target.key, items: transcript.items).suppressed.isEmpty, "Native question context was suppressed")
        transcript.items.removeLast()
        transcript.items.append(.init(id: "failure-native", kind: .notice, text: "Controlled failure"))
        try require(archive.projection(owner: owner, targetKey: target.key, items: transcript.items).suppressed.isEmpty, "Native error context was suppressed")
        transcript.items.removeLast()
        archive.flush()
        let restored = BotCallArchive(defaults: defaults)
        var replay = transcript.items
        for index in replay.indices { replay[index].id = "replay-" + String(index) }
        let reloaded = restored.projection(owner: owner, targetKey: target.key, items: replay, speaker: "bot-a", name: "研究搭档")
        try require(reloaded.suppressed == [replay[2].id], "Canonical history replay lost real call ownership")
        replay[0].text = "edited earlier input"
        try require(restored.projection(owner: owner, targetKey: target.key, items: replay).suppressed.isEmpty, "Changed canonical prefix acquired an old call")
        try require(restored.projection(owner: "owner-b", targetKey: target.key, items: transcript.items).records.isEmpty, "Profile switch leaked call transcript")
        try require(restored.projection(owner: owner, targetKey: "bot:other-session", items: transcript.items).records.isEmpty, "Different canonical session acquired call metadata")

        let roomTarget = BotVoiceTarget.room(id: "room", members: ["bot-a", "bot-b"]), group = UUID().uuidString
        archive.begin(owner: owner, lifetime: group, target: roomTarget, revision: "room-r1", name: "产品小组", at: start)
        archive.admitRoom(owner: owner, lifetime: group, target: roomTarget, eventID: "voice-event")
        var events: [JSON] = [
            .object(["event_id": .string("voice-event"), "kind": .string("message.user"), "payload": .object(["text": .string("聊聊方向")])]),
            .object(["event_id": .string("reply-a"), "kind": .string("message.member"), "payload": .object(["discussion_event_id": .string("voice-event"), "task_id": .string("actual-task"), "member_id": .string("bot-b"), "text": .string("我来整理。")])]),
            .object(["event_id": .string("unrelated"), "kind": .string("message.member"), "payload": .object(["discussion_event_id": .string("typed-event"), "member_id": .string("bot-a"), "text": .string("相同时间的其他工作")])]),
            .object(["event_id": .string("legacy"), "kind": .string("message.member"), "payload": .object(["member_id": .string("bot-a"), "text": .string("没有原始因果标识")])])]
        archive.syncRoom(owner: owner, roomID: "room", events: events, tasks: [.object(["id": .string("actual-task"), "status": .string("completed")])], names: ["bot-b": "写作搭档"], decision: false)
        var room = archive.projection(owner: owner, targetKey: roomTarget.key)
        try require(Set(room.suppressed) == ["voice-event", "reply-a"], "Room ownership guessed arrival order or hid unrelated/legacy events")
        let lines = room.records[0]["transcript"] as? [[String: Any]] ?? []
        try require(lines.last?["speakerID"] as? String == "bot-b" && lines.last?["speakerName"] as? String == "写作搭档", "Actual room speaker identity was lost")
        events[1] = .object(["event_id": .string("reply-a"), "kind": .string("message.member"), "payload": .object(["discussion_event_id": .string("voice-event"), "task_id": .string("actual-task"), "member_id": .string("bot-b"), "text": .string("已产出"), "attachments": .array([.object(["attachment_id": .string("file")])])])])
        archive.syncRoom(owner: owner, roomID: "room", events: events, tasks: [], names: [:], decision: false)
        room = archive.projection(owner: owner, targetKey: roomTarget.key)
        try require(room.suppressed == ["voice-event"], "Published room output was hidden")
        archive.syncRoom(owner: owner, roomID: "room", events: events, tasks: [], names: [:], decision: true)
        try require(archive.projection(owner: owner, targetKey: roomTarget.key).suppressed.isEmpty, "Room approval context was hidden")
        archive.end(owner: owner, lifetime: group, at: start.addingTimeInterval(5))
        archive.remove(owner: owner, sessionIDs: ["canonical-a"])
        try require(archive.projection(owner: owner, targetKey: target.key).records.isEmpty && archive.projection(owner: owner, targetKey: roomTarget.key).records.count == 1, "Session deletion failed to isolate call record cleanup")
        archive.remove(owner: owner, roomID: "room")
        try require(archive.projection(owner: owner, targetKey: roomTarget.key).records.isEmpty, "Room disband left call records")
        for _ in 0..<105 {
            archive.begin(owner: owner, lifetime: UUID().uuidString, target: target, revision: "r2", name: "Retained history", at: start)
        }
        archive.flush()
        try require(BotCallArchive(defaults: defaults).projection(owner: owner, targetKey: target.key).records.count == 105, "Call history silently evicted records")
        print("PASS: native Bot call admissions, exact IDs, live/end grouping, late work, permissions/questions/errors, replay integrity, profile/lifetime isolation, persistence, room causal ownership and cleanup")
    }
}

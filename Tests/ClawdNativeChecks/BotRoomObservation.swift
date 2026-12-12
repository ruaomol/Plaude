import Foundation
import PiKit
@testable import Plaude

@main struct BotRoomObservationChecks {
    @MainActor static func main() async throws {
        let suite = "bot-room-observation-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let index = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        let roomA = "room-a", roomB = "room-b", member = "member-a"
        let createdRoomID = "room-created"
        func room(_ id: String, revision: String = "1", members: [String] = ["member-a"]) -> JSON {
            .object(["id": .string(id), "name": .string(id), "revision": .string(revision), "memberIDs": .array(members.map(JSON.string))])
        }
        var groupCreated = false
        var roomRevision = "1"
        let bots = [JSON.object(["id": .string(member), "name": .string("青岚")])]
        var teamPaused = false, teamWaiting = false, secondReady = false
        var sendConfirmed = false, sendRequests: [String] = []
        var staleSnapshot = false
        var snapshots: [(String, Int)] = []
        func event(_ seq: Int) -> JSON {
            .object(["event_id": .string("event-\(seq)"), "seq": .number(Double(seq)),
                     "kind": .string(seq == 1 ? "message.user" : "message.member"),
                     "payload": .object(["text": .string(seq == 1 ? "请回复" : "收到"), "member_id": .string(member)])])
        }
        store.botTransport = { fields in
            switch fields["action"]?.string {
            case "list":
                let rows = [room(roomA, revision: roomRevision), room(roomB)] + (groupCreated ? [room(createdRoomID, members: [member, "member-b"])] : [])
                teamWaiting = teamPaused
                while teamPaused { try await Task.sleep(for: .milliseconds(20)) }
                teamWaiting = false
                return .object(["bots": .array(bots), "rooms": .array(rows)])
            case "room_snapshot":
                let id = fields["room_id"]?.string ?? "", after = fields["after_seq"]?.integer ?? -1
                snapshots.append((id, after))
                if staleSnapshot { return .object(["roomID": .string(roomB), "roomRevision": .string("1")]) }
                let revision = id == roomA ? roomRevision : "1"
                if fields["room_revision"]?.string != revision {
                    return .object(["roomID": .string(id), "roomRevision": .string(revision), "room": room(id, revision: revision)])
                }
                let latest = id == roomA ? secondReady ? 2 : 1 : 0
                let events = latest > after ? ((after + 1)...latest).map(event) : []
                let tasks: [JSON] = id == roomA && !secondReady ? [.object(["id": .string("task-a"), "roomID": .string(roomA),
                    "targetID": .string(member), "status": .string("running"), "executionGeneration": .number(1)])] : []
                return .object(["roomID": .string(id), "roomRevision": .string(revision), "tasks": .array(tasks),
                    "roomState": .object(["driver_status": .object(["working": .bool(!tasks.isEmpty)])]),
                    "roomLog": .object(["cursor": .number(Double(latest)), "events": .array(events)])])
            case "message":
                let id = fields["request_id"]?.string ?? ""
                sendRequests.append(id)
                if sendRequests.count == 1 { return .object(["accepted": .bool(true)]) }
                return .object(["accepted": .bool(true), "client_event_id": .string(sendConfirmed ? id : "unrelated-event")])
            case "group":
                groupCreated = true
                return .object(["room": room(createdRoomID, members: [member, "member-b"])])
            default: throw RPCError("Unexpected fixture route")
            }
        }
        func wait(_ label: String, until condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(15))
            }
            throw RPCError("Timed out: " + label)
        }
        func eventIDs() -> [String] {
            (store.botRoomSurfaceSnapshot()["items"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        }
        store.isConnected = true
        await store.refreshBotTeam()
        teamPaused = true; defer { teamPaused = false }
        store.openBotRoom(roomA)
        guard store.botRoomSurfaceSnapshot()["loading"] as? Bool == true else { throw RPCError("Initial room appeared ready before native history") }
        try await wait("selected room publishes during held team read") { teamWaiting && eventIDs() == ["event-1"] }
        let active = store.botRoomSurfaceSnapshot()
        guard active["workState"] as? String == "running", active["workMemberID"] as? String == member,
              active["workTaskID"] as? String == "task-a" else { throw RPCError("Missing actual task identity") }
        secondReady = true
        try await wait("room appends delta during held team read") { eventIDs() == ["event-1", "event-2"] }
        guard snapshots.contains(where: { $0 == (roomA, 1) }), store.botRoomSurfaceSnapshot()["workState"] == nil else {
            throw RPCError("The focused read replayed history or left the member busy after settlement")
        }
        teamPaused = false
        try await wait("team read released") { !teamWaiting }
        store.openBotRoom(roomB)
        try await wait("different room loaded") { snapshots.contains { $0.0 == roomB } }
        guard eventIDs().isEmpty else { throw RPCError("First room history leaked into second") }
        store.openBotRoom(roomA)
        guard eventIDs() == ["event-1", "event-2"] else { throw RPCError("Reopening discarded accepted room history") }
        staleSnapshot = true; store.retryBotRoomRead()
        try await wait("wrong-room response surfaces a sync failure") { store.botRoomReadFailed }
        guard eventIDs() == ["event-1", "event-2"], store.botRoomSurfaceSnapshot()["loading"] as? Bool == false else {
            throw RPCError("Read failure hid cached history")
        }
        staleSnapshot = false; store.retryBotRoomRead()
        try await wait("exact-room response clears sync failure") { !store.botRoomReadFailed }
        store.draft = "保留草稿"
        await store.send()
        guard store.botError != nil, store.draft == "保留草稿" else { throw RPCError("ACK without a request identity consumed group draft") }
        await store.send()
        guard let unconfirmed = store.botError, store.draft == "保留草稿" else { throw RPCError("Unrelated ACK consumed group draft") }
        await store.refreshBotTeam()
        guard store.botError == unconfirmed else { throw RPCError("Passive refresh hid an unconfirmed send") }
        sendConfirmed = true
        await store.send()
        guard store.draft.isEmpty, sendRequests.count == 3, !sendRequests[0].isEmpty, Set(sendRequests).count == 1 else {
            throw RPCError("Delivery retry lost its original request identity")
        }
        teamPaused = true
        let heldRoster = Task { await store.refreshBotTeam() }
        try await wait("team read holds an older room roster") { teamWaiting }
        roomRevision = "2"; store.retryBotRoomRead()
        try await wait("focused response adopts the current room version") { store.activeBotRoom?.revision == "2" }
        guard eventIDs() == ["event-1", "event-2"] else { throw RPCError("Room rename discarded confirmed history") }
        let created = await store.createBotRoom(name: createdRoomID, members: [member, "member-b"])
        guard created, store.activeBotRoom?.id == createdRoomID else { throw RPCError("A held team poll blocked a confirmed room from opening") }
        teamPaused = false; await heldRoster.value
        try await wait("team read releases again") { !teamWaiting }
        guard store.activeBotRoom?.id == createdRoomID, store.botRooms.first(where: { $0.id == roomA })?.revision == "2" else {
            throw RPCError("Older team result reverted native room changes")
        }
        print("PASS: room loading and creation bypass a stalled roster, cursor reads preserve history, stale versions cannot revert updates, and uncertain sends reuse their original identity")
    }
}

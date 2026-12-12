import PiKit
@testable import Plaude

@main struct BotRoomCollaborationChecks {
    static func main() throws {
        let room = BotRoom(.object(["id": .string("room"), "memberIDs": .array([.string("a"), .string("b"), .string("a"), .string("c")])]))
        func task(_ id: String, _ member: String, _ status: String, _ time: Double, generation: Int = 1,
                  roomID: String = "room") -> JSON {
            .object(["id": .string(id), "roomID": .string(roomID), "targetID": .string(member), "status": .string(status),
                     "updatedAt": .number(time), "executionGeneration": .number(Double(generation)),
                     "result": .object(["text": .string("Unpublished work output")])])
        }
        func action(_ kind: String, _ id: String, _ member: String, _ generation: Int) -> JSON {
            .object(["kind": .string(kind), "task_id": .string(id), "member_id": .string(member),
                     "execution_generation": .number(Double(generation))])
        }
        func event(_ kind: String, _ id: String, _ member: String, roomID: String = "room", time: Double = 21) -> JSON {
            .object(["kind": .string(kind), "room_id": .string(roomID), "event_id": .string("event-" + id),
                     "created_at": .number(time),
                     "payload": .object(["task_id": .string(id), "member_id": .string(member), "text": .string("Published reply")])])
        }
        func require(_ condition: Bool, _ failure: String) throws {
            if !condition { throw RPCError(failure) }
        }

        let tasks = [task("newer-awaiting", "a", "queued", 20, generation: 0), task("current", "a", "running", 10, generation: 2),
                     task("prior", "a", "settled", 7), task("b-finished", "b", "settled", 18),
                     task("c-complete", "c", "settled", 15), task("foreign", "c", "running", 30, roomID: "another"),
                     task("removed-member", "d", "running", 40)]
        let events = [event("message.member", "prior", "a"), event("message.member", "b-finished", "b"),
                      event("message.member", "c-complete", "c", roomID: "another"), event("message.user", "c-complete", "c")]

        let active = BotRoomCollaboration.entries(room: room, tasks: tasks, pendingActions: [action("approval", "current", "a", 1)], events: events)
        try require(active.map(\.memberID) == ["a", "b", "c"], "Rows duplicated, reordered the roster or leaked another room")
        try require(active.map(\.status) == [.running, .replied, .completed], "An old permission or unpublished output changed status")
        try require(active.first?.taskID == "current" && active.first?.executionGeneration == 2, "Queued work hid the already-running attempt")

        let approved = BotRoomCollaboration.entries(room: room, tasks: tasks, pendingActions: [action("approval", "current", "a", 2)], events: events)
        try require(approved.first?.status == .approval && approved.map(\.id) == active.map(\.id), "Exact permission changed row identity or was hidden")

        let newer = tasks.filter { $0["id"].string != "newer-awaiting" }
            + [task("current", "a", "settled", 9, generation: 3), task("b-finished", "b", "failed", 19)]
        let terminal = BotRoomCollaboration.entries(room: room, tasks: newer, pendingActions: [],
            events: events + [event("turn.cancelled", "current", "a")])
        try require(terminal.map(\.status) == [.cancelled, .failed, .completed], "Superseded generation or an old reply hid a terminal result")
        try require(terminal.map(\.id) == active.map(\.id), "A later native generation remounted member rows")
        let staleCancel = BotRoomCollaboration.entries(room: room, tasks: newer, pendingActions: [],
            events: events + [event("message.member", "current", "a", time: 11), event("turn.cancelled", "current", "a", time: 8)])
        try require(staleCancel.first?.status == .replied, "Cancellation before a later attempt hid its published reply")

        let postponed = [task("retry-task", "a", "deferred", 8, generation: 2)]
        let staleRetry = BotRoomCollaboration.entries(room: room, tasks: postponed,
            pendingActions: [action("retry", "retry-task", "a", 1)], events: [])
        let nativeRetry = BotRoomCollaboration.entries(room: room, tasks: postponed,
            pendingActions: [action("retry", "retry-task", "a", 2)], events: [])
        try require(staleRetry.first?.status == .deferred && nativeRetry.first?.status == .retry, "Retry status ignored the native attempt generation")
        print("PASS: one status per room member, current work, exact approvals/retries, and proven native replies")
    }
}

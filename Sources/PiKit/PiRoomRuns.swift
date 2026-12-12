import Foundation

/// A room delivery has its own Pi process. Reuse the standard RPC client and
/// route its live confirms through the room's existing pending_actions surface.
@MainActor final class PiRoomRuns {
    final class Run {
        let worker: ACPClient
        let identity: [String:JSON]
        var pending: [String:JSON] = [:]
        @MainActor init(task: JSON, revision: JSON) {
            worker = ACPClient()
            identity = ["room_id":task["roomID"], "room_revision":revision, "member_id":task["targetID"],
                        "task_id":task["id"], "execution_generation":task["executionGeneration"]]
        }
        func offer(id: JSON, params: JSON) {
            let call = params["toolCall"], input = call["rawInput"]
            let detail = [input["command"].string, input["path"].string, call["content"].array.first?["text"].string ?? ""]
                .first { !$0.isEmpty } ?? ""
            var row = identity
            row["kind"] = .string("approval")
            row["request_id"] = id
            row["approval"] = .object(["description":call["title"], "command":.string(detail),
                                        "choices":.array([.string("once"),.string("deny")])])
            pending[id.string] = .object(row)
        }
    }
    private var running: [String:Run] = [:]
    private var lifetime = UUID()
    func stop() {
        lifetime = UUID()
        let previous = running
        running.removeAll()
        for run in previous.values { run.worker.stop() }
    }
    func request(_ fields: [String:JSON], executable: String, timeout: TimeInterval) async throws -> JSON {
        let token = lifetime, action = fields["action"]?.string, room = fields["room_id"]?.string ?? ""
        if action == "approve" {
            guard let task = fields["task_id"]?.string, let run = running[task],
                  run.identity.allSatisfy({ fields[$0.key] == $0.value }),
                  let id = fields["request_id"], run.pending[id.string] != nil,
                  let choice = fields["choice"]?.string, ["once","deny"].contains(choice) else { throw RPCError("群聊审批已过期。") }
            try run.worker.permission(id: id, optionID: choice == "once" ? "allow_once" : "reject_once")
            run.pending[id.string] = nil
            return .object(["approved":.bool(true)])
        }
        let response = try await DesktopBridge.call("bots", fields: fields, timeout: timeout)
        guard token == lifetime else { throw CancellationError() }
        for id in response["stopped"].array {
            if let run = running[id.string], run.identity["room_id"]?.string == room {
                running.removeValue(forKey: id.string)?.worker.stop()
            }
        }
        for task in response["dispatch"].array where task["roomID"].string == room {
            let id = task["id"].string
            guard running[id] == nil, let revision = fields["room_revision"] else { continue }
            let run = Run(task: task, revision: revision)
            running[id] = run
            run.worker.onPermission = { [weak run] id, params in run?.offer(id:id, params:params) }
            run.worker.onDialogExpired = { [weak run] _, id in run?.pending[id.string] = nil }
            Task { await execute(run, id: id, executable: executable, blocks: fields["blocks"]?.array ?? []) }
        }
        guard !running.isEmpty, case .object(var output) = response else { return response }
        func pending(_ state: JSON, room: String) -> JSON {
            let requests = running.values.filter { $0.identity["room_id"]?.string == room }
                .flatMap { $0.pending.values }.sorted { $0["request_id"].string < $1["request_id"].string }
            guard !requests.isEmpty, case .object(var copy) = state, case .object(var driver) = state["driver_status"] else { return state }
            driver["pending_actions"] = .array(state["driver_status"]["pending_actions"].array + requests)
            copy["driver_status"] = .object(driver)
            return .object(copy)
        }
        if action == "room_snapshot" { output["roomState"] = pending(response["roomState"], room:room) }
        if case .object(let states) = response["roomStates"] {
            output["roomStates"] = .object(Dictionary(uniqueKeysWithValues: states.map { ($0.key, pending($0.value, room:$0.key)) }))
        }
        return .object(output)
    }

    private func execute(_ run: Run, id: String, executable: String, blocks: [JSON]) async {
        var result = run.identity
        result["action"] = .string("room_result")
        defer {
            run.worker.stop()
            if running[id] === run { running[id] = nil }
        }
        do {
            let context = try await DesktopBridge.call("bot_context", fields:[
                "roomID":run.identity["room_id"]!, "botID":run.identity["member_id"]!, "revision":run.identity["room_revision"]!])
            let message = try await DesktopBridge.call("bots", fields:run.identity.merging(["action":.string("room_input")]) { _, new in new })
            // Retry has no composer draft. Only use the files captured with
            // this event, even if the originals on disk have since changed.
            var files = blocks
            if files.isEmpty {
                for attachment in message["attachments"].array {
                    guard running[id] === run else { throw CancellationError() }
                    let file = try await DesktopBridge.call("bots", fields: [
                        "action": .string("attachment"), "room_id": run.identity["room_id"]!,
                        "event_id": message["event_id"], "attachment_id": attachment["attachment_id"]])
                    guard file["attachment_id"] == attachment["attachment_id"],
                          let data = Data(base64Encoded: file["data_base64"].string),
                          data.count == attachment["size"].integer, data.count <= 5 * 1024 * 1024 else {
                        throw RPCError("群聊附件不完整。")
                    }
                    switch file["type"].string {
                    case "image":
                        files.append(.object(["type": .string("image"), "mimeType": file["mimeType"], "data": file["data_base64"]]))
                    case "resource":
                        files.append(.object(["type": .string("resource"), "resource": .object([
                            "uri": file["uri"], "text": .string(String(decoding: data, as: UTF8.self))])]))
                    default: throw RPCError("无法还原群聊附件。")
                    }
                }
            }
            guard running[id] === run else { throw CancellationError() }
            let answer = try await run.worker.roomReply(executable: executable, profile: context, message: message, blocks: files)
            result["status"] = .string("settled")
            result["text"] = .string(answer)
        } catch {
            result["status"] = .string(running[id] === run ? "deferred" : "cancelled")
        }
        // The store checks the original attempt generation again under its
        // lock. A result racing with Stop cannot resurrect a cancelled turn.
        for _ in 0..<2 {
            if (try? await DesktopBridge.call("bots", fields:result)) != nil { break }
        }
    }
}

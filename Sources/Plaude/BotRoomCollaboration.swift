import PiKit

/// Projects one current room status per member from native attempts. The main
/// transcript and the activity page still own their individual receipt rows.
enum BotRoomCollaboration {
    enum Status: String, Equatable {
        case queued, running, stopping, approval, retry, deferred, indeterminate
        case replied, completed, failed, cancelled

        var labelKey: String {
            switch self {
            case .queued: "已排队"
            case .running: "正在处理"
            case .stopping: "正在停止"
            case .approval: "需要确认"
            case .retry: "等待重试"
            case .deferred: "已暂缓"
            case .indeterminate: "需要核对执行结果"
            case .replied: "已回复"
            case .completed: "已完成"
            case .failed: "失败"
            case .cancelled: "已取消"
            }
        }

        var isWorking: Bool { self == .running || self == .stopping }
        var isFailure: Bool { self == .failed || self == .indeterminate }

        fileprivate var priority: Int {
            switch self {
            case .approval: 3
            case .running, .stopping: 2
            case .queued: 1
            default: 0
            }
        }
    }

    struct Entry: Identifiable, Equatable {
        let memberID: String
        let taskID: String
        let executionGeneration: Int
        let status: Status
        var id: String { memberID }
    }

    private struct Work: Hashable {
        let member: String
        let task: String
    }

    private struct Attempt: Hashable {
        let work: Work
        let generation: Int
    }

    private struct TaskRow {
        let attempt: Attempt
        let status: Status
        let updatedAt: Double
        let order: Int

        func isMoreRecent(than other: Self) -> Bool {
            updatedAt == other.updatedAt ? order > other.order : updatedAt > other.updatedAt
        }
    }

    static func entries(room: BotRoom, tasks: [JSON], pendingActions: [JSON], events: [JSON]) -> [Entry] {
        var members = Set<String>()
        let roster = room.memberIDs.filter { !$0.isEmpty && members.insert($0).inserted }
        let approvals = pendingAttempts(pendingActions, kind: "approval")
        let retries = pendingAttempts(pendingActions, kind: "retry")
        var newestByTask: [Work: TaskRow] = [:]
        for (order, row) in tasks.enumerated() where row["roomID"].string == room.id {
            let work = Work(member: row["targetID"].string, task: row["id"].string)
            guard members.contains(work.member), !work.task.isEmpty else { continue }
            let attempt = Attempt(work: work, generation: generation(row["executionGeneration"]))
            let source = row["status"].string
            let status: Status?
            switch source {
            case "running" where approvals.contains(attempt): status = .approval
            case "deferred" where retries.contains(attempt): status = .retry
            case "settled": status = .completed
            case "queued", "running", "stopping", "deferred", "indeterminate", "failed", "cancelled":
                status = Status(rawValue: source)
            default: status = nil
            }
            guard let status else { continue }
            let updatedAt: Double
            if case .number(let timestamp) = row["updatedAt"], timestamp.isFinite { updatedAt = timestamp }
            else { updatedAt = 0 }
            let entry = TaskRow(attempt: attempt, status: status, updatedAt: updatedAt, order: order)
            if let previous = newestByTask[work], attempt.generation < previous.attempt.generation
                || attempt.generation == previous.attempt.generation && !entry.isMoreRecent(than: previous) { continue }
            newestByTask[work] = entry
        }

        var current: [String: TaskRow] = [:]
        for row in newestByTask.values {
            let member = row.attempt.work.member
            if let previous = current[member], row.status.priority < previous.status.priority
                || row.status.priority == previous.status.priority && !row.isMoreRecent(than: previous) { continue }
            current[member] = row
        }

        var terminal = Set(current.values.filter { $0.status == .completed || $0.status == .failed }.map(\.attempt.work))
        var published: [Work: Status] = [:]
        if !terminal.isEmpty {
            for event in events.reversed() where event["room_id"].string == room.id && !event["event_id"].string.isEmpty {
                let payload = event["payload"]
                let work = Work(member: payload["member_id"].string, task: payload["task_id"].string)
                guard terminal.contains(work), let attempt = current[work.member], applies(event, to: attempt) else { continue }
                switch event["kind"].string {
                case "turn.cancelled": published[work] = .cancelled
                case "turn.failed": published[work] = .failed
                case "turn.settled" where payload["passed"] == .bool(true): published[work] = .completed
                case "message.member" where !payload["text"].string.isEmpty: published[work] = .replied
                default: continue
                }
                terminal.remove(work)
                if terminal.isEmpty { break }
            }
        }

        return roster.compactMap { member in
            guard let row = current[member] else { return nil }
            let publication = published[row.attempt.work]
            let status = publication == .replied && row.status == .failed ? row.status : publication ?? row.status
            return Entry(memberID: member, taskID: row.attempt.work.task, executionGeneration: row.attempt.generation, status: status)
        }
    }

    private static func applies(_ event: JSON, to row: TaskRow) -> Bool {
        let eventGeneration = event["payload"]["execution_generation"]
        if !eventGeneration.isNull { return generation(eventGeneration) == row.attempt.generation }
        // Pi leaves the generation off permanent events. A publication
        // for this attempt follows its native terminal timestamp.
        if case .number(let timestamp) = event["created_at"], row.updatedAt > 0 { return timestamp >= row.updatedAt }
        return row.attempt.generation <= 1
    }

    private static func pendingAttempts(_ actions: [JSON], kind: String) -> Set<Attempt> {
        Set(actions.compactMap { action in
            let execution = generation(action["execution_generation"])
            guard action["kind"].string == kind, execution > 0 else { return nil }
            return Attempt(work: Work(member: action["member_id"].string, task: action["task_id"].string), generation: execution)
        })
    }

    private static func generation(_ wire: JSON) -> Int {
        guard case .number(let number) = wire, let value = Int(exactly: number), value >= 0 else { return 0 }
        return value
    }
}

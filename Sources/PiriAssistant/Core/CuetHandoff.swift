import Foundation
import CryptoKit
import SwiftUI

/// Persistent session record for every real Cuet -> Duet or Cuet -> Background Worker handoff,
/// structured analogously to `BotCallRecord` / `CodeCallDeck` so handoffs can be inspected,
/// tracked live, and jumped to directly from reply cards or the compact handoff deck.
struct CuetHandoffRecord: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Equatable, Sendable {
        case duetTask
        case duetChat
        case duetOpen
        case backgroundTask

        var badge: String {
            switch self {
            case .duetTask: "Duet 任务"
            case .duetChat: "Duet 对话"
            case .duetOpen: "Duet 频道"
            case .backgroundTask: "后台任务"
            }
        }

        var actionTitle: String {
            switch self {
            case .duetTask: "查看任务"
            case .duetChat, .duetOpen: "前往 Duet"
            case .backgroundTask: "查看任务"
            }
        }

        var opensTaskPanel: Bool {
            self == .duetTask || self == .backgroundTask
        }
    }

    enum Status: String, Codable, Equatable, Sendable {
        case running
        case handedOff
        case review
        case completed
        case failed
        case cancelled

        var label: String {
            switch self {
            case .running: "运行中"
            case .review: "需要核对"
            case .handedOff: "已交接"
            case .completed: "已完成"
            case .failed: "未完成"
            case .cancelled: "已停止"
            }
        }

        var isActive: Bool { self == .running }
    }

    let id: String
    let kind: Kind
    var title: String
    var detail: String
    let channelID: String
    var taskID: String?
    var status: Status
    var resultSummary: String?
    let createdAt: Date
    var updatedAt: Date
    var originConversationID: UUID? = nil
    var completionDelivered: Bool? = nil
    var duetRun: Int? = nil

    var completionArchiveID: UUID? {
        guard let taskID, let original = UUID(uuidString: taskID) else { return nil }
        guard let duetRun, duetRun > 1 else { return original }
        let bytes = Array(SHA256.hash(data: Data(("cuet-completion/" + taskID + "/" + String(duetRun)).utf8)).prefix(16))
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

}

/// Live store owning Cuet's task & Duet handoff history for the current profile.
/// Persists completed/handed-off records per profile (like `BotCallRecordStore`) and updates
/// active background tasks in place without creating duplicates.
@MainActor
final class CuetHandoffStore: ObservableObject {
    @Published private(set) var records: [CuetHandoffRecord] = []
    private var storageURL: URL?

    var activeCount: Int {
        records.reduce(0) { $0 + ($1.status.isActive ? 1 : 0) }
    }

    // The scheduler can publish a snapshot before the scheduling RPC returns.
    @Published private var duetJobs: [String: CuetDuetJobSnapshot] = [:]
    var openArtifact: ((CuetJobArtifact, Bool, String, String, Int) -> CuetJobArtifactAccess)?

    func artifacts(for receipt: PiriReplyCard.Handoff) -> [CuetJobArtifact] {
        guard receipt.kind == .duetTask, let id = receipt.taskID, liveRecord(for: receipt)?.taskID == id, let job = duetJobs[id], job.channel == receipt.channelID,
              ["done", "review"].contains(job.status), job.run != nil else { return [] }
        return job.artifacts
    }

    func accessArtifact(_ artifact: CuetJobArtifact, preview: Bool, receipt: PiriReplyCard.Handoff) -> CuetJobArtifactAccess {
        guard let id = receipt.taskID, let run = duetJobs[id]?.run,
              artifacts(for: receipt).contains(artifact) else { return .unavailable }
        return openArtifact?(artifact, preview, receipt.channelID, id, run) ?? .unavailable
    }

    private func jobStatus(_ raw: String) -> CuetHandoffRecord.Status? {
        switch raw {
        case "starting", "offered", "running": return .running
        case "scheduled": return .handedOff
        case "done": return .completed
        case "review": return .review
        case "failed": return .failed
        case "cancelled": return .cancelled
        default: return nil
        }
    }

    func markDuetJobCancelled(id: String, channel: String) {
        var jobs = duetJobs
        let run = jobs[id]?.run ?? records.first { $0.taskID == id && $0.channelID == channel }?.duetRun
        jobs[id] = .init(channel: channel, status: "cancelled", finishedAt: .now, run: run)
        syncDuetJobs(jobs)
    }

    func syncDuetJobs(_ jobs: [String: CuetDuetJobSnapshot]) {
        var acceptedJobs = jobs
        var updated = records
        for (index, record) in records.enumerated() where record.kind == .duetTask {
            guard let id = record.taskID, let job = jobs[id], job.channel == record.channelID,
                  let status = jobStatus(job.status) else { continue }
            if let oldRun = record.duetRun, let incoming = job.run, incoming < oldRun {
                acceptedJobs[id] = duetJobs[id]
                continue
            }
            let newRun = record.duetRun.map { old in job.run.map { $0 > old } ?? false } ?? false
            if let run = job.run { updated[index].duetRun = run }
            let terminal = ![CuetHandoffRecord.Status.running, .handedOff].contains(status)
            if !newRun, [.completed, .failed, .review, .cancelled].contains(record.status), !terminal { continue }
            if newRun || record.status != status || (job.result != nil && record.resultSummary != job.result) {
                updated[index].status = status
                if newRun { updated[index].completionDelivered = false }
                if status == .cancelled { updated[index].completionDelivered = true }
                if newRun || job.result != nil { updated[index].resultSummary = job.result }
                updated[index].updatedAt = job.finishedAt ?? Date()
            }
        }
        if duetJobs != acceptedJobs { duetJobs = acceptedJobs }
        guard records != updated else { return }
        records = updated
        persist()
    }

    func pendingDuetCompletion(channel: String) -> CuetHandoffRecord? {
        records.first {
            $0.kind == .duetTask && $0.channelID == channel && $0.completionDelivered == false
            && [.completed, .failed, .review].contains($0.status)
        }
    }

    func markDuetCompletionDelivered(id: String, channel: String, run: Int?) {
        guard let index = records.firstIndex(where: { $0.taskID == id && $0.channelID == channel
            && $0.kind == .duetTask && $0.duetRun == run && $0.completionDelivered == false
            && [.completed, .failed, .review].contains($0.status) }) else { return }
        records[index].completionDelivered = true
        persist()
    }

    func records(forChannel channelID: String) -> [CuetHandoffRecord] {
        let normalized = channelID.isEmpty ? "main" : channelID
        return records.reversed().filter {
            let entry = $0.channelID.isEmpty ? "main" : $0.channelID
            return entry == normalized
        }
    }

    func load(directory: URL) {
        duetJobs.removeAll()
        storageURL = directory.appending(path: "handoffs.json")
        guard let storageURL, let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([CuetHandoffRecord].self, from: data) else {
            records = []
            return
        }
        // Any previously running task across a cold restart is no longer live in this process.
        records = decoded.map { item in
            var copy = item
            if copy.status == .running { copy.status = .handedOff }
            return copy
        }
    }

    @discardableResult
    func recordDuet(action: CuetDuetAction, channelID: String, voiceConversationID: UUID? = nil) -> CuetHandoffRecord {
        let now = Date()
        let kind: CuetHandoffRecord.Kind
        let title: String
        let detail: String
        var taskID: String?
        switch action {
        case .open:
            kind = .duetOpen
            title = "已切换到 Duet 频道"
            detail = "当前对话上下文已同步，可直接在频道内继续。"
        case .chat(let request):
            kind = .duetChat
            title = Self.compactTitle(from: request, fallback: "已发起 Duet 对话")
            detail = request
        case .task(let request, let id):
            taskID = id.uuidString
            if let existing = records.last(where: { $0.kind == .duetTask && $0.taskID == taskID && $0.channelID == channelID }) {
                return existing
            }
            kind = .duetTask
            title = Self.compactTitle(from: request, fallback: "已指派 Duet 任务")
            detail = request
        }
        let job = taskID.flatMap { duetJobs[$0] }.flatMap { $0.channel == channelID ? $0 : nil }
        let record = CuetHandoffRecord(
            id: "handoff-" + (taskID ?? UUID().uuidString),
            kind: kind,
            title: title,
            detail: detail,
            channelID: channelID,
            taskID: taskID,
            status: job.flatMap { jobStatus($0.status) } ?? .handedOff,
            resultSummary: job?.result,
            createdAt: now,
            updatedAt: job?.finishedAt ?? now,
            originConversationID: voiceConversationID,
            completionDelivered: kind == .duetTask ? job?.status == "cancelled" : nil,
            duetRun: job?.run
        )
        append(record)
        persist()
        return record
    }

    @discardableResult
    func recordBackgroundTask(_ item: PiriBackgroundTaskItem) -> CuetHandoffRecord {
        let mappedStatus = Self.mapStatus(item.status)
        if let idx = records.firstIndex(where: { $0.kind == .backgroundTask && $0.taskID == item.id }) {
            records[idx].title = item.title
            records[idx].detail = item.request
            records[idx].status = mappedStatus
            records[idx].resultSummary = item.result.isEmpty ? nil : item.result
            records[idx].updatedAt = item.finishedAt ?? Date()
            persist()
            return records[idx]
        }
        let record = CuetHandoffRecord(
            id: "handoff-bg-" + item.id,
            kind: .backgroundTask,
            title: item.title,
            detail: item.request,
            channelID: item.channelID,
            taskID: item.id,
            status: mappedStatus,
            resultSummary: item.result.isEmpty ? nil : item.result,
            createdAt: item.startedAt,
            updatedAt: item.finishedAt ?? item.startedAt
        )
        append(record)
        persist()
        return record
    }

    func sync(with items: [PiriBackgroundTaskItem]) {
        var changed = false
        for item in items {
            let status = Self.mapStatus(item.status)
            let summary = item.result.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedSummary = summary.isEmpty ? nil : summary
            if let idx = records.firstIndex(where: { $0.kind == .backgroundTask && $0.taskID == item.id }) {
                if records[idx].status != status || records[idx].resultSummary != normalizedSummary || records[idx].title != item.title {
                    records[idx].title = item.title
                    records[idx].status = status
                    records[idx].resultSummary = normalizedSummary
                    records[idx].updatedAt = item.finishedAt ?? Date()
                    changed = true
                }
            }
        }
        if changed {
            persist()
        }
    }

    func liveRecord(for card: PiriReplyCard.Handoff) -> CuetHandoffRecord? {
        records.last { $0.id == card.id && $0.channelID == card.channelID && $0.kind == card.kind }
    }

    func clearChannel(_ channelID: String) {
        let normalized = channelID.isEmpty ? "main" : channelID
        let before = records.count
        records.removeAll { ($0.channelID.isEmpty ? "main" : $0.channelID) == normalized && !$0.status.isActive }
        if records.count != before { persist() }
    }

    private func append(_ record: CuetHandoffRecord) {
        records.append(record)
        if records.count > 32 {
            // Do not evict work which still owns a background run or unread completion.
            let retained = records.filter { $0.status.isActive || $0.completionDelivered == false }
            let recent = records.suffix(32)
            let keep = Set((retained + recent).map(\.id))
            records.removeAll { !keep.contains($0.id) }
        }
    }

    private func persist() {
        guard let storageURL else { return }
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    private static func mapStatus(_ status: PiriBackgroundTaskItem.Status) -> CuetHandoffRecord.Status {
        switch status {
        case .running: .running
        case .completed: .completed
        case .failed: .failed
        case .cancelled: .cancelled
        }
    }

    private static func compactTitle(from request: String, fallback: String) -> String {
        let firstLine = request
            .split(whereSeparator: \.isNewline)
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        guard !firstLine.isEmpty else { return fallback }
        return firstLine.count > 34 ? String(firstLine.prefix(34)) + "…" : firstLine
    }
}

/// Environment hooks so handoff cards anywhere (floating reply card, Duet channel card, inline selection card)
/// can jump straight to the target Duet channel or stop an active background task.
private struct CuetOpenHandoffKey: EnvironmentKey {
    static let defaultValue: (PiriReplyCard.Handoff) -> Bool = { _ in false }
}

private struct CuetStopHandoffTaskKey: EnvironmentKey {
    static let defaultValue: (String) -> Void = { _ in }
}

private struct CuetHandoffStoreKey: EnvironmentKey {
    static let defaultValue: CuetHandoffStore? = nil
}

extension EnvironmentValues {
    var cuetOpenHandoff: (PiriReplyCard.Handoff) -> Bool {
        get { self[CuetOpenHandoffKey.self] }
        set { self[CuetOpenHandoffKey.self] = newValue }
    }

    var cuetStopHandoffTask: (String) -> Void {
        get { self[CuetStopHandoffTaskKey.self] }
        set { self[CuetStopHandoffTaskKey.self] = newValue }
    }

    var cuetHandoffStore: CuetHandoffStore? {
        get { self[CuetHandoffStoreKey.self] }
        set { self[CuetHandoffStoreKey.self] = newValue }
    }
}

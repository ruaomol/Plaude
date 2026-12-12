import Foundation

/// Read-only projection of the original Pi cron store. All writes go through its CLI.
public struct ScheduledJob: Identifiable, Equatable, Sendable {
    public let raw: JSON
    public init(_ raw: JSON) { self.raw = raw }
    public var id: String { raw["id"].string }
    public var name: String { raw["name"].string }
    public var prompt: String { raw["prompt"].string }
    public var workdir: String { raw["workdir"].string }
    public var enabled: Bool { raw["enabled"] == .bool(true) }
    public var state: String { raw["state"].string }
    public var schedule: String {
        let value = raw["schedule"]
        if value["kind"].string == "cron" { return value["expr"].string }
        if value["kind"].string == "interval", let minutes = value["minutes"].integer { return "every \(minutes)m" }
        if value["kind"].string == "once" { return value["run_at"].string }
        return raw["schedule_display"].string
    }
    public var displaySchedule: String { raw["schedule_display"].string }
    public var nextRun: String { raw["next_run_at"].string }
    public var lastRun: String { raw["last_run_at"].string }
    public var lastStatus: String { raw["last_status"].string }
    public var lastError: String { raw["last_error"].string }
    public static func read(home: URL = PiRuntime.home) throws -> [ScheduledJob] {
        let file = home.appendingPathComponent("cron/jobs.json")
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 16 * 1024 * 1024 else { throw RPCError("定时任务索引超过读取上限") }
        return try JSONDecoder().decode(JSON.self, from: Data(contentsOf: file))["jobs"].array.map(ScheduledJob.init).filter { !$0.id.isEmpty }
    }
}

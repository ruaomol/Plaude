import AppKit
import SwiftUI
import PiKit

struct ScheduledDraft: Identifiable {
    let id = UUID()
    var jobID: String?
    var name = ""
    var prompt = ""
    var schedule = "0 9 * * 1-5"
    var workdir = ""
    var enabled = true
}

@MainActor final class ScheduledTaskStore: ObservableObject {
    @Published var jobs: [ScheduledJob] = []
    @Published var editor: ScheduledDraft?
    @Published private(set) var profile = "default"
    @Published var loading = false
    @Published var error: String?
    @Published var notice: String?
    @Published var workingID: String?
    @Published var gatewayReady = false
    @Published var keepAwake: Bool {
        didSet {
            defaults.set(keepAwake, forKey: Self.keepAwakeDefaultsKey)
            updateActivity()
        }
    }
    @Published var output: LocalArtifact?
    var isEditing: Bool { editor != nil }
    private var activity: NSObjectProtocol?
    private var polling: Task<Void, Never>?
    private var scheduledGatewayStartup: Task<Void, Never>?
    private var ensuring = false
    private var running = false
    private var launcherReady = false
    private var revision = UUID()
    private var pendingProfile: String?
    private let defaults: UserDefaults
    private static let keepAwakeDefaultsKey = "claudex.scheduledTasks.keepAwake"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        keepAwake = defaults.bool(forKey: Self.keepAwakeDefaultsKey)
    }
    func configure(profile requested: String) {
        let name = requested.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard name.range(of: "^[a-z0-9][a-z0-9_-]{0,63}$", options: .regularExpression) != nil else {
            error = "无效的 Pi 配置名称"; return
        }
        // A cron run can last an hour. Finish every command under its captured
        // profile before applying the most recent account switch.
        guard workingID == nil else { pendingProfile = name; return }
        pendingProfile = nil
        guard profile != name else { return }
        profile = name; revision = UUID()
        jobs = []; gatewayReady = false; ensuring = false; loading = false
        editor = nil; output = nil; error = nil; notice = nil
        if running { Task { @MainActor [weak self] in await self?.refresh() } }
    }
    private func home(for profile: String) -> URL {
        profile == "default" ? PiRuntime.home : PiRuntime.home.appendingPathComponent("profiles").appendingPathComponent(profile)
    }
    private func finishMutation() {
        workingID = nil
        if let pendingProfile { configure(profile: pendingProfile) }
    }
    func start() {
        guard polling == nil else { return }
        running = true; updateActivity()
        polling = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await refresh()
                guard !Task.isCancelled else { return }
                await ensureGatewayForScheduledJobs()
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
            }
        }
    }
    func launcherInstalled() {
        guard !launcherReady else { return }
        launcherReady = true
        scheduledGatewayStartup = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            await ensureGatewayForScheduledJobs()
            scheduledGatewayStartup = nil
        }
    }
    private func ensureGatewayForScheduledJobs() async {
        guard running, launcherReady, !gatewayReady, jobs.contains(where: \.enabled) else { return }
        await ensureGateway()
    }
    func stop() {
        scheduledGatewayStartup?.cancel(); scheduledGatewayStartup = nil
        polling?.cancel(); polling = nil; running = false
        updateActivity()
    }
    func refresh() async {
        let requestRevision = revision, requestHome = home(for: profile)
        loading = jobs.isEmpty
        defer { if revision == requestRevision { loading = false } }
        do {
            let result = try await Task.detached { try ScheduledJob.read(home: requestHome) }.value
            guard revision == requestRevision else { return }
            jobs = result
        } catch {
            guard revision == requestRevision else { return }
            self.error = "无法读取 Pi 定时任务：\(error.localizedDescription)"
        }
    }
    func ensureGateway() async {
        guard launcherReady else {
            error = InterfaceLanguage.text("请等待 Pi 连接就绪后重试。")
            return
        }
        guard !ensuring else { return }
        let requestRevision = revision, requestProfile = profile
        ensuring = true; defer { if revision == requestRevision { ensuring = false } }
        do {
            let data = try await CLICommand.output(executable: PiRuntime.executable, profile: requestProfile, arguments: ["gateway", "ensure", "--json", "--timeout", "30"], timeout: 40)
            let result = try JSONDecoder().decode(JSON.self, from: data)
            guard revision == requestRevision else { return }
            gatewayReady = result["state"].string == "ready"
            if !gatewayReady { error = "Pi 调度服务尚未就绪：\(result["reason_code"].string)" }
        } catch {
            guard revision == requestRevision else { return }
            gatewayReady = false; self.error = "调度服务启动失败：\(error.localizedDescription)"
        }
    }
    func save(_ draft: ScheduledDraft) async -> Bool {
        guard workingID == nil, editor?.id == draft.id else { return false }
        let requestProfile = profile
        workingID = draft.jobID ?? "new"; error = nil; notice = nil
        defer { finishMutation() }
        do {
            var arguments: [String]
            if let id = draft.jobID {
                arguments = ["cron", "edit", id, "--name", draft.name, "--prompt", draft.prompt, "--schedule", draft.schedule, "--workdir", draft.workdir]
            } else {
                arguments = ["cron", "create", draft.schedule, draft.prompt, "--name", draft.name, "--deliver", "local"]
                if !draft.workdir.isEmpty { arguments += ["--workdir", draft.workdir] }
                if !draft.enabled { arguments += ["--paused", "--paused-reason", "在 Plaude 中创建为暂停状态"] }
            }
            _ = try await CLICommand.output(executable: PiRuntime.executable, profile: requestProfile, arguments: arguments)
            if let id = draft.jobID, jobs.first(where: { $0.id == id })?.enabled != draft.enabled {
                _ = try await CLICommand.output(executable: PiRuntime.executable, profile: requestProfile, arguments: ["cron", draft.enabled ? "resume" : "pause", id])
            }
            await refresh()
            editor = nil; notice = "定时任务已保存"
            if draft.enabled { await ensureGateway() }
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    func perform(_ action: String, job: ScheduledJob) async {
        guard workingID == nil, jobs.contains(where: { $0.id == job.id }) else { return }
        let requestProfile = profile
        if action == "run" && !job.enabled { notice = "任务已暂停，请先恢复再运行"; return }
        workingID = job.id; error = nil; notice = nil
        defer { finishMutation() }
        do {
            if action == "run" || action == "resume" { await ensureGateway(); guard gatewayReady else { return } }
            let result = try await CLICommand.output(executable: PiRuntime.executable, profile: requestProfile, arguments: ["cron", action, job.id], timeout: action == "run" ? 3600 : 15)
            await refresh()
            if action == "run", let reply = String(data: result, encoding: .utf8), !reply.contains("Ran now: succeeded") {
                notice = reply.trimmingCharacters(in: .whitespacesAndNewlines); return
            }
            notice = action == "run" ? "任务执行结束，可以查看结果" : action == "pause" ? "任务已暂停" : action == "resume" ? "任务已恢复" : "任务已删除"
        } catch { self.error = error.localizedDescription; await refresh() }
    }
    func edit(_ job: ScheduledJob) { guard workingID == nil, jobs.contains(where: { $0.id == job.id }) else { return }; error = nil; editor = ScheduledDraft(jobID: job.id, name: job.name, prompt: job.prompt, schedule: job.schedule, workdir: job.workdir, enabled: job.enabled) }
    func showOutput(_ job: ScheduledJob) {
        guard jobs.contains(where: { $0.id == job.id }) else { return }
        let directory = home(for: profile).appendingPathComponent("cron/output").appendingPathComponent(job.id)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let latest = files.filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent > $1.lastPathComponent }.first
        if let latest, let artifact = LocalArtifact(url: latest) { output = artifact }
        else { notice = "任务还没有生成结果" }
    }
    private func updateActivity() {
        if running && keepAwake {
            if activity == nil { activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiatedAllowingIdleSystemSleep], reason: "Plaude 定时任务保持电脑唤醒") }
        } else if let activity {
            ProcessInfo.processInfo.endActivity(activity); self.activity = nil
        }
    }
}

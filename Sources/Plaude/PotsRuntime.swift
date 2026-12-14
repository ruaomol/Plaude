import Foundation
import PiKit
import CryptoKit
import PiriAssistant

struct PotsJob: Identifiable, Equatable {
    let id: String, kind: String, target: String, title: String, status: String, session: String, cron: String
    let at: Date
    let run: Int
    let fromCuet: Bool
    let result: String?
    let artifacts: [CuetJobArtifact]
    let finishedAt: Date?
    let unread: Bool
    var active: Bool { ["starting", "offered", "running"].contains(status) }
    var token: String { "\(id)_\(run)" }
    init?(_ row: JSON) {
        id = row["id"].string
        kind = row["kind"].string
        target = row["target"].string
        title = row["title"].string
        session = row["session"].string
        status = row["status"].string
        cron = row["cron"].string
        guard UUID(uuidString: id) != nil, ["dot","bot"].contains(kind),
              !target.isEmpty, let ms = row["at"].integer, let generation = row["run"].integer else { return nil }
        at = Date(timeIntervalSince1970: Double(ms) / 1000)
        run = generation
        unread = row["unread"] == .bool(true)
        fromCuet = kind == "dot" && cron.isEmpty && row["fromCuet"] == .bool(true)
        result = fromCuet && !row["resultSummary"].string.isEmpty ? row["resultSummary"].string : nil
        if fromCuet, ["done", "review"].contains(status), let data = try? JSONEncoder().encode(row["artifacts"]) {
            artifacts = Array(((try? JSONDecoder().decode([CuetJobArtifact].self, from: data)) ?? []).prefix(24))
        } else { artifacts = [] }
        finishedAt = row["finishedAt"].integer.map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }
    var fields: [String: JSON] { ["id": .string(id), "run": .number(Double(run))] }
}

/// One private pipe and one Pi Durable scheduler per open Plaude profile.
/// The worker cannot select a session or respond to an approval on its own.
@MainActor final class PotsRuntime {
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private let writer = DispatchQueue(label: "Plaude.Pots.writer")
    private var waiting: [String: CheckedContinuation<JSON, Error>] = [:]
    private var closed = false
    private var lock: FileHandle?
    let owner: String
    var event: ((JSON) -> Void)?
    var disconnected: (() -> Void)?

    static func directory(for profile: String) -> URL {
        let digest = SHA256.hash(data: Data(profile.utf8)).map { String(format: "%02x", $0) }.joined()
        return PiRuntime.root.appendingPathComponent("state/pots/" + digest, isDirectory: true)
    }
    private func jobWorkspace(_ id: String) -> URL? {
        guard UUID(uuidString: id) != nil else { return nil }
        return Self.directory(for: owner).appendingPathComponent("CuetProjects", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
    }

    func openJobWorkspace(_ id: String) throws -> URL {
        guard let folder = jobWorkspace(id) else { throw RPCError("无效的 Duet 工作目录。") }
        let projects = folder.deletingLastPathComponent()
        let profileDirectory = Self.directory(for: owner).resolvingSymlinksInPath().standardizedFileURL
        let expected = profileDirectory.appendingPathComponent("CuetProjects", isDirectory: true).path
        let files = FileManager.default
        if !files.fileExists(atPath: projects.path) {
            try files.createDirectory(at: projects, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
        }
        let projectValues = try projects.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard projects.resolvingSymlinksInPath().standardizedFileURL.path == expected,
              projectValues.isDirectory == true, projectValues.isSymbolicLink != true else {
            throw RPCError("Duet 工作目录不可用。")
        }
        if !files.fileExists(atPath: folder.path) {
            try files.createDirectory(at: folder, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
        }
        let jobValues = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard folder.resolvingSymlinksInPath().standardizedFileURL.deletingLastPathComponent().path == expected,
              jobValues.isDirectory == true, jobValues.isSymbolicLink != true else {
            throw RPCError("Duet 工作目录不可用。")
        }
        return folder
    }

    func jobArtifacts(_ id: String) -> [CuetJobArtifact] {
        CuetJobArtifacts.inspect(profileDirectory: Self.directory(for: owner), jobID: id)
    }

    init(profile: String) throws {
        owner = profile
        let directory = Self.directory(for: profile)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("journal.lock")
        let fd = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw RPCError("无法打开后台任务记录。") }
        lock = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw RPCError("后台任务记录正在使用中。") }
        let candidates = [PiRuntime.root.appendingPathComponent("bin/node").path, "/opt/homebrew/bin/node", "/usr/local/bin/node",
                          fm.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/node").path]
        guard let node = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw RPCError("后台任务需要 Node.js 22.19 或更高版本。")
        }
        let packaged = DesktopBridge.resources.appendingPathComponent("Pots/worker.mjs")
        let source = PlaudeEdition.resourceRoot.appendingPathComponent(".build/Pots/worker.mjs")
        let program = Bundle.main.bundleURL.pathExtension == "app" ? packaged : source
        guard fm.fileExists(atPath: program.path) else { throw RPCError("未找到后台任务组件。") }
        process.executableURL = URL(fileURLWithPath: node)
        process.arguments = [program.path, directory.appendingPathComponent("journal.sqlite").path]
        process.environment = ["HOME": PiRuntime.userHome.path, "LANG":"en_US.UTF-8", "PATH":"/usr/bin:/bin"]
        process.currentDirectoryURL = directory
        process.standardInput = input; process.standardOutput = output
        process.standardError = FileHandle.standardError
        try process.run()
        let stream = output.fileHandleForReading
        Task.detached { [weak self] in
            var framer = RPCFramer()
            do {
                while true {
                    let data = stream.availableData
                    if data.isEmpty { break }
                    for message in try framer.append(data) { await self?.receive(message) }
                }
            } catch {}
            await self?.finish()
        }
    }

    func send(_ op: String, _ fields: [String: JSON]) async throws -> JSON {
        guard !closed, process.isRunning else { throw RPCError("后台任务连接已断开。") }
        var row = fields
        let id = UUID().uuidString
        row["request"] = .string(id); row["op"] = .string(op)
        let bytes = try JSONEncoder().encode(JSON.object(row)) + Data([10])
        let handle = input.fileHandleForWriting
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            writer.async { [weak self] in
                do { try handle.write(contentsOf: bytes) }
                catch { Task { @MainActor in self?.finish() } }
            }
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(20))
                self?.waiting.removeValue(forKey: id)?.resume(throwing: RPCError("后台任务没有响应。"))
            }
        }
    }
    private func receive(_ row: JSON) {
        guard !closed else { return }
        if let reply = waiting.removeValue(forKey: row["reply"].string) {
            if row["error"].isNull { reply.resume(returning: row["result"]) }
            else { reply.resume(throwing: RPCError("无法保存后台任务。")) }
        } else if !row["event"].isNull { event?(row) }
    }
    func close() {
        event = nil; disconnected = nil
        finish()
    }
    private func finish() {
        guard !closed else { return }
        closed = true
        for reply in waiting.values { reply.resume(throwing: RPCError("后台任务连接已断开。")) }
        waiting.removeAll()
        let handle = input.fileHandleForWriting, worker = process, held = lock
        lock = nil
        writer.async {
            try? handle.close()
            worker.waitUntilExit()
            try? held?.close()
        }
        disconnected?()
    }
}

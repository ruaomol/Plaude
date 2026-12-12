import Darwin
import Foundation

public struct AntigravityACPKey: Hashable, Sendable {
    public let profileID: String
    public let botID: String
    public let workspace: String
    public init(profileID: String, botID: String, workspace: String) {
        self.profileID = profileID; self.botID = botID; self.workspace = workspace
    }
}

public struct AntigravityACPEvent: Sendable {
    public let method: String
    public let params: JSON
    public let requestID: JSON
    public let permissionGeneration: UUID?
    public init(method: String, params: JSON, requestID: JSON = .null, permissionGeneration: UUID? = nil) {
        self.method = method; self.params = params; self.requestID = requestID; self.permissionGeneration = permissionGeneration
    }
}

public struct AntigravityACPResult: Sendable {
    public let sessionID: String
    public let text: String
    public let response: JSON
}

/// A persisted Antigravity conversation returned by `session/list`.
public struct AntigravityACPSession: Sendable {
    public let id: String
    public let cwd: String
    public let title: String
    public let updatedAt: String
    public init(id: String, cwd: String, title: String, updatedAt: String) {
        self.id = id; self.cwd = cwd; self.title = title; self.updatedAt = updatedAt
    }
}

/// Long-lived official `agy acp` process pool. Each key is serialized and
/// reused. Different keys are bounded and idle-reaped.
public actor AntigravityACPManager {
    public static let shared = AntigravityACPManager()
    private let maxRuntimes: Int
    private let idleSeconds: TimeInterval
    private let executable: URL?
    private let geminiDirectory: URL?
    private var runtimes: [AntigravityACPKey: Runtime] = [:]
    private var pending: [AntigravityACPKey: [Int: CheckedContinuation<JSON, Error>]] = [:]
    private var nextIDs: [AntigravityACPKey: Int] = [:]
    private var buffers: [AntigravityACPKey: Data] = [:]
    private var busy = Set<AntigravityACPKey>()
    private var lastUsed: [AntigravityACPKey: ContinuousClock.Instant] = [:]
    private var lastActivity: [AntigravityACPKey: ContinuousClock.Instant] = [:]
    private var callbacks: [AntigravityACPKey: (@Sendable (AntigravityACPEvent) -> Void)] = [:]
    private var turnText: [AntigravityACPKey: String] = [:]
    private var approvalPolicies: [AntigravityACPKey: String] = [:]
    private var interactivePermissions = Set<AntigravityACPKey>()
    private struct PendingPermission {
        let rpcID: JSON
        let optionIDs: Set<String>
    }
    private struct PendingQuestion {
        let rpcID: JSON
    }
    private var pendingPermissions: [AntigravityACPKey: [UUID: PendingPermission]] = [:]
    private var pendingQuestions: [AntigravityACPKey: [UUID: PendingQuestion]] = [:]
    private var reaper: Task<Void, Never>?

    public init(maxRuntimes: Int? = nil, idleSeconds: TimeInterval? = nil, executable: URL? = nil,
                geminiDirectory: URL? = nil) {
        let environment = ProcessInfo.processInfo.environment
        let configuredProcesses = maxRuntimes ?? Int(environment["PLAUDE_ANTIGRAVITY_MAX_PROCESSES"] ?? "") ?? 2
        let configuredIdle = idleSeconds ?? TimeInterval(environment["PLAUDE_ANTIGRAVITY_IDLE_SECONDS"] ?? "") ?? 600
        self.maxRuntimes = min(4, max(1, configuredProcesses)); self.idleSeconds = max(60, configuredIdle)
        self.executable = executable
        self.geminiDirectory = geminiDirectory
    }

    /// The legacy adapter is retained for fixtures, not discovered on a user's Mac.
    public static func executableURL() -> URL? { nil }

    public var available: Bool { executable != nil }

    public func prompt(key: AntigravityACPKey, text: String, images: [JSON] = [], approvalPolicy: String = "never", presentPermissions: Bool = false,
                       permissionPreset: AntigravityPermissionPreset? = nil,
                       onEvent: @escaping @Sendable (AntigravityACPEvent) -> Void = { _ in }) async throws -> AntigravityACPResult {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RPCError("Antigravity 任务不能为空") }
        guard key.workspace.hasPrefix("/"), FileManager.default.fileExists(atPath: key.workspace) else { throw RPCError("Antigravity 工作区不存在") }
        ensureReaper()
        while busy.contains(key) { try await Task.sleep(for: .milliseconds(40)) }
        busy.insert(key); defer {
            cancelPendingPermissions(key: key)
            interactivePermissions.remove(key)
            busy.remove(key); lastUsed[key] = .now; callbacks[key] = nil; approvalPolicies[key] = nil
        }
        let runtime = try await runtime(for: key, permissionPreset: permissionPreset)
        if let permissionPreset { try await applyMode(permissionPreset, to: runtime, key: key) }
        callbacks[key] = onEvent; turnText[key] = ""; approvalPolicies[key] = approvalPolicy
        if presentPermissions { interactivePermissions.insert(key) }
        let response = try await request(key: key, method: "session/prompt", params: [
            "sessionId": .string(runtime.sessionID),
            "prompt": .array([.object(["type": .string("text"), "text": .string(text)])] + images)
        ], approvalPolicy: approvalPolicy)
        try await Task.sleep(for: .milliseconds(180))
        return AntigravityACPResult(sessionID: runtime.sessionID, text: turnText[key] ?? "", response: response)
    }

    /// Returns the model/configuration payload advertised by `session/new`.
    /// Starting this runtime is cheap after the first call because the same
    /// long-lived process and ACP session are reused by subsequent prompts.
    public func sessionSetup(key: AntigravityACPKey, restoring sessionID: String? = nil,
                             permissionPreset: AntigravityPermissionPreset? = nil) async throws -> JSON {
        ensureReaper()
        while busy.contains(key) { try await Task.sleep(for: .milliseconds(40)) }
        if let sessionID, runtimes[key]?.sessionID != sessionID || runtimes[key]?.process.isRunning != true ||
            (permissionPreset != nil && runtimes[key]?.permissionPreset != permissionPreset) {
            _ = try await loadSession(key: key, sessionID: sessionID, permissionPreset: permissionPreset)
        }
        let runtime = try await runtime(for: key, permissionPreset: permissionPreset)
        return runtime.setup
    }

    /// Reads the native Antigravity session index for the selected workspace.
    public func listSessions(key: AntigravityACPKey) async throws -> [AntigravityACPSession] {
        ensureReaper()
        while busy.contains(key) { try await Task.sleep(for: .milliseconds(40)) }
        let runtime = try await runtime(for: key, createSession: false)
        // Keep the provider history global. Each returned row carries its own
        // workspace and opening it switches Code to that directory.
        let result = try await request(key: key, method: "session/list", params: [:], approvalPolicy: "never")
        if runtime.sessionID.isEmpty { retire(key, error: RPCError("Antigravity ACP catalog connection closed")) }
        return result["sessions"].array.compactMap { row in
            let id = row["sessionId"].string
            guard !id.isEmpty else { return nil }
            return AntigravityACPSession(id: id, cwd: row["cwd"].string,
                                         title: row["title"].string,
                                         updatedAt: row["updatedAt"].string)
        }
    }

    /// Loads an existing native session and forwards its replayed updates to
    /// the same transcript callback used by a live prompt.
    public func loadSession(key: AntigravityACPKey, sessionID: String,
                            approvalPolicy: String = "never",
                            permissionPreset: AntigravityPermissionPreset? = nil,
                            onEvent: @escaping @Sendable (AntigravityACPEvent) -> Void = { _ in }) async throws -> AntigravityACPResult {
        guard !sessionID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RPCError("Antigravity 会话 ID 不能为空")
        }
        ensureReaper()
        while busy.contains(key) { try await Task.sleep(for: .milliseconds(40)) }
        busy.insert(key); defer {
            busy.remove(key); lastUsed[key] = .now; callbacks[key] = nil; approvalPolicies[key] = nil
        }
        let runtime = try await runtime(for: key, createSession: false, permissionPreset: permissionPreset)
        callbacks[key] = onEvent; turnText[key] = ""; approvalPolicies[key] = approvalPolicy
        let response = try await request(key: key, method: "session/load", params: [
            "sessionId": .string(sessionID), "cwd": .string(key.workspace), "mcpServers": .array([])
        ], approvalPolicy: approvalPolicy)
        runtime.sessionID = sessionID
        runtime.setup = response
        runtime.refreshModeID()
        try await Task.sleep(for: .milliseconds(180))
        return AntigravityACPResult(sessionID: runtime.sessionID, text: turnText[key] ?? "", response: response)
    }

    /// Changes one ACP session configuration option, for example `model` or
    /// `thought_level`, without creating another process.
    public func setConfigOption(key: AntigravityACPKey, id: String, value: String,
                                approvalPolicy: String = "never") async throws -> JSON {
        guard !id.isEmpty, !value.isEmpty else { throw RPCError("Antigravity 配置项无效") }
        ensureReaper()
        while busy.contains(key) { try await Task.sleep(for: .milliseconds(40)) }
        let runtime = try await runtime(for: key)
        let result = try await request(key: key, method: "session/set_config_option", params: [
            "sessionId": .string(runtime.sessionID), "configId": .string(id), "value": .string(value)
        ], approvalPolicy: approvalPolicy)
        runtime.mergeSetup(result)
        return result
    }

    private func applyMode(_ preset: AntigravityPermissionPreset, to runtime: Runtime, key: AntigravityACPKey) async throws {
        let option = AntigravityPermissionPreset.modeOption(in: runtime.setup)
        func supports(_ mode: String) -> Bool {
            option.map { AntigravityPermissionPreset.selectableMode(mode, in: $0) }
                ?? runtime.setup["modes"]["availableModes"].array.contains { $0["id"] == .string(mode) }
        }
        let mode = preset == .auto ? "auto" : supports("accept-edits") ? "accept-edits" : "default"
        guard supports(mode) else {
            if preset == .auto { throw RPCError("当前 Antigravity 会话未提供自动模式。") }
            return
        }
        guard runtime.modeID != mode else { return }
        if option != nil {
            let result = try await request(key: key, method: "session/set_config_option", params: [
                "sessionId": .string(runtime.sessionID), "configId": .string("mode"), "value": .string(mode)
            ], approvalPolicy: "never")
            if let confirmed = AntigravityPermissionPreset.modeOption(in: result), confirmed["currentValue"] != .string(mode) {
                throw RPCError("Antigravity 未确认所选权限模式。")
            }
            runtime.mergeSetup(result)
        } else {
            _ = try await request(key: key, method: "session/set_mode", params: [
                "sessionId": .string(runtime.sessionID), "modeId": .string(mode)
            ], approvalPolicy: "never")
        }
        runtime.modeID = mode
    }

    public func close(key: AntigravityACPKey? = nil) {
        for item in key.map({ [$0] }) ?? Array(runtimes.keys) { retire(item, error: RPCError("Antigravity ACP 连接已关闭")) }
    }

    public func cancel(key: AntigravityACPKey) {
        guard let runtime = runtimes[key], !runtime.sessionID.isEmpty, callbacks[key] != nil else {
            close(key: key)
            return
        }
        do {
            try write(key: key, value: .object(["jsonrpc": .string("2.0"), "method": .string("session/cancel"),
                                                "params": .object(["sessionId": .string(runtime.sessionID)])]))
            cancelPendingPermissions(key: key)
        } catch { retire(key, error: error) }
    }

    public func respondToPermission(key: AntigravityACPKey, rpcID: JSON, generation: UUID, optionID: String?) throws {
        guard let request = pendingPermissions[key]?[generation], request.rpcID == rpcID,
              optionID.map(request.optionIDs.contains) != false else {
            throw RPCError("权限请求已更新，请重试。")
        }
        try writePermission(key: key, rpcID: rpcID, optionID: optionID)
        pendingPermissions[key]?.removeValue(forKey: generation)
    }

    public func respondToQuestion(key: AntigravityACPKey, rpcID: JSON, generation: UUID, result: JSON) throws {
        guard let request = pendingQuestions[key]?[generation], request.rpcID == rpcID else {
            throw RPCError("提问已更新，请重试。")
        }
        try write(key: key, value: .object(["jsonrpc": .string("2.0"), "id": rpcID, "result": result]))
        pendingQuestions[key]?.removeValue(forKey: generation)
    }

    private func writePermission(key: AntigravityACPKey, rpcID: JSON, optionID: String?) throws {
        var outcome: [String: JSON] = ["outcome": .string("cancelled")]
        if let optionID { outcome = ["outcome": .string("selected"), "optionId": .string(optionID)] }
        try write(key: key, value: .object(["jsonrpc": .string("2.0"), "id": rpcID, "result": .object(["outcome": .object(outcome)])]))
    }

    private func cancelPendingPermissions(key: AntigravityACPKey) {
        if let requests = pendingPermissions.removeValue(forKey: key) {
            for request in requests.values { try? writePermission(key: key, rpcID: request.rpcID, optionID: nil) }
        }
        if let questions = pendingQuestions.removeValue(forKey: key) {
            for request in questions.values {
                try? write(key: key, value: .object(["jsonrpc": .string("2.0"), "id": request.rpcID, "result": .object(["action": .string("cancel")])]))
            }
        }
    }

    private func ensureReaper() {
        guard reaper == nil else { return }
        reaper = Task { [weak self] in
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(30)); await self?.reapIdle() }
        }
    }

    private func reapIdle() {
        let now = ContinuousClock.now
        for key in Array(runtimes.keys) where !busy.contains(key) {
            guard let last = lastUsed[key] else { continue }
            let elapsed = last.duration(to: now).components.seconds
            guard Double(elapsed) >= idleSeconds else { continue }
            retire(key, error: RPCError("Antigravity ACP 空闲运行时已回收"))
        }
    }

    private func runtime(for key: AntigravityACPKey, createSession: Bool = true,
                         permissionPreset: AntigravityPermissionPreset? = nil) async throws -> Runtime {
        if let existing = runtimes[key], existing.process.isRunning {
            if permissionPreset == nil || existing.permissionPreset == permissionPreset {
                lastUsed[key] = .now
                return existing
            }
            retire(key, error: RPCError("Antigravity 项目权限已更改。"))
        }
        if runtimes[key] != nil { retire(key, error: RPCError("Antigravity ACP 进程已退出")) }
        while runtimes.count >= maxRuntimes {
            let now = ContinuousClock.now
            let candidate = lastUsed.filter { item in
                item.key != key && !busy.contains(item.key) && pending[item.key]?.isEmpty != false &&
                    pendingPermissions[item.key]?.isEmpty != false && pendingQuestions[item.key]?.isEmpty != false &&
                    now - item.value >= .seconds(2)
            }.min { $0.value < $1.value }
            if let candidate {
                retire(candidate.key, error: RPCError("Antigravity ACP 空闲运行时已回收"))
            } else {
                try await Task.sleep(for: .milliseconds(80))
            }
        }
        guard let executable else { throw RPCError("Plaude Code 仅使用 Pi，不启用旧版 Antigravity 后端。") }
        let runtime = try Runtime(executable: executable, workspace: key.workspace, permissionPreset: permissionPreset, geminiDirectory: geminiDirectory)
        let reads = AsyncStream<Data>.makeStream()
        runtime.output.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { reads.continuation.finish() }
            else { reads.continuation.yield(data) }
        }
        runtimes[key] = runtime; lastUsed[key] = .now; buffers[key] = Data(); nextIDs[key] = 0
        runtime.reader = Task { [weak self, weak runtime] in
            for await data in reads.stream {
                guard let runtime, await self?.receive(key: key, runtime: runtime, data: data) == true else { return }
            }
            if let runtime {
                await self?.retire(key, error: RPCError("Antigravity ACP 进程已退出"), expected: runtime)
            }
        }
        do {
            _ = try await request(key: key, method: "initialize", params: [
                "protocolVersion": .number(1), "clientCapabilities": .object([
                    "session": .object(["configOptions": .object(["boolean": .object([:])])]),
                    "elicitation": .object(["form": .object([:])])
                ]),
                "clientInfo": .object(["name": .string("plaude"), "title": .string("Plaude"), "version": .string("1.0.0")])
            ], approvalPolicy: "never")
            try write(key: key, value: .object(["jsonrpc": .string("2.0"), "method": .string("initialized"), "params": .object([:])]))
            guard createSession else { return runtime }
            let created = try await request(key: key, method: "session/new", params: ["cwd": .string(key.workspace), "mcpServers": .array([])], approvalPolicy: "never")
            let sessionID = created["sessionId"].string
            guard !sessionID.isEmpty else { throw RPCError("Antigravity ACP 未返回 sessionId") }
            runtime.sessionID = sessionID
            runtime.setup = created
            runtime.refreshModeID()
            return runtime
        } catch { retire(key, error: error); throw error }
    }

    private func request(key: AntigravityACPKey, method: String, params: [String: JSON], approvalPolicy: String) async throws -> JSON {
        guard let runtime = runtimes[key] else { throw RPCError("Antigravity ACP 未连接") }
        let id = (nextIDs[key] ?? 0) + 1; nextIDs[key] = id
        try write(key: key, value: .object(["jsonrpc": .string("2.0"), "id": .number(Double(id)), "method": .string(method), "params": .object(params)]))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[key, default: [:]][id] = continuation
                Task { [weak self, weak runtime] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(90))
                        guard let runtime, await self?.timeout(key: key, runtime: runtime, id: id, method: method, waitForPermission: true) == true else { return }
                    }
                }
            }
        } onCancel: {
            Task { _ = await self.timeout(key: key, runtime: runtime, id: id, method: method, waitForPermission: false) }
        }
    }

    private func timeout(key: AntigravityACPKey, runtime: Runtime, id: Int, method: String, waitForPermission: Bool) -> Bool {
        guard runtimes[key] === runtime, pending[key]?[id] != nil else { return false }
        if waitForPermission, method == "session/prompt" {
            if pendingPermissions[key]?.isEmpty == false || pendingQuestions[key]?.isEmpty == false { return true }
            if let recent = lastActivity[key], ContinuousClock.now - recent < .seconds(88) { return true }
        }
        pending[key]?.removeValue(forKey: id)?.resume(throwing: RPCError("Antigravity ACP 未确认 \(method)"))
        return false
    }

    private func write(key: AntigravityACPKey, value: JSON) throws {
        guard let runtime = runtimes[key], runtime.process.isRunning else { throw RPCError("Antigravity ACP 已断开") }
        var data = try JSONEncoder().encode(value); data.append(10); try runtime.input.write(contentsOf: data)
    }

    private func receive(key: AntigravityACPKey, runtime: Runtime, data: Data) -> Bool {
        guard runtimes[key] === runtime else { return false }
        buffers[key, default: Data()].append(data)
        while let end = buffers[key]?.firstIndex(of: 10) {
            let line = Data(buffers[key]![..<end]); buffers[key]!.removeSubrange(...end)
            guard let message = try? JSONDecoder().decode(JSON.self, from: line) else { continue }
            handle(key: key, message: message)
        }
        return true
    }

    private func handle(key: AntigravityACPKey, message: JSON) {
        lastActivity[key] = .now
        if message["method"].isNull, case .number(let responseID) = message["id"], let id = Int(exactly: responseID) {
            guard let continuation = pending[key]?.removeValue(forKey: id) else { return }
            if !message["error"].isNull { continuation.resume(throwing: RPCError(message["error"]["message"].string)) }
            else { continuation.resume(returning: message["result"]) }
            return
        }
        let method = message["method"].string, params = message["params"], rpcID = message["id"]
        if !method.isEmpty, !rpcID.isNull {
            if method == "session/request_permission" {
                receivePermission(key: key, rpcID: rpcID, params: params)
            } else if method == "elicitation/create" {
                receiveQuestion(key: key, rpcID: rpcID, params: params)
            } else {
                try? write(key: key, value: .object(["jsonrpc": .string("2.0"), "id": rpcID,
                    "error": .object(["code": .number(-32601), "message": .string("Method not supported")])]))
            }
            return
        }
        if method == "session/update" && params["update"]["sessionUpdate"].string == "agent_message_chunk" {
            turnText[key, default: ""] += params["update"]["content"]["text"].string
        }
        if method == "session/update", params["update"]["sessionUpdate"] == .string("current_mode_update"),
           let runtime = runtimes[key], params["sessionId"] == .string(runtime.sessionID) {
            runtime.modeID = params["update"]["currentModeId"].string
        }
        if method == "session/update", params["update"]["sessionUpdate"] == .string("config_option_update"),
           let runtime = runtimes[key], params["sessionId"] == .string(runtime.sessionID) {
            runtime.mergeSetup(.object(["configOptions": params["update"]["configOptions"]]))
        }
        callbacks[key]?(.init(method: method, params: params))
    }

    private func receivePermission(key: AntigravityACPKey, rpcID: JSON, params: JSON) {
        let options = params["options"].array
        guard let policy = approvalPolicies[key], policy != "never" else {
            try? writePermission(key: key, rpcID: rpcID, optionID: nil)
            return
        }
        if !interactivePermissions.contains(key) {
            let preferred = options.first?["optionId"].string ?? ""
            try? writePermission(key: key, rpcID: rpcID, optionID: preferred.isEmpty ? nil : preferred)
            return
        }
        let optionIDs = Set(options.map { $0["optionId"].string }.filter { !$0.isEmpty })
        guard !optionIDs.isEmpty, let handler = callbacks[key],
              let runtime = runtimes[key], params["sessionId"].string == runtime.sessionID else {
            try? writePermission(key: key, rpcID: rpcID, optionID: nil)
            return
        }
        guard pendingPermissions[key]?.values.contains(where: { $0.rpcID == rpcID }) != true else { return }
        let generation = UUID()
        pendingPermissions[key, default: [:]][generation] = .init(rpcID: rpcID, optionIDs: optionIDs)
        handler(.init(method: "session/request_permission", params: params, requestID: rpcID, permissionGeneration: generation))
    }

    private func receiveQuestion(key: AntigravityACPKey, rpcID: JSON, params: JSON) {
        guard interactivePermissions.contains(key), let handler = callbacks[key],
              let runtime = runtimes[key],
              params["sessionId"].string.isEmpty || params["sessionId"].string == runtime.sessionID else {
            try? write(key: key, value: .object(["jsonrpc": .string("2.0"), "id": rpcID, "result": .object(["action": .string("cancel")])]))
            return
        }
        guard pendingQuestions[key]?.values.contains(where: { $0.rpcID == rpcID }) != true else { return }
        let generation = UUID()
        pendingQuestions[key, default: [:]][generation] = .init(rpcID: rpcID)
        handler(.init(method: "elicitation/create", params: params, requestID: rpcID, permissionGeneration: generation))
    }

    private func retire(_ key: AntigravityACPKey, error: Error, expected: Runtime? = nil) {
        if let expected, runtimes[key] !== expected { return }
        cancelPendingPermissions(key: key)
        interactivePermissions.remove(key)
        runtimes.removeValue(forKey: key)?.close(); buffers[key] = nil; callbacks[key] = nil; turnText[key] = nil; lastUsed[key] = nil; lastActivity[key] = nil
        let waiting = pending.removeValue(forKey: key) ?? [:]
        for (_, continuation) in waiting { continuation.resume(throwing: error) }
    }

    private final class Runtime: @unchecked Sendable {
        let process: Process; let input: FileHandle; let output: FileHandle; var sessionID = ""; var setup: JSON = .null
        let permissionPreset: AntigravityPermissionPreset?
        var modeID = ""
        var reader: Task<Void, Never>?
        init(executable: URL, workspace: String, permissionPreset: AntigravityPermissionPreset?, geminiDirectory: URL?) throws {
            process = Process(); let stdin = Pipe(), stdout = Pipe()
            process.executableURL = executable
            self.permissionPreset = permissionPreset
            let environment = ProcessInfo.processInfo.environment
            let configured = environment["PLAUDE_ANTIGRAVITY_APP_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let appDataName = configured?.isEmpty == false ? configured! : "antigravity"
            var arguments = ["acp", "--app-data-dir", appDataName]
            if let geminiDirectory { arguments += ["--gemini-dir", geminiDirectory.path] }
            var settingsDirectory: URL?
            if let permissionPreset {
                guard !appDataName.hasPrefix("/"), !appDataName.split(separator: "/").contains("..") else {
                    throw RPCError("Antigravity 应用数据目录必须位于 Gemini 数据目录内。")
                }
                let home = environment["HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.homeDirectoryForCurrentUser
                let root = geminiDirectory ?? home.appendingPathComponent(".gemini", isDirectory: true)
                let directory = try permissionPreset.isolatedSettings(in: root.appendingPathComponent(appDataName, isDirectory: true))
                settingsDirectory = directory
                arguments += ["--cli_dir_name", directory.lastPathComponent, permissionPreset.sandboxed ? "--sandbox" : "--sandbox=false"]
                process.terminationHandler = { _ in try? FileManager.default.removeItem(at: directory) }
            }
            process.arguments = arguments
            process.currentDirectoryURL = URL(fileURLWithPath: workspace)
            process.standardInput = stdin; process.standardOutput = stdout; process.standardError = FileHandle.nullDevice
            input = stdin.fileHandleForWriting; output = stdout.fileHandleForReading
            do { try process.run() }
            catch {
                if let settingsDirectory { try? FileManager.default.removeItem(at: settingsDirectory) }
                throw error
            }
        }
        func mergeSetup(_ response: JSON) {
            guard case .object(var update) = response else { return }
            let existing: [String: JSON]
            if case .object(let stored) = setup { existing = stored } else { existing = [:] }
            if case .array(let options) = response["configOptions"] {
                let ids = Set(options.map { $0["id"].string })
                update["configOptions"] = .array(setup["configOptions"].array.filter { !ids.contains($0["id"].string) } + options)
            } else { update["configOptions"] = nil }
            setup = .object(existing.merging(update) { _, new in new })
            if AntigravityPermissionPreset.modeOption(in: response) != nil || !response["modes"].isNull { refreshModeID() }
        }
        func refreshModeID() {
            modeID = AntigravityPermissionPreset.modeOption(in: setup)?["currentValue"].string ?? setup["modes"]["currentModeId"].string
        }
        deinit { close() }
        func close() { reader?.cancel(); reader = nil; output.readabilityHandler = nil; input.closeFile(); output.closeFile(); if process.isRunning { process.terminate() } }
    }
}

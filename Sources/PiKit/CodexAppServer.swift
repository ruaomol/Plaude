import Darwin
import Foundation

public enum CodexApprovalsReviewer: String, Sendable {
    case user
    case guardianSubagent = "guardian_subagent"
}

/// A connection to the locally installed Codex CLI's App Server. Codex owns
/// authentication, thread history and the sandbox. Plaude sends typed intents.
public actor CodexAppServer {
    public nonisolated let events: AsyncStream<JSON>
    private let eventSink: AsyncStream<JSON>.Continuation
    private let executable: URL?
    private let useExistingDaemon: Bool
    private let daemonSocket: URL?
    private var connection: Connection?
    private var handshake: Task<Void, Error>?
    private var requestID = 0
    private var pending: [Int: Pending] = [:]
    private var approvals: [String: Approval] = [:]
    private var subscribed: [String: Bool] = [:]
    private var opening: Set<String> = []
    private var starting: Set<String> = []
    private var finishedWhileStarting: [String: Set<String>] = [:]
    private var running: [String: String] = [:]
    private var completedTurns: [String: String] = [:]
    private var childThreads: [String: Set<String>] = [:]
    private var hydratedThreadHistory: Set<String> = []

    /// `daemonSocket` is an optional endpoint override used by protocol
    /// fixtures. Production callers leave it nil so the owned Codex socket is
    /// discovered from CODEX_HOME.
    public init(executable: URL? = nil, useExistingDaemon: Bool = true, daemonSocket: URL? = nil) {
        self.executable = executable
        self.useExistingDaemon = useExistingDaemon
        self.daemonSocket = daemonSocket
        let stream = AsyncStream.makeStream(of: JSON.self)
        events = stream.stream
        eventSink = stream.continuation
    }

    /// Plaude does not discover installed Codex runtimes or contact their daemon.
    /// Explicit executables and sockets are used only by adapter fixtures.
    public static func executableURL() -> URL? { nil }

    private static func isExecutable(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        guard FileManager.default.isExecutableFile(atPath: path),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let owner = attributes[.ownerAccountID] as? NSNumber,
              owner.uint32Value == 0 || owner.uint32Value == getuid(),
              let mode = attributes[.posixPermissions] as? NSNumber else { return false }
        return mode.intValue & 0o002 == 0
    }

    public func account() async throws -> JSON {
        try await call("account/read", ["refreshToken": .bool(false)])
    }

    public func listThreads(cursor: String? = nil, archived: Bool = false) async throws -> JSON {
        var fields: [String: JSON] = ["limit": .number(50), "sortKey": .string("updated_at"),
                                      "archived": .bool(archived), "currentAccountOnly": .bool(true)]
        if let cursor { fields["cursor"] = .string(cursor) }
        return try await call("thread/list", fields)
    }

    public func listModels() async throws -> JSON {
        try await call("model/list", ["limit": .number(100)])
    }

    public var usesSharedServer: Bool { connection?.shared == true }

    public func threadMetadata(id: String) async throws -> JSON {
        let result = try await call("thread/read", threadFields(id))
        rememberChildren(from: result["thread"])
        return result
    }

    public func readThread(id: String) async throws -> JSON {
        // The local app-server still serves a complete read in one round trip.
        // Keep that fast path for normal history opens. A few newer/remote
        // servers reject it while migrating paginated sessions, so only then
        // fall back to the turns page API.
        let result: JSON
        do {
            result = try await call("thread/read", threadFields(id, includeTurns: true))
        } catch {
            let metadata = try await call("thread/read", threadFields(id))
            guard metadata["thread"]["historyMode"].string == "paginated" else { throw error }
            result = try await readPaginatedThread(id: id, metadata: metadata)
        }
        rememberChildren(from: result["thread"])
        if result["thread"]["id"].string == id { hydratedThreadHistory.insert(id) }
        return result
    }

    private func readPaginatedThread(id: String, metadata: JSON) async throws -> JSON {
        var cursor: String?
        var turns: [JSON] = []
        var seenCursors = Set<String>()
        repeat {
            var fields: [String: JSON] = ["threadId": .string(id), "limit": .number(100),
                                          "itemsView": .string("full"), "sortDirection": .string("asc")]
            if let cursor { fields["cursor"] = .string(cursor) }
            let page = try await call("thread/turns/list", fields)
            turns.append(contentsOf: page["data"].array)
            let next = page["nextCursor"].string
            guard !next.isEmpty, seenCursors.insert(next).inserted else { break }
            cursor = next
        } while turns.count < 10_000
        guard case .object(var thread) = metadata["thread"] else { return metadata }
        thread["turns"] = .array(turns)
        var result: [String: JSON] = ["thread": .object(thread)]
        if !metadata["readState"].isNull { result["readState"] = metadata["readState"] }
        return .object(result)
    }

    /// Enumerate children named by this parent's native activity, regardless
    /// of the global interactive-source filter used by the regular sidebar.
    public func listSubagents(parentThreadID: String) async throws -> [JSON] {
        if !hydratedThreadHistory.contains(parentThreadID) { _ = try await readThread(id: parentThreadID) }
        let knownIDs = childThreads[parentThreadID, default: []].sorted()
        guard !knownIDs.isEmpty else { return [] }
        let sourceKinds = JSON.array([.string("subAgent"), .string("subAgentThreadSpawn")])
        var children: [JSON] = []
        for offset in stride(from: 0, to: knownIDs.count, by: 100) {
            let requested = Array(knownIDs.dropFirst(offset).prefix(100))
            let fields: [String: JSON] = [
                "limit": .number(100), "sortKey": .string("updated_at"),
                "sourceKinds": sourceKinds, "currentAccountOnly": .bool(true),
                "includedThreadIds": .array(requested.map(JSON.string))
            ]
            let page = try await call("thread/list", fields)
            let visible = page["data"].array.filter { child in
                requested.contains(child["id"].string) && belongsToParent(child, parent: parentThreadID)
            }
            children.append(contentsOf: visible)
            let discovered = Set(visible.map { $0["id"].string })
            // A running child can be visible to App Server before its
            // persisted index row is available. Resolve only its native ID.
            for id in requested where !discovered.contains(id) {
                if let row = try? await threadMetadata(id: id)["thread"], belongsToParent(row, parent: parentThreadID) {
                    children.append(row)
                }
            }
        }
        return children.sorted { ($0["updatedAt"].integer ?? 0) > ($1["updatedAt"].integer ?? 0) }
    }

    /// Historical children are read-only. When requested, subscribe only to
    /// a child whose exact parent and active turn are visible on this server.
    public func readSubagent(parentThreadID: String, id: String, observe: Bool = false) async throws -> JSON {
        _ = try threadFields(parentThreadID)
        guard parentThreadID != id else { throw RPCError("Invalid Codex subagent ID.") }
        try await ensureConnected()
        guard let connection else { throw RPCError("Codex is disconnected.") }
        let result = try await readThread(id: id)
        try requireConnection(connection.generation)
        let child = result["thread"]
        guard child["id"].string == id, belongsToParent(child, parent: parentThreadID) else {
            throw RPCError("This subagent does not belong to the selected Codex thread.")
        }
        guard observe, subscribed[id] == nil, child["status"]["type"].string == "active",
              let turn = activeTurn(in: child) else { return result }
        guard opening.insert(id).inserted else { return result }
        defer { if self.connection?.generation == connection.generation { opening.remove(id) } }
        let joined = try await request("thread/resume", threadFields(id))
        try requireConnection(connection.generation)
        let active = joined["thread"]
        guard active["id"].string == id, belongsToParent(active, parent: parentThreadID) else {
            throw RPCError("Codex returned a different subagent.")
        }
        // Viewing a delegated child's work does not grant a new direct input route.
        subscribed[id] = false
        if let activeTurnID = activeTurn(in: active), activeTurnID == turn,
           completedTurns[id] != activeTurnID { running[id] = activeTurnID }
        return joined
    }

    public func interruptSubagent(parentThreadID: String, id: String, turnID: String) async throws -> JSON {
        let active = try await readSubagent(parentThreadID: parentThreadID, id: id, observe: true)["thread"]
        guard active["status"]["type"].string == "active", activeTurn(in: active) == turnID else {
            throw RPCError("This Codex subagent turn is no longer active.")
        }
        return try await interruptTurn(threadID: id, turnID: turnID)
    }

    public func startThread(cwd: String, model: String? = nil,
                            approvalPolicy: String? = nil, approvalsReviewer: CodexApprovalsReviewer? = nil,
                            sandbox: String? = nil) async throws -> JSON {
        guard cwd.hasPrefix("/"), !cwd.utf8.contains(0) else { throw RPCError("Select a directory on the Mac for Codex.") }
        let directory = URL(fileURLWithPath: cwd, isDirectory: true).resolvingSymlinksInPath()
        guard try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw RPCError("Select a directory on the Mac for Codex.")
        }
        try await ensureConnected()
        guard let connection else { throw RPCError("Codex is disconnected.") }
        var fields: [String: JSON] = ["cwd": .string(directory.path)]
        if let model, !model.isEmpty { fields["model"] = .string(model) }
        if let approvalPolicy, !approvalPolicy.isEmpty { fields["approvalPolicy"] = .string(approvalPolicy) }
        if let approvalsReviewer { fields["approvalsReviewer"] = .string(approvalsReviewer.rawValue) }
        if let sandbox, !sandbox.isEmpty { fields["sandbox"] = .string(sandbox) }
        let value = try await request("thread/start", fields)
        try requireConnection(connection.generation)
        let id = value["thread"]["id"].string
        guard !id.isEmpty else { throw RPCError("Codex did not return a thread ID.") }
        subscribed[id] = value["thread"]["canAcceptDirectInput"] != .bool(false)
        return value
    }

    public func resumeThread(id: String) async throws -> JSON {
        try await ensureConnected()
        guard let connection else { throw RPCError("Codex is disconnected.") }
        let fields = try threadFields(id)
        if subscribed[id] != nil { return try await readThread(id: id) }
        guard opening.insert(id).inserted else { throw RPCError("Codex is already opening this thread.") }
        defer { if self.connection?.generation == connection.generation { opening.remove(id) } }
        if !connection.shared {
            try await requireIdleSavedThread(id: id)
        }
        try requireConnection(connection.generation)
        let result = try await request("thread/resume", fields)
        try requireConnection(connection.generation)
        guard result["thread"]["id"].string == id else { throw RPCError("Codex returned a different thread.") }
        subscribed[id] = result["thread"]["canAcceptDirectInput"] != .bool(false)
        if let turn = activeTurn(in: result["thread"]), completedTurns[id] != turn {
            running[id] = turn
        }
        return result
    }

    public func startTurn(threadID: String, text: String, model: String? = nil,
                          effort: String? = nil, approvalPolicy: String? = nil,
                          approvalsReviewer: CodexApprovalsReviewer? = nil, sandbox: String? = nil,
                          localImages: [URL] = []) async throws -> JSON {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RPCError("Enter a message for Codex.") }
        guard text.utf8.count <= 1_000_000 else { throw RPCError("The message is too long for Codex.") }
        guard localImages.count <= 12, localImages.allSatisfy({ $0.isFileURL }) else {
            throw RPCError("Select up to 12 local images for Codex.")
        }
        try await ensureConnected()
        guard let connection else { throw RPCError("Codex is disconnected.") }
        guard !opening.contains(threadID) else { throw RPCError("Codex is updating this thread. Try again in a moment.") }
        guard starting.insert(threadID).inserted else { throw RPCError("Codex is already starting this turn.") }
        defer {
            if self.connection?.generation == connection.generation {
                starting.remove(threadID)
                finishedWhileStarting.removeValue(forKey: threadID)
            }
        }
        if subscribed[threadID] == nil { _ = try await resumeThread(id: threadID) }
        try requireConnection(connection.generation)
        guard subscribed[threadID] == true else { throw RPCError("This Codex thread does not accept direct messages.") }
        guard running[threadID] == nil else { throw RPCError("Stop the active Codex turn or wait for it to finish.") }
        // A shared daemon may have accepted a turn from another client after
        // our local `running` map was updated. Recheck only the thread
        // metadata here. The previous implementation called `readThread`,
        // which hydrated every turn and item before every message and made
        // send latency grow with the whole conversation.
        if connection.shared {
            let live = try await threadMetadata(id: threadID)["thread"]
            guard live["status"]["type"].string != "active" else {
                throw RPCError("Stop the active Codex turn or wait for it to finish.")
            }
        }
        try requireConnection(connection.generation)
        var fields = try threadFields(threadID)
        let imageInput: [JSON] = localImages.map { .object(["type": .string("localImage"), "path": .string($0.path)]) }
        fields["input"] = .array([.object(["type": .string("text"), "text": .string(text), "text_elements": .array([])])] + imageInput)
        if let model, !model.isEmpty { fields["model"] = .string(model) }
        if let effort, !effort.isEmpty { fields["effort"] = .string(effort) }
        if let approvalPolicy, !approvalPolicy.isEmpty { fields["approvalPolicy"] = .string(approvalPolicy) }
        if let approvalsReviewer { fields["approvalsReviewer"] = .string(approvalsReviewer.rawValue) }
        if let sandbox, !sandbox.isEmpty {
            // `thread/start` accepts the legacy string `sandbox` field, while
            // `turn/start` uses the tagged `SandboxPolicy` object. Sending the
            // former here makes Codex reject every message before it reaches
            // the model with an enum-deserialization error.
            let type: String
            switch sandbox {
            case "danger-full-access": type = "dangerFullAccess"
            case "workspace-write": type = "workspaceWrite"
            case "read-only": type = "readOnly"
            default: type = sandbox
            }
            fields["sandboxPolicy"] = .object(["type": .string(type)])
        }
        let result = try await request("turn/start", fields)
        try requireConnection(connection.generation)
        let turn = result["turn"]["id"].string
        guard !turn.isEmpty else { throw RPCError("Codex did not return a turn ID.") }
        if finishedWhileStarting[threadID]?.contains(turn) != true,
           result["turn"]["status"].string == "inProgress" { running[threadID] = turn }
        return result
    }

    public func interruptTurn(threadID: String, turnID: String) async throws -> JSON {
        try await ensureConnected()
        guard let connection else { throw RPCError("Codex is disconnected.") }
        if subscribed[threadID] == nil, connection.shared { _ = try await resumeThread(id: threadID) }
        try requireConnection(connection.generation)
        guard !turnID.isEmpty, running[threadID] == turnID else {
            throw RPCError("This Codex turn is no longer active on this connection.")
        }
        var fields = try threadFields(threadID)
        fields["turnId"] = .string(turnID)
        return try await request("turn/interrupt", fields)
    }

    public func renameThread(id: String, name: String) async throws -> JSON {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label.utf8.count <= 1024 else { throw RPCError("Enter a valid Codex thread name.") }
        var fields = try threadFields(id)
        fields["name"] = .string(label)
        return try await call("thread/name/set", fields)
    }

    public func archiveThread(id: String) async throws -> JSON {
        try await ensureConnected()
        guard let connection else { throw RPCError("Codex is disconnected.") }
        guard !starting.contains(id), opening.insert(id).inserted else { throw RPCError("Codex is working on this thread.") }
        defer { if self.connection?.generation == connection.generation { opening.remove(id) } }
        try await requireIdleSavedThread(id: id)
        try requireConnection(connection.generation)
        let result = try await request("thread/archive", threadFields(id))
        subscribed.removeValue(forKey: id)
        return result
    }

    public func unarchiveThread(id: String) async throws -> JSON {
        try await call("thread/unarchive", threadFields(id))
    }

    /// End this connection's subscription only. Native Codex unloads the
    /// idle thread after its last subscriber leaves and its grace period ends.
    public func releaseThread(id: String) async throws -> JSON {
        let fields = try threadFields(id)
        guard let connection, subscribed[id] != nil else {
            return .object(["status": .string("notSubscribed")])
        }
        guard running[id] == nil, !starting.contains(id), opening.insert(id).inserted else {
            throw RPCError("Wait for the Codex turn to finish before releasing the thread.")
        }
        defer { if self.connection?.generation == connection.generation { opening.remove(id) } }
        let result = try await request("thread/unsubscribe", fields)
        try requireConnection(connection.generation)
        guard ["unsubscribed", "notLoaded", "notSubscribed"].contains(result["status"].string) else {
            throw RPCError("Codex did not acknowledge releasing this thread.")
        }
        subscribed.removeValue(forKey: id)
        approvals = approvals.filter { $0.value.threadID != id }
        return result
    }

    /// The UI passes the token from the event. Only this live connection can
    /// resolve it to the native RPC ID and the precise action being reviewed.
    public func respondToApproval(id: JSON, decision: String) throws {
        let approval = try activeRequest(token: id.string)
        let choices = CodexApprovalChoice.choices(method: approval.method, params: approval.params)
        guard let selected = choices.first(where: { $0.id == decision }) else {
            throw RPCError("This decision was not offered for the Codex request.")
        }
        try reply(to: approval, token: id.string, result: selected.result)
    }

    public func answerQuestion(id: JSON, answers: [String: [String]]) throws {
        let question = try activeRequest(token: id.string)
        guard question.method == "item/tool/requestUserInput" else { throw RPCError("This is not a Codex question.") }
        let expected = Set(question.params["questions"].array.map { $0["id"].string })
        guard answers.keys.allSatisfy(expected.contains),
              answers.values.allSatisfy({ $0.count <= 32 && $0.allSatisfy { $0.utf8.count <= 16_384 } }) else {
            throw RPCError("These answers do not match the Codex questions.")
        }
        let payload = answers.mapValues { JSON.object(["answers": .array($0.map(JSON.string))]) }
        try reply(to: question, token: id.string, result: .object(["answers": .object(payload)]))
    }

    private func activeRequest(token: String) throws -> Approval {
        guard let request = approvals[token], subscribed[request.threadID] != nil,
              request.turnID.isEmpty && request.method == "mcpServer/elicitation/request" ||
              running[request.threadID] == request.turnID else {
            throw RPCError("This Codex request has expired.")
        }
        return request
    }

    private func reply(to request: Approval, token: String, result: JSON) throws {
        try write(.object(["id": request.wireID, "result": result]))
        approvals.removeValue(forKey: token)
    }

    public func shutdown() {
        disconnect(RPCError("Codex connection closed."), emit: false)
    }

    private func call(_ method: String, _ fields: [String: JSON]) async throws -> JSON {
        try await ensureConnected()
        return try await request(method, fields)
    }

    private func threadFields(_ id: String, includeTurns: Bool = false) throws -> [String: JSON] {
        guard UUID(uuidString: id) != nil else { throw RPCError("Invalid Codex thread ID.") }
        var fields: [String: JSON] = ["threadId": .string(id)]
        if includeTurns { fields["includeTurns"] = .bool(true) }
        return fields
    }

    private func activeTurn(in thread: JSON) -> String? {
        guard let turn = thread["turns"].array.last, turn["status"].string == "inProgress",
              !turn["id"].string.isEmpty else { return nil }
        return turn["id"].string
    }

    private func parentID(of child: JSON) -> String? {
        let modern = child["parentThreadId"].string
        let legacy = child["source"]["subAgent"]["thread_spawn"]["parent_thread_id"].string
        if UUID(uuidString: modern) != nil { return modern }
        if UUID(uuidString: legacy) != nil { return legacy }
        return nil
    }

    private func belongsToParent(_ child: JSON, parent: String) -> Bool {
        let id = child["id"].string
        guard id != parent, UUID(uuidString: id) != nil else { return false }
        if let declared = parentID(of: child) { return declared == parent }
        return childThreads[parent]?.contains(id) == true
    }

    private func rememberChildren(from thread: JSON) {
        let id = thread["id"].string
        guard UUID(uuidString: id) != nil else { return }
        if let parent = parentID(of: thread), parent != id { childThreads[parent, default: []].insert(id) }
        if childThreads[id] == nil { childThreads[id] = [] }
        for turn in thread["turns"].array {
            for item in turn["items"].array { rememberChildActivity(item, parent: id) }
        }
    }

    private func rememberChildActivity(_ item: JSON, parent: String) {
        guard UUID(uuidString: parent) != nil else { return }
        let targets: [String]
        switch item["type"].string {
        case "subAgentActivity" where item["kind"].string == "started":
            targets = [item["agentThreadId"].string]
        case "collabAgentToolCall" where item["tool"].string == "spawnAgent" && item["senderThreadId"].string == parent:
            targets = item["receiverThreadIds"].array.map(\.string)
        default:
            return
        }
        childThreads[parent, default: []].formUnion(targets.filter { $0 != parent && UUID(uuidString: $0) != nil })
    }

    private func requireIdleSavedThread(id: String) async throws {
        guard running[id] == nil else { throw RPCError("Stop the active Codex turn or wait for it to finish.") }
        let thread = try await readThread(id: id)["thread"]
        guard thread["id"].string == id else { throw RPCError("Codex returned a different thread.") }
        guard activeTurn(in: thread) == nil, thread["status"]["type"].string != "active" else {
            throw RPCError("This Codex thread still has an active turn. Finish it in its current client first.")
        }
    }

    private func requireConnection(_ generation: UUID) throws {
        try Task.checkCancellation()
        guard connection?.generation == generation else { throw RPCError("Codex is disconnected.") }
    }

    private func ensureConnected() async throws {
        try Task.checkCancellation()
        if let handshake { return try await handshake.value }
        if connection != nil { return }
        let generation = try launch()
        let task = Task { try await initialize(generation: generation) }
        handshake = task
        try await task.value
    }

    private func initialize(generation: UUID) async throws {
        do {
            _ = try await request("initialize", [
                "clientInfo": .object(["name": .string("plaude"), "title": .string("Plaude"), "version": .string("1.0.0")]),
                "capabilities": .object(["experimentalApi": .bool(true)])
            ])
            try requireConnection(generation)
            try write(.object(["method": .string("initialized")]))
            handshake = nil
        } catch {
            if connection?.generation == generation { disconnect(RPCError(error.localizedDescription)) }
            throw error
        }
    }

    private func launch() throws -> UUID {
        guard let executable, Self.isExecutable(executable) else {
            throw RPCError("Plaude Code uses Pi; the legacy Codex backend is disabled.")
        }
        let socket = daemonSocket ?? (useExistingDaemon ? Self.activeDaemonSocket() : nil)
        let process = Process(), input = Pipe(), output = Pipe()
        let handle = input.fileHandleForWriting
        _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.executableURL = executable
        process.arguments = socket.map { ["app-server", "proxy", "--sock", $0.path] } ?? ["app-server"]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var environment = ProcessInfo.processInfo.environment
        let inheritedPath = environment["PATH"] ?? ""
        let macPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        environment["PATH"] = ([inheritedPath].filter { !$0.isEmpty } + macPaths).joined(separator: ":")
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        let generation = UUID()
        let frames = AsyncStream.makeStream(of: Data.self)
        let outputReader = output.fileHandleForReading
        outputReader.readabilityHandler = { handle in
            let bytes = handle.availableData
            if bytes.isEmpty {
                handle.readabilityHandler = nil
                frames.continuation.finish()
            } else {
                frames.continuation.yield(bytes)
            }
        }
        do { try process.run() }
        catch {
            outputReader.readabilityHandler = nil
            frames.continuation.finish()
            throw RPCError("Could not launch the local Codex CLI: " + error.localizedDescription)
        }
        let reader = Task { [weak self] in
            var framer = RPCFramer()
            do {
                for await bytes in frames.stream {
                    guard let self else { break }
                    for message in try framer.append(bytes) {
                        await self.receive(message, generation: generation)
                    }
                }
                await self?.lostConnection(generation, "Codex App Server disconnected.")
            } catch {
                await self?.lostConnection(generation, "Codex App Server returned an invalid frame.")
            }
        }
        connection = Connection(generation: generation, process: process, input: handle,
                                output: outputReader, reader: reader, shared: socket != nil)
        return generation
    }

    private static func activeDaemonSocket() -> URL? {
        let configured = ProcessInfo.processInfo.environment["CODEX_HOME"]
        let home = configured.flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0, isDirectory: true) : nil }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        let socket = home.appendingPathComponent("app-server-control/app-server-control.sock")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: socket.path),
              attributes[.type] as? FileAttributeType == .typeSocket,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { return nil }
        return socket
    }

    private func request(_ method: String, _ fields: [String: JSON]) async throws -> JSON {
        try Task.checkCancellation()
        guard connection != nil else { throw RPCError("Codex is disconnected.") }
        requestID += 1
        let id = requestID
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(40)) }
                    catch { return }
                    await self?.finishRequest(id, .failure(RPCError("Codex did not acknowledge \(method). Check the thread before retrying.")))
                }
                pending[id] = Pending(continuation: continuation, timeout: timeout)
                do {
                    try write(.object(["id": .number(Double(id)), "method": .string(method), "params": .object(fields)]))
                } catch {
                    disconnect(RPCError("Codex App Server disconnected."))
                }
            }
        } onCancel: {
            Task { await self.finishRequest(id, .failure(CancellationError())) }
        }
    }

    private func finishRequest(_ id: Int, _ result: Result<JSON, Error>) {
        guard let request = pending.removeValue(forKey: id) else { return }
        request.timeout.cancel()
        request.continuation.resume(with: result)
    }

    private func write(_ envelope: JSON) throws {
        guard let connection, connection.process.isRunning else { throw RPCError("Codex is disconnected.") }
        var data = try JSONEncoder().encode(envelope)
        data.append(10)
        try connection.input.write(contentsOf: data)
    }

    private func receive(_ message: JSON, generation: UUID) {
        guard connection?.generation == generation else { return }
        let method = message["method"].string
        let params = message["params"], wireID = message["id"]
        if method.isEmpty {
            guard case .number(let raw) = wireID, let id = Int(exactly: raw) else { return }
            if !message["error"].isNull {
                let error = message["error"]
                let explanation = error["message"].string
                let text = error["code"] == .number(-32600) && explanation.contains("already has an active writer")
                    ? "This thread is open in another Codex client. Release it there and try again."
                    : explanation
                finishRequest(id, .failure(RPCError(text, data: error)))
            } else { finishRequest(id, .success(message["result"])) }
            return
        }
        if !wireID.isNull {
            handleServerRequest(method, params: params, id: wireID)
            return
        }
        let thread = params["threadId"].string, turn = params["turn"]["id"].string
        switch method {
        case "turn/started":
            if !thread.isEmpty, !turn.isEmpty {
                running[thread] = turn
                approvals = approvals.filter { $0.value.threadID != thread || $0.value.turnID.isEmpty || $0.value.turnID == turn }
            }
        case "turn/completed":
            if !thread.isEmpty, !turn.isEmpty { completedTurns[thread] = turn }
            if starting.contains(thread) { finishedWhileStarting[thread, default: []].insert(turn) }
            if running[thread] == turn { running.removeValue(forKey: thread) }
            approvals = approvals.filter { $0.value.threadID != thread || $0.value.turnID != turn }
            for item in params["turn"]["items"].array { rememberChildActivity(item, parent: thread) }
        case "thread/closed":
            subscribed.removeValue(forKey: thread)
            running.removeValue(forKey: thread)
            approvals = approvals.filter { $0.value.threadID != thread }
        case "item/started", "item/completed":
            rememberChildActivity(params["item"], parent: thread)
        case "thread/started":
            rememberChildren(from: params["thread"])
        case "serverRequest/resolved":
            if let resolved = approvals.first(where: { $0.value.threadID == thread && $0.value.wireID == params["requestId"] }) {
                approvals.removeValue(forKey: resolved.key)
                eventSink.yield(.object(["method": .string(method), "params": params,
                                        "plaudeApprovalToken": .string(resolved.key)]))
                return
            }
        default: break
        }
        eventSink.yield(message)
    }

    private func handleServerRequest(_ method: String, params: JSON, id: JSON) {
        switch method {
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval", "item/permissions/requestApproval",
             "item/tool/requestUserInput", "mcpServer/elicitation/request":
            let thread = params["threadId"].string, turn = params["turnId"].string
            guard !thread.isEmpty, !turn.isEmpty || method == "mcpServer/elicitation/request" else {
                return rejectUnsupported(method, id: id)
            }
            guard turn.isEmpty || (completedTurns[thread] != turn && (running[thread] == nil || running[thread] == turn)) else { return }
            let request = Approval(wireID: id, method: method, threadID: thread, turnID: turn, params: params)
            let existing = approvals.first { $0.value.wireID == id }
            if let existing, existing.value == request { return }
            if let existing {
                approvals.removeValue(forKey: existing.key)
                eventSink.yield(.object(["method": .string("serverRequest/resolved"),
                                        "params": .object(["threadId": .string(existing.value.threadID)]),
                                        "plaudeApprovalToken": .string(existing.key)]))
            }
            let token = UUID().uuidString
            approvals[token] = request
            eventSink.yield(.object(["method": .string(method), "params": params, "id": id,
                                    "plaudeApprovalToken": .string(token)]))
        default:
            rejectUnsupported(method, id: id)
        }
    }

    private func rejectUnsupported(_ method: String, id: JSON) {
        try? write(.object(["id": id, "error": .object(["code": .number(-32601),
            "message": .string("Plaude does not handle this Codex request: \(method)")])]))
    }

    private func lostConnection(_ generation: UUID, _ message: String) {
        guard connection?.generation == generation else { return }
        disconnect(RPCError(message))
    }

    private func disconnect(_ error: RPCError, emit: Bool = true) {
        if let connection {
            connection.reader.cancel()
            connection.output.readabilityHandler = nil
            try? connection.input.close()
            let process = connection.process
            // Closing stdin lets App Server unwind its turns first. For a
            // shared daemon this closes only the proxy client we launched.
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if process.isRunning { process.terminate() }
            }
        }
        connection = nil
        handshake?.cancel()
        handshake = nil
        approvals.removeAll()
        subscribed.removeAll()
        opening.removeAll()
        starting.removeAll()
        finishedWhileStarting.removeAll()
        running.removeAll()
        completedTurns.removeAll()
        childThreads.removeAll()
        hydratedThreadHistory.removeAll()
        for id in Array(pending.keys) { finishRequest(id, .failure(error)) }
        if emit { eventSink.yield(.object(["method": .string("plaude/disconnected"),
                                         "params": .object(["message": .string(error.message)])])) }
    }

    private struct Connection {
        let generation: UUID
        let process: Process
        let input: FileHandle
        let output: FileHandle
        let reader: Task<Void, Never>
        let shared: Bool
    }

    private struct Pending {
        let continuation: CheckedContinuation<JSON, Error>
        let timeout: Task<Void, Never>
    }

    private struct Approval: Equatable {
        let wireID: JSON
        let method: String
        let threadID: String
        let turnID: String
        let params: JSON
    }
}

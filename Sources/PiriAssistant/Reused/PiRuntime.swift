import PiKit
import Darwin
import Foundation

enum PiMode: String, Sendable {
    case personal
    case work
}

struct PiRequest: Sendable {
    var text: String
    var sessionKey: String
    var systemPrompt: String
    var workingDirectory: URL
    var image: Data? = nil
    var imageMIME: String = "image/jpeg"
    var mode: PiMode
    var executable: URL? = nil
    var ephemeral = false
    var callTools: Bool? = nil
    var thinking: String = "off"
    var model: String? = nil
    var skillPaths: [URL] = []
    var peerTools = false
    var extensionPaths: [URL] = []
    var initialText: String? = nil
    var imageRequired = true
    var groupCall = false
    var callEvent = false
    var egoBrowser = false
    /// Piri: explicit native tool names. When set, replaces the Oregairu mode table.
    var nativeToolNames: [String]? = nil
    /// Piri: serialized tool schemas passed per-connection to `native-tools.mjs`.
    var nativeToolSchemasJSON: String? = nil
    var finalAnswerOnly = false
}

enum PiEvent: Sendable {
    case text(String)
    case toolStarted(String, String, String)
    case toolFinished(String, String, Bool, String, CuetActionEvidence.Receipt?)
    case compactionStarted
    case compactionFinished(succeeded: Bool)
}

struct PiToolResult: Sendable {
    enum DesktopFrameChange: String, Sendable {
        case unchanged, replaced, invalidated
    }

    var text: String
    var image: Data? = nil
    var imageMIME: String = "image/jpeg"
    var ok = true
    var replyCard: PiriReplyCard? = nil
    var desktopFrameChange: DesktopFrameChange = .unchanged
    var musicDestinationChange: PiriMusicRouting.DestinationChange? = nil
    var completedTurnReply: String? = nil
    var desktopWindow: PiriDesktopWindow? = nil
    var desktopPlayback: PiriDesktopPlayback? = nil
    var desktopInputNeedsReview = false
    var desktopReadbackCompleted = false
    var evidence: CuetActionEvidence.Receipt? = nil

    var modelText: String {
        desktopFrameChange == .invalidated ? "【当前窗口画面已失效】\n" + text : text
    }
}

@MainActor
final class PiRuntime {
    typealias ToolHandler = @MainActor (String, [String: Any]) async -> PiToolResult

    var onTool: ToolHandler?
    private var connection: PiConnection?
    private var deferredTurn: (id: UUID, task: Task<Void, Never>)?

    nonisolated static var executableURL: URL? {
        let path = PlaudePiLaunch.current.withLock { $0.executable }
        return FileManager.default.isExecutableFile(atPath: path) ? URL(fileURLWithPath: path) : nil
    }

    nonisolated static func resource(_ relative: String) -> URL? {
        let root: URL
        if Bundle.main.bundleURL.pathExtension == "app" {
            guard let resources = Bundle.main.resourceURL else { return nil }
            root = resources.appending(path: "Assistant")
        } else {
            root = PlaudeEdition.resourceRoot
                .appending(path: "Resources/Assistant")
        }
        let url = root.appending(path: relative)
        return FileManager.default.isReadableFile(atPath: url.path) ? url : nil
    }

    nonisolated static var egoBrowserSkillURL: URL? { resource("Pi/Skills/ego-browser/SKILL.md") }

    func stream(_ request: PiRequest) -> AsyncThrowingStream<PiEvent, Error> {
        AsyncThrowingStream { continuation in
            if let connection, connection.isAborting, deferredTurn == nil {
                let id = UUID()
                let turn = Task { [weak self] in
                    await connection.waitForAbort()
                    guard let self, self.connection === connection, deferredTurn?.id == id else {
                        continuation.finish(throwing: CancellationError())
                        return
                    }
                    deferredTurn = nil
                    guard !Task.isCancelled else {
                        continuation.finish(throwing: CancellationError())
                        return
                    }
                    submit(request, continuation: continuation)
                }
                deferredTurn = (id, turn)
                continuation.onTermination = { _ in turn.cancel() }
            } else {
                submit(request, continuation: continuation)
            }
        }
    }

    private func submit(_ request: PiRequest, continuation: AsyncThrowingStream<PiEvent, Error>.Continuation) {
        do {
            guard connection?.busy != true, deferredTurn == nil else { throw PiRuntimeError.busy }
            guard let executable = request.executable ?? Self.executableURL else {
                throw PiRuntimeError.executableMissing
            }
            let configuration = try PiConfiguration(request: request, executable: executable)
            let active: PiConnection
            let text: String
            if let running = connection, running.matches(configuration) {
                active = running
                text = request.text
            } else {
                close()
                active = try PiConnection(configuration: configuration) { [weak self] name, args in
                    guard let handler = self?.onTool else {
                        return PiToolResult(text: "当前没有启用这项原生操作。", ok: false)
                    }
                    return await handler(name, args)
                }
                connection = active
                text = request.initialText ?? request.text
            }
            active.submit(text: text, image: request.image, imageMIME: request.imageMIME,
                          imageRequired: request.imageRequired, finalAnswerOnly: request.finalAnswerOnly,
                          continuation: continuation)
        } catch {
            continuation.finish(throwing: error)
        }
    }

    func abort() {
        deferredTurn?.task.cancel()
        deferredTurn = nil
        connection?.abort()
    }

    nonisolated static func finalAssistantText(_ message: [String: Any]) -> String? {
        let blocks = message["content"] as? [[String: Any]] ?? []
        let stop = message["stopReason"] as? String
        guard stop != "toolUse", stop != "aborted", stop != "error",
              !blocks.contains(where: { $0["type"] as? String == "toolCall" }) else { return nil }
        let text = blocks.filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }.joined()
        return text.contains(where: { !$0.isWhitespace }) ? text : nil
    }

    func close() {
        deferredTurn?.task.cancel()
        deferredTurn = nil
        connection?.close()
        connection = nil
    }
}

private struct PiConfiguration: Equatable {
    private static let extensionFileTypes: Set<String> = ["js", "mjs", "cjs", "ts", "mts", "cts"]

    let executable: URL
    let sessionKey: String
    let cwd: URL
    let systemPrompt: String
    let mode: PiMode
    let liveCall: Bool
    let groupCall: Bool
    let callToolsEnabled: Bool
    let thinking: String
    let model: String?
    let skillPaths: [URL]
    let extensionPaths: [URL]
    let egoBrowserSkill: URL?
    let peerTools: Bool
    let explicitTools: [String]?
    let explicitToolSchemasJSON: String?

    init(request: PiRequest, executable: URL) throws {
        thinking = request.thinking
        explicitTools = request.nativeToolNames
        explicitToolSchemasJSON = request.nativeToolSchemasJSON
        self.executable = executable
        sessionKey = request.sessionKey
        cwd = request.workingDirectory.standardizedFileURL
        systemPrompt = request.systemPrompt
        mode = request.mode
        groupCall = request.groupCall
        callToolsEnabled = request.callTools ?? (request.ephemeral && request.mode == .personal)
        liveCall = groupCall || request.callEvent || callToolsEnabled
        egoBrowserSkill = request.egoBrowser ? PiRuntime.egoBrowserSkillURL : nil
        model = request.model?.trimmingCharacters(in: .whitespacesAndNewlines)
        if !liveCall, request.mode == .work {
            skillPaths = request.skillPaths
            extensionPaths = try request.extensionPaths.map { selected in
                let file = selected.standardizedFileURL.resolvingSymlinksInPath()
                guard file.isFileURL, Self.extensionFileTypes.contains(file.pathExtension.lowercased()),
                      FileManager.default.isReadableFile(atPath: file.path),
                      (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                    throw PiRuntimeError.selectedExtensionUnavailable(selected.lastPathComponent)
                }
                return file
            }
        } else {
            skillPaths = []
            extensionPaths = []
        }
        peerTools = request.peerTools
    }

    var backendMode: String {
        liveCall ? (groupCall ? "group-call" : "call") : mode.rawValue
    }

    var nativeTools: Set<String> { Set(explicitTools ?? []) }

    var availableSkillPaths: [URL] {
        skillPaths + [egoBrowserSkill].compactMap { $0 }
    }
}

enum PiRuntimeError: LocalizedError {
    case executableMissing
    case extensionMissing
    case selectedExtensionUnavailable(String)
    case busy
    case unsupportedImageModel
    case protocolFailure(String)
    case disconnected(String)

    var errorDescription: String? {
        switch self {
        case .executableMissing: "找不到 Pi。请在设置中选择 Pi 可执行文件。"
        case .extensionMissing: "应用程序缺少 Pi 原生工具扩展。"
        case .selectedExtensionUnavailable(let name): "无法加载 PI 扩展「\(name)」，请在设置中重新选择该文件。"
        case .busy: "Pi 正在处理当前请求。"
        case .unsupportedImageModel: "当前 Pi 模型不支持图像输入。请选择支持图像的模型。"
        case .protocolFailure(let message): message
        case .disconnected(let details):
            details.isEmpty ? "Pi 进程意外退出。" : "Pi 进程意外退出。\n\(details)"
        }
    }
}

@MainActor
private final class PiConnection {
    private typealias Continuation = AsyncThrowingStream<PiEvent, Error>.Continuation

    private struct Turn {
        let id = UUID().uuidString
        let continuation: Continuation
        let finalAnswerOnly: Bool
        var textDeltasReceived = false
        var textEndsWithNewline = false
        var assistantError: String?
        var completedReply: String?
        // The Piri bridge runs native tools sequentially. Bind the Swift receipt
        // to Pi's actual call ID, never infer success from provider text.
        var nativeCall: (name: String, id: String)?
        var receipts: [String: (evidence: CuetActionEvidence.Receipt, ok: Bool)] = [:]
        var desktopBatch = PiriToolCatalog.DesktopBatch()
    }

    private let configuration: PiConfiguration
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let diagnostic = Pipe()
    private let writer = DispatchQueue(label: "local.piri.pi.stdin", qos: .userInitiated)
    private let onTool: PiRuntime.ToolHandler
    private var reader: Task<Void, Never>?
    private var diagnosticReader: Task<Void, Never>?
    private var stderr = Data()
    private var stdout = Data()
    private var turn: Turn?
    private var modelProbe: String?
    private var probingModelCatalog = false
    private var pendingPrompt: (command: [String: Any], imageRequired: Bool)?
    private var modelSupportsImages: Bool?
    private var modelSelectionConfirmed = false
    private var abortID: String?
    private var abortDeadline: Task<Void, Never>?
    private var abortWaiters: [CheckedContinuation<Void, Never>] = []
    private var nativeRequests: [String: Task<Void, Never>] = [:]
    private var closed = false

    var busy: Bool { turn != nil || abortID != nil }
    var isAborting: Bool { abortID != nil }

    init(configuration: PiConfiguration, onTool: @escaping PiRuntime.ToolHandler) throws {
        self.configuration = configuration
        self.onTool = onTool
        process.executableURL = configuration.executable
        process.currentDirectoryURL = configuration.cwd
        process.standardInput = input
        process.standardOutput = output
        process.standardError = diagnostic
        try PiKit.PiRuntime.prepareDirectories()
        try PiKit.PiRuntime.validate(executable: configuration.executable.path)
        var environment = PiKit.PiRuntime.environment()
        environment["OREGAIRU_PI_MODE"] = configuration.backendMode
        environment["OREGAIRU_PI_PEER_TOOLS"] = configuration.peerTools ? "1" : "0"
        environment["OREGAIRU_PI_EGO_BROWSER"] = configuration.egoBrowserSkill == nil ? "0" : "1"
        if let schemas = configuration.explicitToolSchemasJSON {
            environment["PIRI_TOOLS"] = schemas
        }
        if configuration.backendMode == "work", !configuration.availableSkillPaths.isEmpty {
            let paths = try JSONEncoder().encode(configuration.availableSkillPaths.map(\.path))
            environment["OREGAIRU_PI_SKILL_PATHS"] = String(decoding: paths, as: UTF8.self)
        }
        process.environment = environment
        process.arguments = try Self.arguments(for: configuration)
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        try process.run()

        let outputStream = Self.chunks(from: output.fileHandleForReading)
        let diagnosticStream = Self.chunks(from: diagnostic.fileHandleForReading)
        reader = Task { [weak self] in
            for await data in outputStream {
                self?.receive(data)
            }
            self?.didDisconnect()
        }
        diagnosticReader = Task { [weak self] in
            for await data in diagnosticStream {
                guard let self else { break }
                stderr.append(data)
                if stderr.count > 8_192 { stderr.removeFirst(stderr.count - 8_192) }
            }
        }
    }

    private static func arguments(for configuration: PiConfiguration) throws -> [String] {
        var arguments = [
            "--mode", "rpc", "--no-session", "--no-approve", "--no-extensions", "--no-mcp",
            "--no-skills", "--no-prompt-templates", "--no-themes", "--no-context-files"
        ]
        if !configuration.systemPrompt.isEmpty {
            arguments += ["--system-prompt", configuration.systemPrompt]
        }
        if let model = configuration.model, !model.isEmpty { arguments += ["--model", model] }
        if configuration.liveCall { arguments += ["--thinking", configuration.thinking] }

        if configuration.nativeTools.isEmpty {
            arguments.append("--no-tools")
        } else {
            guard let extensionURL = PiRuntime.resource("Pi/native-tools.mjs") else {
                throw PiRuntimeError.extensionMissing
            }
            arguments += ["--extension", extensionURL.path]
            for skill in configuration.availableSkillPaths {
                arguments += ["--skill", skill.path]
            }
            if configuration.backendMode == "work" {
                arguments.append("--no-builtin-tools")
                for selected in configuration.extensionPaths {
                    arguments += ["--extension", selected.path]
                }
            } else {
                arguments += ["--tools", configuration.nativeTools.sorted().joined(separator: ",")]
            }
        }

        return arguments
    }

    private static func chunks(from handle: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            handle.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                } else {
                    continuation.yield(data)
                }
            }
            continuation.onTermination = { _ in handle.readabilityHandler = nil }
        }
    }

    func matches(_ other: PiConfiguration) -> Bool {
        !closed && process.isRunning && configuration == other
    }

    fileprivate func submit(text: String, image: Data?, imageMIME: String, imageRequired: Bool, finalAnswerOnly: Bool,
                            continuation: AsyncThrowingStream<PiEvent, Error>.Continuation) {
        let next = Turn(continuation: continuation, finalAnswerOnly: finalAnswerOnly)
        turn = next
        continuation.onTermination = { [weak self] termination in
            guard case .cancelled = termination else { return }
            Task { @MainActor [weak self] in
                guard self?.turn?.id == next.id else { return }
                self?.abort()
            }
        }
        var command: [String: Any] = ["id": next.id, "type": "prompt", "message": text]
        if let image {
            if modelSupportsImages == false, imageRequired {
                finish(PiRuntimeError.unsupportedImageModel)
                return
            }
            if modelSupportsImages != false {
                command["images"] = [["type": "image", "data": image.base64EncodedString(), "mimeType": imageMIME]]
            }
        }
        let verifySelection = configuration.model?.isEmpty == false && !modelSelectionConfirmed
        let verifyImages = modelSupportsImages == nil && (image != nil || (configuration.liveCall && configuration.callToolsEnabled && !configuration.groupCall))
        if verifySelection || verifyImages {
            let id = UUID().uuidString
            modelProbe = id
            pendingPrompt = (command, imageRequired && image != nil)
            send(["id": id, "type": "get_state"])
            return
        }
        send(command)
    }

    private func send(_ command: [String: Any]) {
        do {
            var frame = try JSONSerialization.data(withJSONObject: command)
            frame.append(0x0a)
            let data = frame
            let handle = input.fileHandleForWriting
            writer.async { [weak self] in
                do { try handle.write(contentsOf: data) }
                catch {
                    Task { @MainActor [weak self] in
                        self?.didDisconnect()
                    }
                }
            }
        } catch {
            finish(error)
        }
    }

    private func receive(_ data: Data) {
        guard !closed else { return }
        stdout.append(data)
        while let newline = stdout.firstIndex(of: 0x0a) {
            let record = stdout.prefix(upTo: newline)
            stdout.removeSubrange(...newline)
            guard let object = try? JSONSerialization.jsonObject(with: record) as? [String: Any] else { continue }
            interpret(object)
        }
    }

    private func interpret(_ event: [String: Any]) {
        switch event["type"] as? String {
        case "response":
            handleResponse(event)
        case "extension_ui_request":
            handleNativeRequest(event)
        case "agent_settled":
            if abortID == nil {
                if let reply = turn?.completedReply {
                    turn?.continuation.yield(.text(reply))
                    finish()
                } else if event["aborted"] as? Bool == true {
                    finish(CancellationError())
                } else if let error = turn?.assistantError {
                    finish(PiRuntimeError.protocolFailure(error))
                } else {
                    finish()
                }
            }
        case "compaction_start":
            if abortID == nil { turn?.continuation.yield(.compactionStarted) }
        case "compaction_end":
            if abortID == nil {
                turn?.continuation.yield(.compactionFinished(succeeded: event["result"] is [String: Any]))
            }
        case "agent_start":
            turn?.assistantError = nil
        case "turn_start":
            turn?.desktopBatch = PiriToolCatalog.DesktopBatch()
        case "message_start":
            if let message = event["message"] as? [String: Any], message["role"] as? String == "assistant" {
                turn?.textDeltasReceived = false
                turn?.textEndsWithNewline = false
            }
        case "message_update":
            if turn?.completedReply == nil, turn?.finalAnswerOnly != true,
               let messageEvent = event["assistantMessageEvent"] as? [String: Any],
               messageEvent["type"] as? String == "text_delta",
               let delta = messageEvent["delta"] as? String, !delta.isEmpty, abortID == nil {
                turn?.textDeltasReceived = true
                turn?.textEndsWithNewline = delta.last?.isNewline == true
                turn?.continuation.yield(.text(delta))
            }
        case "message_end":
            handleMessageEnd(event)
        case "tool_execution_start":
            if let name = event["toolName"] as? String, let id = event["toolCallId"] as? String {
                let args = event["args"] as? [String: Any] ?? (event["input"] as? [String: Any] ?? [:])
                turn?.nativeCall = (name, id)
                let summary = Self.summarizeToolArgs(name: name, args: args)
                turn?.continuation.yield(.toolStarted(name, id, summary))
            }
        case "tool_execution_end":
            if let name = event["toolName"] as? String {
                let id = (event["toolCallId"] as? String) ?? name
                let ok = event["isError"] as? Bool != true
                let preview = Self.summarizeToolResult(event["result"])
                let receipt = turn?.receipts.removeValue(forKey: id)
                if turn?.nativeCall?.id == id { turn?.nativeCall = nil }
                let skipped = turn?.completedReply != nil && receipt == nil && !ok
                turn?.continuation.yield(.toolFinished(name, id, receipt?.ok ?? ok, preview,
                                                       skipped ? .withheld : receipt?.evidence))
            }
        default:
            break
        }
    }

    private static func matchesModel(_ model: [String: Any], selection: String) -> Bool {
        guard let id = model["id"] as? String, !id.isEmpty else { return false }
        guard selection.contains("/") else { return selection == id }
        guard let provider = model["provider"] as? String, !provider.isEmpty else { return false }
        return selection == provider + "/" + id
    }

    private func handleResponse(_ event: [String: Any]) {
        guard let id = event["id"] as? String else { return }
        if id == abortID {
            finish(CancellationError())
            settleAbort()
            return
        }
        if id == modelProbe {
            let checkingCatalog = probingModelCatalog
            modelProbe = nil; probingModelCatalog = false
            guard var pending = pendingPrompt else { return }
            pendingPrompt = nil
            let data = event["data"] as? [String: Any]
            if checkingCatalog {
                let available = data?["models"] as? [[String: Any]] ?? []
                guard event["success"] as? Bool == true, let selected = configuration.model,
                      available.contains(where: { Self.matchesModel($0, selection: selected) }) else {
                    finish(PiRuntimeError.protocolFailure(RPCError.modelResolutionMessage))
                    return
                }
                modelSelectionConfirmed = true
            } else {
                let model = data?["model"] as? [String: Any]
                if let input = model?["input"] as? [String] {
                    modelSupportsImages = input.contains("image")
                }
                if let selected = configuration.model, !selected.isEmpty, !modelSelectionConfirmed {
                    guard event["success"] as? Bool == true, let model, Self.matchesModel(model, selection: selected) else {
                        finish(PiRuntimeError.protocolFailure(RPCError.modelResolutionMessage))
                        return
                    }
                    // Pi can synthesize an arbitrary ID in get_state after --model.
                    // Require membership in the live catalog before sending user data.
                    let request = UUID().uuidString
                    pendingPrompt = pending
                    modelProbe = request; probingModelCatalog = true
                    send(["id": request, "type": "get_available_models"])
                    return
                }
            }
            if modelSupportsImages == false, pending.imageRequired {
                finish(PiRuntimeError.unsupportedImageModel)
            } else {
                if modelSupportsImages == false { pending.command.removeValue(forKey: "images") }
                send(pending.command)
            }
            return
        }

        guard id == turn?.id else { return }
        if event["success"] as? Bool == false {
            let explanation = event["error"] as? String ?? "Pi 无法接受此请求。"
            finish(PiRuntimeError.protocolFailure(explanation))
        } else if let data = event["data"] as? [String: Any], data["disposition"] as? String == "handled" {
            finish()
        }
    }

    private func handleMessageEnd(_ event: [String: Any]) {
        guard abortID == nil, turn?.completedReply == nil, let message = event["message"] as? [String: Any],
              message["role"] as? String == "assistant" else { return }
        if message["stopReason"] as? String == "error" {
            turn?.assistantError = RPCError.piPromptFailure(message["errorMessage"] as? String ?? "").localizedDescription
            return
        }
        if turn?.finalAnswerOnly == true {
            if let text = PiRuntime.finalAssistantText(message) { turn?.continuation.yield(.text(text)) }
            return
        }
        if turn?.textDeltasReceived == false, let blocks = message["content"] as? [[String: Any]] {
            let text = blocks.filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }.joined()
            if !text.isEmpty {
                turn?.textDeltasReceived = true
                turn?.textEndsWithNewline = text.last?.isNewline == true
                turn?.continuation.yield(.text(text))
            }
        }
        if configuration.liveCall, turn?.textDeltasReceived == true, turn?.textEndsWithNewline == false {
            // A tool-use message and the next assistant message are separate
            // blocks. Finish the current spoken/caption line before the next.
            turn?.continuation.yield(.text("\n"))
        }
    }

    private func handleNativeRequest(_ event: [String: Any]) {
        guard let method = event["method"] as? String, let id = event["id"] as? String else { return }
        guard method == "input" else {
            if ["select", "confirm", "editor"].contains(method) {
                send(["type": "extension_ui_response", "id": id, "cancelled": true])
            }
            return
        }
        let prefix = "oregairu-native-tool:"
        guard let title = event["title"] as? String, title.hasPrefix(prefix),
              let request = try? JSONSerialization.jsonObject(
                with: Data(title.dropFirst(prefix.count).utf8)
              ) as? [String: Any],
              let name = request["name"] as? String,
              var arguments = request["args"] as? [String: Any],
              let turnID = turn?.id, abortID == nil,
              configuration.nativeTools.contains(name), nativeRequests[id] == nil else {
            send(["type": "extension_ui_response", "id": id, "cancelled": true])
            return
        }
        if configuration.liveCall, let modelSupportsImages {
            arguments["include_images"] = modelSupportsImages
        }
        let toolArguments = arguments
        nativeRequests[id] = Task { [weak self] in
            guard let self, !Task.isCancelled, !closed, abortID == nil, turn?.id == turnID else { return }
            let result: PiToolResult
            if let reply = turn?.completedReply {
                result = .init(text: reply, ok: false, completedTurnReply: reply, evidence: .withheld)
            } else if let withheld = turn?.desktopBatch.withheld(name: name, arguments: toolArguments) {
                result = withheld
            } else {
                result = await onTool(name, toolArguments)
            }
            guard !Task.isCancelled, !closed, turn?.id == turnID else { return }
            nativeRequests[id] = nil
            if let call = turn?.nativeCall, call.name == name, let evidence = result.evidence {
                turn?.receipts[call.id] = (evidence, result.ok)
            }
            turn?.desktopBatch.record(result)
            if let reply = result.completedTurnReply { turn?.completedReply = reply }
            var response: [String: Any] = ["text": result.modelText, "ok": result.ok,
                                          "desktopFrameChange": result.desktopFrameChange.rawValue]
            if turn?.completedReply != nil { response["completedTurn"] = true }
            if let image = result.image, configuration.liveCall, modelSupportsImages != false {
                response["image"] = image.base64EncodedString()
                response["imageMIME"] = result.imageMIME
            }
            if let data = try? JSONSerialization.data(withJSONObject: response),
               let value = String(data: data, encoding: .utf8) {
                send(["type": "extension_ui_response", "id": id, "value": value])
            } else {
                send(["type": "extension_ui_response", "id": id, "cancelled": true])
            }
        }
    }

    func abort() {
        guard turn != nil, abortID == nil else { return }
        if modelProbe != nil {
            modelProbe = nil
            pendingPrompt = nil
            finish(CancellationError())
            return
        }
        let id = UUID().uuidString
        abortID = id
        send(["id": id, "type": "abort"])
        cancelNativeRequests(respond: true)
        abortDeadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, self?.abortID == id else { return }
            self?.close()
        }
    }

    func waitForAbort() async {
        guard isAborting else { return }
        await withCheckedContinuation { abortWaiters.append($0) }
    }

    private func settleAbort() {
        abortID = nil
        abortDeadline?.cancel()
        abortDeadline = nil
        let waiters = abortWaiters
        abortWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func cancelNativeRequests(respond: Bool) {
        for (id, task) in nativeRequests {
            task.cancel()
            if respond { send(["type": "extension_ui_response", "id": id, "cancelled": true]) }
        }
        nativeRequests.removeAll()
    }

    private func finish(_ error: Error? = nil) {
        cancelNativeRequests(respond: false)
        modelProbe = nil; probingModelCatalog = false
        pendingPrompt = nil
        let continuation = turn?.continuation
        turn = nil
        if let error {
            continuation?.finish(throwing: error)
        } else {
            continuation?.finish()
        }
    }

    private func didDisconnect() {
        guard !closed else { return }
        finish(PiRuntimeError.disconnected(String(decoding: stderr.suffix(2_000), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)))
        close()
    }

    func close() {
        guard !closed else { return }
        closed = true
        finish(CancellationError())
        settleAbort()
        reader?.cancel()
        diagnosticReader?.cancel()
        reader = nil
        diagnosticReader = nil
        if process.isRunning { process.terminate() }
        let handle = input.fileHandleForWriting
        writer.async { try? handle.close() }
    }

    private static func summarizeToolArgs(name: String, args: [String: Any]) -> String {
        let semantic = PiriToolCatalog.summarize(name: name, arguments: args)
        if !semantic.isEmpty { return semantic }
        if let command = args["command"] as? String, !command.isEmpty { return String(command.prefix(120)) }
        if let pattern = args["pattern"] as? String, !pattern.isEmpty { return String(pattern.prefix(100)) }
        if let fact = args["fact"] as? String { return String(fact.prefix(100)) }
        return ""
    }

    private static func summarizeToolResult(_ result: Any?) -> String {
        guard let dict = result as? [String: Any],
              let content = dict["content"] as? [[String: Any]] else { return "" }
        let joined = content
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(joined.prefix(400))
    }
}

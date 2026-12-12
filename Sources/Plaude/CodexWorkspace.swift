import Foundation
import SwiftUI
import PiKit

struct CodexThreadRow: Identifiable, Equatable {
    let id: String
    let title: String
    let preview: String
    let cwd: String
    let updatedAt: Double
    let model: String
    let parentID: String
    let agentRole: String
    let agentName: String

    init(_ value: JSON) {
        id = value["id"].string
        preview = value["preview"].string
        cwd = value["cwd"].string
        let name = value["name"].string
        title = !name.isEmpty ? name : preview.isEmpty ? "Codex" : preview
        updatedAt = Double(value["updatedAt"].integer ?? 0)
        model = value["model"].string
        parentID = value["parentThreadId"].string.nilIfEmpty
            ?? value["source"]["subAgent"]["thread_spawn"]["parent_thread_id"].string
        agentRole = value["agentRole"].string
        agentName = value["agentNickname"].string
    }

    var wire: JSON {
        .object(["id": .string(id), "title": .string(String(title.prefix(260))), "preview": .string(String(preview.prefix(500))),
                 "cwd": .string(cwd), "updatedAt": .number(updatedAt), "model": .string(model)])
    }
}

/// Child identity comes only from Codex's persisted relationship or native tool events.
struct CodexSubagent: Identifiable, Equatable {
    var id: String
    var title = ""
    var role = ""
    var status = ""
    var model = ""
    var text = ""

    var displayName: String { title.isEmpty ? String(id.prefix(8)) : title }

    var wire: JSON {
        .object(["id": .string(id), "title": .string(displayName), "role": .string(role),
                 "status": .string(status), "model": .string(model),
                 "text": .string(DesktopTranscriptSupport.text(text, maxBytes: 6_000))])
    }
}

struct CodexEntry: Identifiable, Equatable {
    let id: String
    let role: String
    var text: String
    var label: String = ""
    var status: String = ""
    var detail: String = ""
    private var toolTitle = ""
    private var toolInput: [String: JSON] = [:]
    private var inlineImageBase64 = ""
    private var readsSkill = false
    private var summaryParts: [Int: String] = [:]
    private var startedAt: Date?
    private var completedAt: Date?
    var planSteps: [JSON]?

    init?(item: JSON) {
        id = item["id"].string
        guard !id.isEmpty else { return nil }
        let type = item["type"].string
        startedAt = Self.itemDate(item["startedAtMs"])
        completedAt = Self.itemDate(item["completedAtMs"])
        switch type {
        case "userMessage":
            role = "user"
            let blocks = item["content"].array
            let body = blocks.compactMap { block -> String? in
                switch block["type"].string {
                case "text": return block["text"].string.nilIfEmpty
                case "image", "localImage": return "▧"
                default: return nil
                }
            }.joined(separator: "\n")
            var added = Set(body.split(whereSeparator: \.isWhitespace).map(String.init))
            let skills = blocks.filter { $0["type"].string == "skill" }.map { $0["name"].string }
                .filter { !$0.isEmpty && added.insert("$" + $0).inserted }
            text = ([body] + skills.map { "$" + $0 }).filter { !$0.isEmpty }.joined(separator: "\n")
        case "agentMessage", "plan":
            role = type == "plan" ? "plan" : "assistant"
            text = item["text"].string
        case "reasoning":
            role = "reasoning"
            text = ""
            for (index, part) in item["summary"].array.enumerated() {
                summaryParts[index] = part.string
            }
            updateSummary()
        case "commandExecution":
            role = "tool"
            label = "Terminal"
            status = item["status"].string
            text = item["command"].string
            toolTitle = "terminal"
            toolInput = ["command": .string(text)]
            if !item["cwd"].string.isEmpty { toolInput["cwd"] = item["cwd"] }
            detail = item["aggregatedOutput"].string
            let actions = status == "declined" ? [] : item["commandActions"].array.compactMap(Self.presentationAction)
            if let read = actions.first(where: { $0["kind"].string == "skill" }) {
                readsSkill = true
                toolTitle = "skill_read"
                toolInput = ["path": read["path"]]
                detail = ""
            } else if !actions.isEmpty {
                toolInput["codexActions"] = .array(actions)
                if let action = actions.first(where: { $0["kind"].string != "execute" }) {
                    let kind = action["kind"].string
                    toolTitle = ["read": "read_file", "search": "search_files", "list": "list_files"][kind] ?? "terminal"
                    toolInput["path"] = action["path"]
                    toolInput["query"] = action["query"]
                }
            }
        case "fileChange":
            role = "tool"
            label = "Changes"
            status = item["status"].string
            text = ""
            updateFileChanges(item["changes"].array)
        case "collabAgentToolCall":
            role = "tool"
            label = "Codex · " + item["tool"].string
            status = item["status"].string
            text = item["prompt"].string
            toolTitle = "delegate_task: " + item["tool"].string
            if !text.isEmpty { toolInput["prompt"] = .string(text) }
            let receivers = item["receiverThreadIds"].array
            if !receivers.isEmpty { toolInput["receiverThreadIds"] = .array(receivers) }
        case "mcpToolCall", "dynamicToolCall":
            role = "tool"
            label = item["server"].string
            status = item["status"].string
            text = item["tool"].string
            let target = [item["server"].string, item["namespace"].string, text].filter { !$0.isEmpty }.joined(separator: " · ")
            toolTitle = (type == "mcpToolCall" ? "MCP" : "Tool") + (target.isEmpty ? "" : ": " + target)
            if !item["arguments"].isNull { toolInput["arguments"] = item["arguments"] }
            let content = type == "mcpToolCall" ? item["result"]["content"].array : item["contentItems"].array
            var output = content.filter { ["text", "inputText"].contains($0["type"].string) }.map { $0["text"].string }
            let structured = item["result"]["structuredContent"]
            if output.isEmpty, !structured.isNull { output.append(structured.pretty) }
            output.append(item["error"]["message"].string)
            detail = output.filter { !$0.isEmpty }.joined(separator: "\n\n")
        case "webSearch":
            role = "tool"
            let action = item["action"]
            text = item["query"].string.nilIfEmpty ?? action["query"].string
            toolTitle = ["openPage", "findInPage"].contains(action["type"].string) ? "web_extract" : "web_search"
            if !text.isEmpty { toolInput["query"] = .string(text) }
            if !action["url"].string.isEmpty { toolInput["url"] = action["url"] }
        case "imageView":
            role = "tool"
            label = "View image"
            text = item["path"].string
            toolTitle = "view_image"
            if !text.isEmpty { toolInput["path"] = .string(text) }
        case "imageGeneration":
            role = "tool"
            label = "Generate image"
            status = item["status"].string
            text = [item["savedPath"].string, item["path"].string, item["outputPath"].string].first { !$0.isEmpty } ?? ""
            toolTitle = "codex_image_generation"
            if !text.isEmpty { toolInput["path"] = .string(text) }
            if let prompt = item["revisedPrompt"].string.nilIfEmpty ?? item["prompt"].string.nilIfEmpty {
                toolInput["prompt"] = .string(prompt)
            }
            if let aspect = item["aspectRatio"].string.nilIfEmpty ?? item["aspect_ratio"].string.nilIfEmpty ?? item["size"].string.nilIfEmpty {
                toolInput["aspect_ratio"] = .string(aspect)
            }
            if let failure = item["error"]["message"].string.nilIfEmpty ?? item["error"].string.nilIfEmpty {
                toolInput["error"] = .string(failure)
            }
            if let rawResult = item["result"].string.nilIfEmpty, rawResult.utf8.count < 26 * 1024 * 1024 {
                inlineImageBase64 = rawResult
            }
        default:
            return nil
        }
    }

    private static func presentationAction(_ action: JSON) -> JSON? {
        let kind: String
        switch action["type"].string {
        case "read":
            let path = action["path"].string
            kind = !path.isEmpty && URL(fileURLWithPath: path).lastPathComponent == "SKILL.md" ? "skill" : "read"
        case "search": kind = "search"
        case "listFiles": kind = "list"
        case "unknown": kind = "execute"
        default: return nil
        }
        var projected: [String: JSON] = ["kind": .string(kind)]
        for key in ["name", "path", "query"] where !action[key].string.isEmpty {
            projected[key] = action[key]
        }
        let command = TerminalOutputPresentation.withoutControlSequences(action["command"].string)
        if !command.isEmpty { projected["command"] = .string(command) }
        return .object(projected)
    }

    init(id: String, role: String, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }

    mutating func appendSummary(_ delta: JSON, observedAt: Date) {
        guard role == "reasoning", case .number(let wireIndex) = delta["summaryIndex"],
              let index = Int(exactly: wireIndex), index >= 0, completedAt == nil else { return }
        startedAt = startedAt ?? observedAt
        summaryParts[index, default: ""] += delta["delta"].string
        updateSummary()
    }

    private mutating func updateSummary() {
        text = summaryParts.keys.sorted().compactMap { summaryParts[$0]?.nilIfEmpty }.joined(separator: "\n\n")
    }

    private static func itemDate(_ value: JSON) -> Date? {
        guard case .number(let milliseconds) = value, milliseconds.isFinite, milliseconds > 0 else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    mutating func reconcile(previous: CodexEntry?, lifecycle: JSON = .null, starting: Bool = false, completing: Bool = false,
                            observedAt: Date? = nil) {
        startedAt = startedAt ?? Self.itemDate(lifecycle["startedAtMs"]) ?? previous?.startedAt ?? (starting ? observedAt : nil)
        completedAt = completedAt ?? Self.itemDate(lifecycle["completedAtMs"]) ?? previous?.completedAt ?? (completing ? observedAt : nil)
        if role == "reasoning", text.isEmpty, let previous {
            summaryParts = previous.summaryParts
            updateSummary()
        }
        if previous?.readsSkill == true {
            readsSkill = true
            toolTitle = previous?.toolTitle ?? "skill_read"
            toolInput = previous?.toolInput ?? [:]
            detail = ""
        } else if detail.isEmpty, !readsSkill, let previous {
            detail = previous.detail
        }
        if label == "Changes", toolInput.isEmpty, let previous, !previous.toolInput.isEmpty {
            toolTitle = previous.toolTitle
            toolInput = previous.toolInput
            text = previous.text
        }
        if label == "Terminal", status != "declined", toolInput["codexActions"] == nil,
           let previous, previous.toolInput["codexActions"] != nil {
            toolTitle = previous.toolTitle
            toolInput.merge(previous.toolInput) { current, _ in current }
        }
        if toolTitle == "codex_image_generation", let previous {
            if text.isEmpty, !previous.text.isEmpty {
                text = previous.text
                toolInput["path"] = .string(previous.text)
            }
            if inlineImageBase64.isEmpty, !previous.inlineImageBase64.isEmpty {
                inlineImageBase64 = previous.inlineImageBase64
            }
            for key in ["prompt", "aspect_ratio"] where toolInput[key] == nil {
                if let value = previous.toolInput[key] { toolInput[key] = value }
            }
        }
        if role == "tool", status.isEmpty {
            status = completing ? "completed" : starting ? "inProgress" : previous?.status ?? ""
        }
    }

    mutating func appendToolDetail(_ delta: String, separate: Bool = false) {
        guard role == "tool", !readsSkill, !delta.isEmpty else { return }
        if separate && !detail.isEmpty { detail += "\n" }
        detail += delta
    }

    mutating func updateFileChanges(_ changes: [JSON]) {
        guard role == "tool", label == "Changes" else { return }
        let paths = changes.map { $0["path"].string }.filter { !$0.isEmpty }
        text = paths.joined(separator: "\n")
        detail = changes.map { $0["diff"].string }.filter { !$0.isEmpty }.joined(separator: "\n")
        toolTitle = changes.count == 1 && changes.first?["kind"]["type"].string == "add" ? "write_file" : "patch"
        toolInput = [:]
        if let first = paths.first { toolInput["path"] = .string(first) }
        if paths.count > 1 { toolInput["paths"] = .array(paths.map(JSON.string)) }
    }

    var transcriptItem: TranscriptItem {
        let kind: TranscriptItem.Kind
        switch role {
        case "user": kind = .user
        case "tool": kind = .tool
        case "reasoning": kind = .thought
        default: kind = .assistant
        }
        let toolStatus: String
        switch status {
        case "inProgress", "generating", "partial_image", "running": toolStatus = "in_progress"
        default: toolStatus = status
        }
        let body = kind == .tool ? "" : text
        let displayDetail = label == "Changes" && !detail.isEmpty ? "```diff\n" + detail + "\n```" : detail
        var content: [JSON] = displayDetail.isEmpty ? [] : [.object(["type": .string("text"), "text": .string(displayDetail)])]
        if toolTitle == "codex_image_generation", !inlineImageBase64.isEmpty,
           text.isEmpty || !FileManager.default.fileExists(atPath: text) {
            content.append(.object(["type": .string("image"), "data": .string(inlineImageBase64)]))
        }
        var result = TranscriptItem(id: "codex:" + id, kind: kind, text: body, title: toolTitle,
                                    status: toolStatus, input: toolInput.isEmpty ? .null : .object(toolInput), content: content)
        result.timestamp = startedAt
        if kind == .thought { result.thoughtEndedAt = completedAt }
        result.codePlan = planSteps
        return result
    }

    var hasVisibleText: Bool {
        role != "reasoning" || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct CodexPrompt: Identifiable, Equatable {
    private let event: JSON
    let id: String
    let thread: String
    let turn: String
    let kind: String
    let title: String
    let details: String
    let toolItemID: String
    let command: String
    let path: String
    let diff: String
    let context: String
    let choices: [CodexApprovalChoice]
    let questions: JSON
    let requestedAt: Date

    init?(event: JSON, entry: CodexEntry?, receivedAt: Date = .now) {
        self.event = event
        let params = event["params"]
        id = event["plaudeApprovalToken"].string
        thread = params["threadId"].string
        turn = params["turnId"].string
        guard !id.isEmpty, !thread.isEmpty else { return nil }
        kind = event["method"].string
        toolItemID = params["itemId"].string
        if case .number(let milliseconds) = params["startedAtMs"], milliseconds > 0, milliseconds.isFinite {
            requestedAt = Date(timeIntervalSince1970: milliseconds / 1000)
        } else {
            requestedAt = receivedAt
        }
        questions = params["questions"]
        let reason = params["reason"].string
        let inspectable: Bool
        switch kind {
        case "item/commandExecution/requestApproval":
            let terminalInput = params["kind"].string == "writeStdin"
            command = params["command"].string.nilIfEmpty ?? (terminalInput ? "" : entry?.text ?? "")
            path = params["cwd"].string
            diff = ""
            let host = params["networkApprovalContext"]["host"].string
            title = !host.isEmpty ? "Internet access" : terminalInput ? "Terminal input" : "Terminal"
            let permissions = Self.permissionDetails(params["additionalPermissions"])
            context = Self.lines([host, reason, permissions])
            inspectable = !command.isEmpty || !host.isEmpty || !permissions.isEmpty
        case "item/fileChange/requestApproval":
            title = "Edit files"
            command = ""
            path = entry?.text ?? ""
            diff = entry?.detail ?? ""
            let root = params["grantRoot"].string
            context = Self.lines([reason, root])
            inspectable = !path.isEmpty || !root.isEmpty
        case "item/permissions/requestApproval":
            let permissions = params["permissions"]
            title = permissions["network"]["enabled"] == .bool(true) && permissions["fileSystem"].isNull ? "Internet access" : "Permissions"
            command = ""
            path = params["cwd"].string
            diff = ""
            let scope = Self.permissionDetails(permissions)
            context = Self.lines([reason, scope])
            inspectable = !scope.isEmpty
        case "mcpServer/elicitation/request":
            title = params["serverName"].string.nilIfEmpty ?? "MCP"
            command = ""
            path = ""
            diff = ""
            context = Self.lines([params["title"].string, params["message"].string, params["description"].string])
            inspectable = !context.isEmpty
        case "item/tool/requestUserInput":
            title = "Codex"
            command = ""
            path = ""
            diff = ""
            context = ""
            inspectable = false
        default:
            return nil
        }
        details = Self.lines([command, path, context, diff])
        choices = CodexApprovalChoice.choices(method: kind, params: params).filter {
            inspectable || $0.kind == "deny" || $0.kind == "cancel"
        }
    }

    func updatingEntry(_ entry: CodexEntry) -> Self {
        Self(event: event, entry: entry, receivedAt: requestedAt) ?? self
    }

    func desktopWire(subagent: CodexSubagent?) -> JSON {
        let category: String
        switch kind {
        case "item/commandExecution/requestApproval": category = "command"
        case "item/fileChange/requestApproval": category = "patch"
        case "item/permissions/requestApproval": category = "permissions"
        case "mcpServer/elicitation/request": category = "mcp"
        default: category = "question"
        }
        var fields: [String: JSON] = ["id": .string(id), "kind": .string(category),
                                      "title": .string(DesktopTranscriptSupport.text(title, maxBytes: 512)), "options": .array(choiceRows)]
        let textFields = ["command": command, "path": path, "context": context, "diff": diff,
                          "subagent": subagent?.displayName ?? "", "toolItemID": toolItemID.isEmpty ? "" : "codex:" + toolItemID]
        for (key, value) in textFields where !value.isEmpty {
            fields[key] = .string(DesktopTranscriptSupport.text(value, maxBytes: key == "diff" ? 32_000 : 8_000))
        }
        return .object(fields)
    }

    private var choiceRows: [JSON] {
        choices.map { choice in
            var row: [String: JSON] = ["id": .string(choice.id), "label": .string(choice.label), "kind": .string(choice.kind)]
            if !choice.detail.isEmpty { row["detail"] = .string(DesktopTranscriptSupport.text(choice.detail, maxBytes: 4_000)) }
            return .object(row)
        }
    }

    private static func lines(_ values: [String]) -> String {
        values.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func permissionDetails(_ profile: JSON) -> String {
        var values: [String] = []
        if profile["network"]["enabled"] == .bool(true) { values.append("Internet access") }
        let fileSystem = profile["fileSystem"]
        for key in ["read", "write"] {
            for path in fileSystem[key].array.map(\.string) where !path.isEmpty {
                values.append("\(key.capitalized) \(path)")
            }
        }
        for entry in fileSystem["entries"].array {
            let path = entry["path"], access = entry["access"].string
            let target = path["path"].string.nilIfEmpty ?? path["pattern"].string.nilIfEmpty
                ?? path["value"]["path"].string.nilIfEmpty ?? path["value"]["kind"].string
            let suffix = path["value"]["subpath"].string
            if !target.isEmpty, !access.isEmpty {
                values.append("\(access.capitalized) \(suffix.isEmpty ? target : target + "/" + suffix)")
            }
        }
        return lines(values)
    }
}

struct CodexThreadViewState: Equatable {
    var row: CodexThreadRow
    var messages: [CodexEntry]
    var status: String
    var turnID: String?
    var reportedRunning = false
    var diff = ""
    var error: String?
    var subagents: [CodexSubagent] = []
    var running: Bool { turnID != nil || reportedRunning }

}

@MainActor final class CodexWorkspace: ObservableObject {
    private let server: CodexAppServer
    private var eventTask: Task<Void, Never>?
    private var eventFlushTask: Task<Void, Never>?
    private var pendingEvents: [JSON] = []
    private var changedThreadIDs = Set<String>()
    private var listRevision = UUID()
    private var activeSubscriptions = Set<String>()
    private var recentUpdates: [String: UInt64] = [:]
    private var lastRead: [String: ContinuousClock.Instant] = [:]
    private var activeChanges = Set<String>()
    private var respondingToRequests = Set<String>()
    private var startedTurns: [String: String] = [:]
    @Published private(set) var threads: [CodexThreadRow] = []
    @Published private(set) var states: [String: CodexThreadViewState] = [:]
    @Published private(set) var prompts: [String: CodexPrompt] = [:]
    @Published private(set) var nextCursor: String?
    @Published private(set) var models: JSON = .array([])
    @Published private(set) var error: String?
    @Published var selectedID: String?
    @Published var drafts: [String: String] = [:]
    @Published var images: [String: [URL]] = [:]
    var available: Bool { CodexAppServer.executableURL() != nil }

    init(server: CodexAppServer = CodexAppServer()) {
        self.server = server
    }

    private func observe() {
        guard eventTask == nil else { return }
        let events = server.events
        eventTask = Task { [weak self] in
            for await event in events {
                guard let self, !Task.isCancelled else { break }
                receive(event)
            }
        }
    }

    func shutdown() {
        eventTask?.cancel()
        eventTask = nil
        eventFlushTask?.cancel()
        eventFlushTask = nil
        pendingEvents.removeAll(keepingCapacity: false)
        changedThreadIDs.removeAll(keepingCapacity: false)
        Task { await server.shutdown() }
    }

    /// Returns the Codex threads whose provider state changed since the last
    /// AppStore projection. Keeping this boundary thread-scoped prevents a
    /// background thread's token stream from rebuilding the visible thread.
    func takeChangedThreadIDs() -> Set<String> {
        let ids = changedThreadIDs
        changedThreadIDs.removeAll(keepingCapacity: true)
        return ids
    }

    func list(cursor: String? = nil, archived: Bool = false) async throws -> ([CodexThreadRow], String?) {
        observe()
        let result = try await server.listThreads(cursor: cursor, archived: archived)
        return (result["data"].array.map(CodexThreadRow.init).filter { !$0.id.isEmpty && $0.parentID.isEmpty },
                result["nextCursor"].string.nilIfEmpty)
    }

    func refresh(more: Bool = false, archived: Bool = false) async {
        let revision = UUID()
        listRevision = revision
        do {
            let (rows, cursor) = try await list(cursor: more ? nextCursor : nil, archived: archived)
            guard revision == listRevision, !Task.isCancelled else { return }
            let ids = Set(threads.map(\.id))
            threads = more ? threads + rows.filter { !ids.contains($0.id) } : rows
            nextCursor = cursor
            error = nil
        } catch { if revision == listRevision && !Task.isCancelled { self.error = error.localizedDescription } }
    }

    func modelCatalog() async throws -> JSON {
        observe()
        let result = try await server.listModels()
        let mapped = JSON.array(result["data"].array.compactMap { entry in
            let id = entry["id"].string
            guard !id.isEmpty, entry["hidden"] != .bool(true) else { return nil }
            let efforts = entry["supportedReasoningEfforts"].array.map { $0["reasoningEffort"].string }.filter { !$0.isEmpty }
            return .object(["id": .string(id), "title": .string(entry["displayName"].string.nilIfEmpty ?? id),
                            "description": .string(entry["description"].string),
                            "efforts": .array(efforts.map(JSON.string)),
                            "defaultEffort": .string(entry["defaultReasoningEffort"].string)])
        })
        models = mapped
        return mapped
    }

    func load(_ id: String, liveRead: Bool = false,
              authorize: ((CodexThreadRow) throws -> Void)? = nil) async throws -> CodexThreadViewState {
        observe()
        let now = ContinuousClock.now
        if !liveRead, let state = states[id],
           startedTurns[id] != nil || lastRead[id].map({ $0.duration(to: now) < .seconds(15) }) == true {
            try authorize?(state.row)
            return state
        }
        let version = recentUpdates[id] ?? 0
        let thread = try await server.readThread(id: id)["thread"]
        guard thread["id"].string == id else { throw RPCError("Codex returned a different thread.") }
        let row = CodexThreadRow(thread)
        try authorize?(row)
        lastRead[id] = now
        if let current = states[id], version != (recentUpdates[id] ?? 0) { return current }
        let turns = thread["turns"].array
        let active = turns.last { $0["status"].string == "inProgress" }?["id"].string.nilIfEmpty
        let owned = startedTurns[id] == active ? active : nil
        let persisted = turns.flatMap { $0["items"].array.compactMap(CodexEntry.init(item:)) }
        let status = thread["status"]["type"].string
        let was = states[id]
        var stableMessages = persisted
        if let was, let active, was.turnID == active {
            var byID = Dictionary(was.messages.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
            stableMessages = persisted.map { persistedRow in
                var row = persistedRow
                guard let streamed = byID.removeValue(forKey: row.id) else { return row }
                if row.role != "tool", streamed.text.utf8.count > row.text.utf8.count { row = streamed }
                row.reconcile(previous: streamed)
                return row
            }
            stableMessages += was.messages.filter { byID[$0.id] != nil }
        }
        let items = turns.flatMap { $0["items"].array }
        let children = items.reduce(into: was?.subagents ?? []) { children, item in
            Self.projectSubagents(item, into: &children, parent: id)
        }
        let state = CodexThreadViewState(row: row, messages: stableMessages, status: status,
                                         turnID: owned ?? (status == "active" ? active : nil),
                                         reportedRunning: status == "active" || active != nil || activeChanges.contains(id),
                                         diff: was?.diff ?? "", error: turns.last?["error"]["message"].string.nilIfEmpty ?? was?.error,
                                         subagents: children)
        if state != was { states[id] = state }
        if status == "active", await server.usesSharedServer, !activeSubscriptions.contains(id) {
            try authorize?(row)
            activeSubscriptions.insert(id)
            do { _ = try await server.resumeThread(id: id) }
            catch { activeSubscriptions.remove(id) }
            try authorize?(row)
        }
        return states[id] ?? state
    }

    func loadSubagent(_ id: String, of parent: CodexThreadViewState,
                      authorize: (() throws -> Void)? = nil) async throws -> CodexThreadViewState {
        guard id != parent.row.id,
              parent.subagents.contains(where: { $0.id == id }) else { throw RPCError("This subagent does not belong to the selected Codex session.") }
        let record = try await server.readSubagent(parentThreadID: parent.row.id, id: id)["thread"]
        try authorize?()
        let row = CodexThreadRow(record)
        let turns = record["turns"].array
        let items = turns.flatMap { $0["items"].array }
        let children = items.reduce(into: [CodexSubagent]()) { children, item in
            Self.projectSubagents(item, into: &children, parent: id)
        }
        let status = record["status"]["type"].string
        let turn = status == "active" && turns.last?["status"].string == "inProgress" ? turns.last?["id"].string.nilIfEmpty : nil
        let child = CodexThreadViewState(row: row, messages: items.compactMap(CodexEntry.init(item:)).filter(\.hasVisibleText), status: status,
                                         turnID: turn, reportedRunning: status == "active" || turns.last?["status"].string == "inProgress",
                                         error: turns.last?["error"]["message"].string.nilIfEmpty, subagents: children)
        if let index = states[parent.row.id]?.subagents.firstIndex(where: { $0.id == id }) {
            let name = row.agentName.isEmpty ? row.title : row.agentName
            if name != "Codex" { states[parent.row.id]?.subagents[index].title = name }
            if !row.agentRole.isEmpty { states[parent.row.id]?.subagents[index].role = row.agentRole }
        }
        return child
    }

    func loadSubagentLabels(for parentID: String) async throws {
        guard states[parentID]?.subagents.isEmpty == false else { return }
        let records = try await server.listSubagents(parentThreadID: parentID)
        guard var current = states[parentID] else { return }
        for record in records {
            let row = CodexThreadRow(record)
            guard let index = current.subagents.firstIndex(where: { $0.id == row.id }) else { continue }
            if !row.agentName.isEmpty { current.subagents[index].title = row.agentName }
            if !row.agentRole.isEmpty { current.subagents[index].role = row.agentRole }
            if !row.model.isEmpty { current.subagents[index].model = row.model }
        }
        if current != states[parentID] { states[parentID] = current }
    }

    func stopSubagent(_ id: String, of parent: CodexThreadViewState, turn: String,
                      authorize: (() throws -> Void)? = nil) async throws {
        guard !turn.isEmpty, parent.subagents.contains(where: { $0.id == id }) else {
            throw RPCError("This subagent does not belong to the selected Codex session.")
        }
        let active = try await server.readSubagent(parentThreadID: parent.row.id, id: id, observe: true)["thread"]
        try authorize?()
        guard active["status"]["type"].string == "active", active["turns"].array.last?["id"].string == turn,
              active["turns"].array.last?["status"].string == "inProgress" else {
            throw RPCError("This Codex subagent turn is no longer active.")
        }
        _ = try await server.interruptTurn(threadID: id, turnID: turn)
    }

    func select(_ id: String) async {
        selectedID = id
        do { _ = try await load(id); if selectedID == id { error = nil } }
        catch { if selectedID == id { self.error = error.localizedDescription } }
    }

    func start(cwd: String, text: String, model: String?, effort: String? = nil,
               approvalPolicy: String? = nil, approvalsReviewer: CodexApprovalsReviewer? = nil,
               sandbox: String? = nil, images: [URL] = [],
               authorize: (() throws -> Void)? = nil) async throws -> String {
        observe()
        let thread = try await server.startThread(cwd: cwd, model: model,
                                                  approvalPolicy: approvalPolicy,
                                                  approvalsReviewer: approvalsReviewer, sandbox: sandbox)["thread"]
        let row = CodexThreadRow(thread)
        states[row.id] = .init(row: row, messages: [], status: "idle")
        lastRead[row.id] = .now
        threads.removeAll { $0.id == row.id }
        threads.insert(row, at: 0)
        do {
            try authorize?()
            try await send(row.id, text: text, model: model, effort: effort,
                           approvalPolicy: approvalPolicy, approvalsReviewer: approvalsReviewer,
                           sandbox: sandbox, images: images)
        }
        catch {
            states[row.id]?.error = error.localizedDescription
            drafts[row.id] = text
            throw error
        }
        return row.id
    }

    func send(_ id: String, text: String, model: String? = nil, effort: String? = nil,
              approvalPolicy: String? = nil, approvalsReviewer: CodexApprovalsReviewer? = nil,
              sandbox: String? = nil, images: [URL] = []) async throws {
        observe()
        guard activeChanges.insert(id).inserted else { throw RPCError("A Codex operation is already in progress.") }
        defer { activeChanges.remove(id) }
        states[id]?.error = nil
        states[id]?.reportedRunning = true
        do {
            let revision = recentUpdates[id] ?? 0
            let result = try await server.startTurn(threadID: id, text: text, model: model, effort: effort,
                                                    approvalPolicy: approvalPolicy, approvalsReviewer: approvalsReviewer,
                                                    sandbox: sandbox, localImages: images)
            let turn = result["turn"]
            if turn["status"].string == "inProgress", revision == recentUpdates[id] ?? 0 {
                startedTurns[id] = turn["id"].string
                states[id]?.turnID = turn["id"].string
                states[id]?.reportedRunning = true
                for item in turn["items"].array { put(item, in: id) }
            }
        } catch {
            if states[id]?.turnID == nil { states[id]?.reportedRunning = false }
            throw error
        }
    }

    func stop(_ id: String, turn: String) async throws {
        observe()
        guard !turn.isEmpty else { throw RPCError("No active Codex turn is selected.") }
        _ = try await server.interruptTurn(threadID: id, turnID: turn)
    }

    func release(_ id: String) async throws {
        _ = try await server.releaseThread(id: id)
        activeSubscriptions.remove(id)
        markRequestChanged(thread: id)
        prompts = prompts.filter { $0.value.thread != id }
    }

    func rename(_ id: String, title: String) async throws {
        _ = try await server.renameThread(id: id, name: title)
    }

    func archive(_ id: String, restore: Bool = false) async throws {
        guard activeChanges.insert(id).inserted else { throw RPCError("A Codex operation is already in progress.") }
        defer { activeChanges.remove(id) }
        if restore { _ = try await server.unarchiveThread(id: id) }
        else { _ = try await server.archiveThread(id: id) }
        if selectedID == id { selectedID = nil }
        threads.removeAll { $0.id == id }
        states.removeValue(forKey: id)
        lastRead.removeValue(forKey: id)
    }

    private func attachRequest(_ request: CodexPrompt, parent: String) async throws {
        guard request.thread != parent else { return }
        guard states[parent]?.subagents.contains(where: { $0.id == request.thread }) == true else {
            throw RPCError("This Codex request does not belong to the selected session.")
        }
        _ = try await server.readSubagent(parentThreadID: parent, id: request.thread, observe: true)
        guard prompts[request.id] == request else { throw RPCError("The Codex request has expired.") }
    }

    func decide(_ thread: String, token: String, decision: String, authorize: (() throws -> Void)? = nil) async throws {
        guard let request = prompts[token], request.choices.contains(where: { $0.id == decision }) else {
            throw RPCError("The Codex approval is no longer pending.")
        }
        guard respondingToRequests.insert(token).inserted else { throw RPCError("This Codex approval is already being answered.") }
        defer { respondingToRequests.remove(token) }
        try await attachRequest(request, parent: thread)
        try authorize?()
        try await server.respondToApproval(id: .string(token), decision: decision)
        markRequestChanged(thread: request.thread)
        prompts.removeValue(forKey: token)
    }

    func answer(_ thread: String, token: String, answers: [String: [String]],
                authorize: (() throws -> Void)? = nil) async throws {
        guard let request = prompts[token], request.kind == "item/tool/requestUserInput" else {
            throw RPCError("The Codex question is no longer pending.")
        }
        try await attachRequest(request, parent: thread)
        try authorize?()
        try await server.answerQuestion(id: .string(token), answers: answers)
        markRequestChanged(thread: request.thread)
        prompts.removeValue(forKey: token)
    }

    func pending(for thread: CodexThreadViewState) -> [CodexPrompt] {
        let ids = Set(thread.subagents.map(\.id) + [thread.row.id])
        return prompts.values.filter { ids.contains($0.thread) }.sorted {
            $0.requestedAt == $1.requestedAt ? $0.id < $1.id : $0.requestedAt < $1.requestedAt
        }
    }

    func approvalRequests(for threadID: String) -> [JSON] {
        guard let thread = states[threadID] else { return [] }
        return pending(for: thread).filter { $0.kind != "item/tool/requestUserInput" }.map { request in
            request.desktopWire(subagent: thread.subagents.first { $0.id == request.thread })
        }
    }

    func questionRequests(for threadID: String) -> [CodexPrompt] {
        guard let thread = states[threadID] else { return [] }
        return pending(for: thread).filter { $0.kind == "item/tool/requestUserInput" }
    }

    private func markRequestChanged(thread: String) {
        changedThreadIDs.insert(thread)
        for (id, parent) in states where parent.subagents.contains(where: { $0.id == thread }) {
            changedThreadIDs.insert(id)
        }
    }

    private func refreshApprovalEntry(_ entry: CodexEntry, thread: String) {
        for request in Array(prompts.values) where request.thread == thread && request.toolItemID == entry.id {
            let updated = request.updatingEntry(entry)
            if updated != request {
                markRequestChanged(thread: thread)
                prompts[request.id] = updated
            }
        }
    }

    private func receive(_ event: JSON) {
        pendingEvents.append(event)
        guard shouldFlushImmediately(event) else {
            guard eventFlushTask == nil else { return }
            let method = event["method"].string
            let delay: Duration = method == "item/plan/delta" ? .milliseconds(400) : .milliseconds(50)
            eventFlushTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: delay) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                self.eventFlushTask = nil
                self.flushPendingEvents()
            }
            return
        }
        eventFlushTask?.cancel()
        eventFlushTask = nil
        flushPendingEvents()
    }

    private func shouldFlushImmediately(_ event: JSON) -> Bool {
        switch event["method"].string {
        case "plaude/disconnected", "thread/started", "thread/closed",
             "turn/started", "turn/completed", "item/started", "item/completed",
             "serverRequest/resolved", "item/commandExecution/requestApproval",
             "item/fileChange/requestApproval", "item/permissions/requestApproval",
             "item/tool/requestUserInput", "mcpServer/elicitation/request", "error":
            return true
        default:
            return false
        }
    }

    private func flushPendingEvents() {
        guard !pendingEvents.isEmpty else { return }
        let events = pendingEvents
        pendingEvents.removeAll(keepingCapacity: true)
        for event in events { apply(event) }
    }

    private func apply(_ event: JSON) {
        let method = event["method"].string
        let params = event["params"]
        if method == "plaude/disconnected" {
            for id in Array(states.keys) {
                changedThreadIDs.insert(id)
                states[id]?.turnID = nil
                states[id]?.reportedRunning = false
                states[id]?.error = params["message"].string
            }
            prompts.removeAll()
            startedTurns.removeAll()
            activeSubscriptions.removeAll()
            lastRead.removeAll()
            return
        }
        if method == "thread/started" {
            let row = CodexThreadRow(params["thread"])
            if !row.id.isEmpty { changedThreadIDs.insert(row.id) }
            if !row.parentID.isEmpty { changedThreadIDs.insert(row.parentID) }
            if !row.parentID.isEmpty, var parent = states[row.parentID] {
                var child = parent.subagents.first { $0.id == row.id } ?? CodexSubagent(id: row.id)
                child.title = row.agentName.isEmpty ? row.title : row.agentName
                child.role = row.agentRole
                child.model = row.model
                Self.update(child, in: &parent.subagents)
                states[row.parentID] = parent
            }
        }
        let id = params["threadId"].string
        if !id.isEmpty { changedThreadIDs.insert(id) }
        let entry = states[id]?.messages.first { $0.id == params["itemId"].string }
        if let prompt = CodexPrompt(event: event, entry: entry) {
            markRequestChanged(thread: prompt.thread)
            prompts[prompt.id] = prompt
        }
        if method == "serverRequest/resolved" {
            let token = event["plaudeApprovalToken"].string
            if let prompt = prompts[token] {
                markRequestChanged(thread: prompt.thread)
                prompts.removeValue(forKey: token)
            }
        }
        if method == "turn/completed" {
            let completed = params["turn"]["id"].string
            if prompts.values.contains(where: { $0.thread == id && $0.turn == completed }) { markRequestChanged(thread: id) }
            prompts = prompts.filter { $0.value.thread != id || $0.value.turn != completed }
        }
        if method == "turn/started" {
            let current = params["turn"]["id"].string
            if prompts.values.contains(where: { $0.thread == id && !$0.turn.isEmpty && $0.turn != current }) {
                markRequestChanged(thread: id)
                prompts = prompts.filter { $0.value.thread != id || $0.value.turn.isEmpty || $0.value.turn == current }
            }
        }
        if method == "thread/closed" {
            lastRead.removeValue(forKey: id)
            activeSubscriptions.remove(id)
            startedTurns.removeValue(forKey: id)
            if prompts.values.contains(where: { $0.thread == id }) { markRequestChanged(thread: id) }
            prompts = prompts.filter { $0.value.thread != id }
        }
        guard states[id] != nil else { return }
        switch method {
        case "turn/started":
            let turn = params["turn"]
            startedTurns[id] = turn["id"].string
            states[id]?.turnID = turn["id"].string
            states[id]?.reportedRunning = true
            states[id]?.diff = ""
            for item in turn["items"].array { put(item, in: id) }
        case "turn/completed":
            let turn = params["turn"]
            for item in turn["items"].array { put(item, in: id, completing: true) }
            guard states[id]?.turnID == nil || states[id]?.turnID == turn["id"].string else { return }
            states[id]?.status = turn["status"].string
            states[id]?.turnID = nil
            states[id]?.reportedRunning = false
            states[id]?.error = turn["error"]["message"].string.nilIfEmpty
            startedTurns.removeValue(forKey: id)
        case "item/started", "item/completed":
            put(params["item"], in: id, lifecycle: params, starting: method == "item/started", completing: method == "item/completed")
        case "item/reasoning/summaryTextDelta":
            let key = params["itemId"].string
            guard !key.isEmpty, !params["delta"].string.isEmpty,
                  states[id]?.turnID == nil || states[id]?.turnID == params["turnId"].string else { return }
            if let index = states[id]?.messages.firstIndex(where: { $0.id == key }) {
                states[id]?.messages[index].appendSummary(params, observedAt: .now)
            } else {
                var row = CodexEntry(id: key, role: "reasoning", text: "")
                row.appendSummary(params, observedAt: .now)
                if !row.text.isEmpty { states[id]?.messages.append(row) }
            }
        case "item/agentMessage/delta", "item/plan/delta":
            let key = params["itemId"].string
            guard !key.isEmpty else { return }
            if let index = states[id]?.messages.firstIndex(where: { $0.id == key }) {
                states[id]?.messages[index].text += params["delta"].string
            } else {
                states[id]?.messages.append(.init(id: key, role: method == "item/plan/delta" ? "plan" : "assistant",
                                                   text: params["delta"].string))
            }
        case "item/commandExecution/outputDelta", "item/fileChange/outputDelta":
            if let index = states[id]?.messages.firstIndex(where: { $0.id == params["itemId"].string }) {
                states[id]?.messages[index].appendToolDetail(params["delta"].string)
            }
        case "item/fileChange/patchUpdated":
            if let index = states[id]?.messages.firstIndex(where: { $0.id == params["itemId"].string }) {
                states[id]?.messages[index].updateFileChanges(params["changes"].array)
                if let entry = states[id]?.messages[index] { refreshApprovalEntry(entry, thread: id) }
            }
        case "item/mcpToolCall/progress":
            if let index = states[id]?.messages.firstIndex(where: { $0.id == params["itemId"].string }) {
                states[id]?.messages[index].appendToolDetail(params["message"].string, separate: true)
            }
        case "turn/plan/updated":
            let turn = params["turnId"].string
            guard !turn.isEmpty, states[id]?.turnID == nil || states[id]?.turnID == turn else { return }
            let steps: [JSON] = params["plan"].array.compactMap { step in
                guard let content = step["step"].string.nilIfEmpty else { return nil }
                let status = step["status"].string
                return .object(["content": .string(content), "status": .string(status == "inProgress" ? "in_progress" : status)])
            }
            let messageID = "turn-plan:" + turn
            let index = states[id]?.messages.firstIndex(where: { $0.id == messageID })
            if steps.isEmpty {
                if let index { states[id]?.messages.remove(at: index) }
            } else if let index {
                states[id]?.messages[index].planSteps = steps
            } else {
                var row = CodexEntry(id: messageID, role: "tool", text: "")
                row.status = "completed"
                row.planSteps = steps
                states[id]?.messages.append(row)
            }
        case "turn/diff/updated":
            states[id]?.diff = params["diff"].string
        case "error":
            if params["willRetry"] != .bool(true) {
                states[id]?.error = params["error"]["message"].string.nilIfEmpty
            }
        default:
            return
        }
        recentUpdates[id, default: 0] &+= 1
    }

    private static func update(_ child: CodexSubagent, in children: inout [CodexSubagent]) {
        guard UUID(uuidString: child.id) != nil else { return }
        if let index = children.firstIndex(where: { $0.id == child.id }) { children[index] = child }
        else { children.append(child) }
    }

    private static func projectSubagents(_ item: JSON, into children: inout [CodexSubagent], parent: String) {
        switch item["type"].string {
        case "collabAgentToolCall":
            let sender = item["senderThreadId"].string
            guard sender.isEmpty || sender == parent else { return }
            let states = item["agentsStates"]
            let model = item["model"].string
            for id in item["receiverThreadIds"].array.map(\.string) where id != parent {
                let known = children.first { $0.id == id }
                guard known != nil || item["tool"].string == "spawnAgent" else { continue }
                var child = known ?? CodexSubagent(id: id)
                if !model.isEmpty { child.model = model }
                if !states[id]["status"].string.isEmpty { child.status = states[id]["status"].string }
                let text = states[id]["message"].string
                if !text.isEmpty { child.text = text }
                update(child, in: &children)
            }
        case "subAgentActivity":
            let id = item["agentThreadId"].string
            guard id != parent else { return }
            let known = children.first { $0.id == id }
            guard known != nil || item["kind"].string == "started" else { return }
            var child = known ?? CodexSubagent(id: id)
            if child.title.isEmpty, !item["agentPath"].string.isEmpty { child.title = item["agentPath"].string }
            if !item["model"].string.isEmpty { child.model = item["model"].string }
            switch item["kind"].string {
            case "started": child.status = "running"
            case "interrupted": child.status = "interrupted"
            case "completed": child.status = "completed"
            default: break
            }
            update(child, in: &children)
        default: break
        }
    }

    private func put(_ item: JSON, in id: String, lifecycle: JSON = .null, starting: Bool = false, completing: Bool = false) {
        if var children = states[id]?.subagents {
            Self.projectSubagents(item, into: &children, parent: id)
            if children != states[id]?.subagents { states[id]?.subagents = children }
        }
        guard var row = CodexEntry(item: item) else { return }
        let index = states[id]?.messages.firstIndex(where: { $0.id == row.id })
        let previous = index.flatMap { states[id]?.messages[$0] }
        row.reconcile(previous: previous, lifecycle: lifecycle, starting: starting, completing: completing, observedAt: .now)
        if let index {
            states[id]?.messages[index] = row
        } else {
            states[id]?.messages.append(row)
        }
        refreshApprovalEntry(row, thread: id)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

import Foundation

public enum BotOperationalOrigin: String, Codable {
    case groupCreate = "group_create"
    case voiceWork = "voice_work"
    case collaboration

    public init?(roomEvent: JSON) {
        guard roomEvent["kind"].string == "message.user" else { return nil }
        self.init(rawValue: roomEvent["botOperationalOrigin"].string)
    }
}

public struct TranscriptItem: Identifiable, Equatable, Codable {
    public enum Kind: String, Codable { case user, assistant, thought, tool, notice }
    public var id: String
    public var kind: Kind
    public var text: String
    public var title: String
    public var status: String
    public var input: JSON
    public var content: [JSON]
    public var botToolReceipt: JSON?
    public var botIncomingDelivery: JSON?
    public var botOperationalOrigin: BotOperationalOrigin?
    public var antigravityTool: AntigravityToolPresentation?
    public var codePlan: [JSON]?
    public var timestamp: Date?
    public var thoughtEndedAt: Date?
    public init(id: String = UUID().uuidString, kind: Kind, text: String = "", title: String = "", status: String = "", input: JSON = .null, content: [JSON] = []) {
        self.id = id; self.kind = kind; self.text = text; self.title = title
        self.status = status; self.input = input; self.content = content
    }
}

public struct Transcript {
    public var items: [TranscriptItem] = []
    public private(set) var plan: [JSON] = []
    public private(set) var usedTokens = 0
    public private(set) var contextSize = 0
    private var boundary = true
    private var activeMessageKey = ""
    public init() {}
    public mutating func clearContextUsage() { usedTokens = 0; contextSize = 0 }
    public mutating func user(_ text: String, content: [JSON] = [], interjection: Bool = false) {
        finishThought(at: .now)
        var item = TranscriptItem(kind: .user, text: text, content: content); item.timestamp = .now
        if interjection {
            item.input = .object(["interjection": .bool(true)])
        } else if let label = CompanionDialogue.eventLabel(text) {
            item.kind = .notice; item.text = label; item.input = .object(["companionEvent": .bool(true)])
        }
        items.append(item); boundary = true
    }
    public mutating func endTurn(at date: Date = .now) { finishThought(at: date); boundary = true }
    public mutating func notice(_ text: String) { finishThought(at: .now); items.append(.init(kind: .notice, text: text)); boundary = true }

    private mutating func finishThought(at date: Date?) {
        guard let date, let last = items.indices.last, items[last].kind == .thought,
              let start = items[last].timestamp, items[last].thoughtEndedAt == nil, date >= start else { return }
        items[last].thoughtEndedAt = date
    }

    // Only live delivery supplies an observed time. Replayed history has no
    // reliable thought duration and must never acquire one from replay speed.
    public mutating func apply(_ update: JSON, observedAt: Date? = nil) {
        let failure=update["_meta"]["plaude"]["turnFailure"]
        if !failure.isNull {
            let admission=update["_meta"]["plaude"]["admissionID"].string
            if !admission.isEmpty,items.contains(where: { $0.input["admissionID"].string == admission && !$0.input["turnFailure"].isNull }) { return }
            finishThought(at:observedAt)
            items.append(.init(kind:.notice,text:TurnFailure(failure).message,input:.object(["turnFailure":failure,"admissionID":.string(admission)])))
            boundary=true;return
        }
        switch update["sessionUpdate"].string {
        case "user_message_chunk", "agent_message_chunk", "agent_thought_chunk":
            let type = update["sessionUpdate"].string
            let kind: TranscriptItem.Kind = type == "user_message_chunk" ? .user : type == "agent_thought_chunk" ? .thought : .assistant
            let content = update["content"]
            let origin = kind == .user ? BotOperationalOrigin(rawValue: update["_meta"]["plaude"]["botOperationalOrigin"].string) : nil
            if kind == .user && content["type"].string != "text" {
                finishThought(at: observedAt)
                if items.last?.kind == .user, origin == nil || items.last?.botOperationalOrigin == origin {
                    items[items.count - 1].content.append(content)
                } else {
                    var item = TranscriptItem(kind: .user, content: [content])
                    item.botOperationalOrigin = origin
                    items.append(item)
                }
                boundary = false; return
            }
            let text: String
            if content["type"].string == "text" { text = content["text"].string }
            else if content["type"].string == "image" { text = "[Image]" }
            else if content["type"].string == "resource_link" { text = content["uri"].string }
            else { text = content.pretty }
            let wireID = update["messageId"].string
            if update["replace"] == .bool(true), kind != .user, !wireID.isEmpty,
               let index = items.lastIndex(where: { $0.kind == kind && $0.id == "\(kind.rawValue):\(wireID)" }) {
                items[index].text = text
                return
            }
            let delivery = update["_meta"]["plaude"]["botIncomingDelivery"]
            let incomingID = delivery["deliveryID"].string
            if kind == .user, UUID(uuidString: wireID) != nil, (32...64).contains(incomingID.utf8.count),
               incomingID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) {
                let id = "user:bot:" + incomingID
                guard !items.contains(where: { $0.id == id && $0.botIncomingDelivery == delivery }) else { return }
                finishThought(at: observedAt)
                var item = TranscriptItem(id: id, kind: .user, text: text)
                item.botIncomingDelivery = delivery
                item.timestamp = observedAt; items.append(item)
                activeMessageKey = id; boundary = false
                return
            }
            let interjection = kind == .user && update["_meta"]["plaude"]["interjection"] == .bool(true)
            if kind == .user, origin == nil, !interjection, let label = CompanionDialogue.eventLabel(text) {
                var event = TranscriptItem(kind: .notice, text: label, input: .object(["companionEvent": .bool(true)]))
                event.timestamp = observedAt; items.append(event); boundary = true; return
            }
            // Thoughts and prose may share a wire message ID; keep distinct render identities.
            let id = wireID.isEmpty ? "" : "\(kind.rawValue):\(wireID)"
            if let origin, UUID(uuidString: wireID) != nil,
               items.contains(where: { $0.id == id && $0.botOperationalOrigin == origin }) { return }
            // A provider may reuse its message ID across thought/tool/prose segments.
            // Only the contiguous stream can append; an old node must never grow retroactively.
            if !boundary, kind != .user, items.last?.kind == kind, id.isEmpty || id == activeMessageKey {
                items[items.count - 1].text += text
            } else {
                finishThought(at: observedAt)
                let unique = id.isEmpty ? UUID().uuidString : items.contains(where: { $0.id == id }) ? id + ":" + UUID().uuidString : id
                var item = TranscriptItem(id: unique, kind: kind, text: text)
                item.botOperationalOrigin = origin
                if interjection { item.input = .object(["interjection": .bool(true)]) }
                item.timestamp = observedAt; items.append(item)
            }
            activeMessageKey = id
            boundary = false
        case "tool_call", "tool_call_update":
            let id = update["toolCallId"].string
            guard !id.isEmpty else { return }
            let index: Int
            if let existing = items.firstIndex(where: { $0.id == id && $0.kind == .tool }) { index = existing }
            else {
                // Permission bridge completion updates may have no corresponding tool start.
                // They belong to the approval UI, not an invented unnamed transcript tool.
                if update["sessionUpdate"].string == "tool_call_update", update["title"].isNull, update["rawInput"].isNull, update["content"].isNull { return }
                finishThought(at: observedAt)
                var item = TranscriptItem(id: id, kind: .tool); item.timestamp = observedAt
                items.append(item); index = items.count - 1
            }
            if !update["title"].isNull { items[index].title = update["title"].string }
            if !update["status"].isNull { items[index].status = update["status"].string }
            else if update["sessionUpdate"].string == "tool_call", items[index].status.isEmpty { items[index].status = "pending" }
            if !update["rawInput"].isNull { items[index].input = update["rawInput"] }
            // Pi deliberately omits rawInput for polished tools. Preserve its real
            // structured start content and ACP locations before completion replaces content.
            if update["sessionUpdate"].string == "tool_call", items[index].input.isNull {
                for block in update["content"].array {
                    let content = block["type"].string == "content" ? block["content"] : block
                    guard content["type"].string == "text" else { continue }
                    let text = content["text"].string
                    if text.first(where: { !$0.isWhitespace }) == "{",
                       let data = text.data(using: .utf8), let value = try? JSONDecoder().decode(JSON.self, from: data), case .object = value {
                        items[index].input = value; break
                    }
                    // These polished ACP start blocks contain the actual user-visible
                    // command or source. Completion replaces the block with output.
                    if items[index].toolName == "terminal", text.hasPrefix("$ "), text.utf8.count > 2 {
                        items[index].input = .object(["command": .string(String(text.dropFirst(2)))])
                        break
                    }
                    let pythonPrefix = "Running Python helper script:\n\n```python\n"
                    let pythonSuffix = "\n```"
                    if items[index].toolName == "execute_code", text.hasPrefix(pythonPrefix), text.hasSuffix(pythonSuffix) {
                        items[index].input = .object(["code": .string(String(text.dropFirst(pythonPrefix.count).dropLast(pythonSuffix.count)))])
                        break
                    }
                }
            }
            if let path = update["locations"].array.first?["path"].string, !path.isEmpty, items[index].toolFilePath.isEmpty {
                var fields: [String: JSON] = [:]
                if case .object(let input) = items[index].input { fields = input }
                fields["path"] = .string(path); items[index].input = .object(fields)
            }
            if !update["content"].isNull { items[index].content = update["content"].array }
            let receipt = update["_meta"]["plaude"]["botToolReceipt"]
            if case .object = receipt { items[index].botToolReceipt = receipt }
            boundary = true
        case "plan": plan = update["entries"].array
        case "usage_update":
            usedTokens = update["used"].integer ?? usedTokens
            contextSize = update["size"].integer ?? contextSize
        default: break
        }
    }
}

public struct ConversationTurn: Identifiable, Equatable {
    public var id: String
    public var user: TranscriptItem?
    public var items: [TranscriptItem]
    public var segments: [TurnSegment] {
        var result: [TurnSegment] = []
        for item in items {
            let kind: TurnSegment.Kind = item.isQuestion ? .question : item.kind == .thought || item.kind == .tool ? .activity : .response
            if result.last?.kind == kind { result[result.count - 1].items.append(item) }
            else { result.append(.init(id: item.id, kind: kind, items: [item])) }
        }
        return result
    }
    public var activity: [TranscriptItem] {
        guard let end = items.lastIndex(where: { $0.kind == .thought || $0.kind == .tool }) else { return [] }
        return Array(items[...end])
    }
    public var answer: [TranscriptItem] {
        guard let end = items.lastIndex(where: { $0.kind == .thought || $0.kind == .tool }) else { return items }
        return Array(items.dropFirst(end + 1))
    }
    public static func group(_ items: [TranscriptItem]) -> [ConversationTurn] {
        var turns: [ConversationTurn] = []
        for item in items {
            if item.isDialogueBoundary {
                turns.append(.init(id: item.id, user: item.kind == .user ? item : nil, items: item.kind == .user ? [] : [item]))
            }
            else {
                if turns.isEmpty { turns.append(.init(id: item.id, user: nil, items: [])) }
                turns[turns.count - 1].items.append(item)
            }
        }
        return turns
    }
}

public struct TurnSegment: Identifiable, Equatable {
    public enum Kind: Equatable { case activity, response, question }
    public var id: String
    public var kind: Kind
    public var items: [TranscriptItem]
}

public extension TranscriptItem {
    var isDialogueBoundary: Bool { kind == .user || kind == .notice && input["companionEvent"] == .bool(true) }
    var toolName: String {
        let name = String(title.split(separator: ":", maxSplits: 1).first ?? "").trimmingCharacters(in: .whitespaces)
        return ["read": "read_file", "write": "write_file", "edit": "patch", "bash": "terminal", "grep": "search_files", "find": "search_files", "ls": "list_directory", "clawd_start_task": "start_background_task", "clawd_end_call": "end_voice_call", "clawd_control_music": "pi_music", "clawd_control_computer":"computer_use", "clawd_control_browser":"ego_browser", "clawd_control_desktop":"agent_desktop"][name] ?? name
    }
    var isSkill: Bool {
        toolName.hasPrefix("skill") || (toolName == "read_file" && (input["path"].string + input["file_path"].string).contains("SKILL.md"))
    }
    var friendlyToolName: String {
        if isSkill { return toolName == "skills_list" ? "Browse skills" : "Read skill" }
        if toolName == "computer_use" || toolName == "agent_desktop" { return "操作电脑" }
        if toolName == "ego_browser" { return "操作网页" }
        let labels = ["read_file": "Read file", "write_file": "Create file", "patch": "Edit file", "terminal": "Run command", "process": "Run process", "execute_code": "Run code", "search_files": "Search files", "web_search": "Search the web", "web_extract": "Read webpage", "browser_navigate": "Open webpage", "todo": "Update plan", "todo_list": "Update plan", "memory": "Update memory", "delegate_task": "Delegate task"]
        return labels[toolName] ?? (toolName.isEmpty ? "Tool" : toolName.replacingOccurrences(of: "_", with: " ").capitalized)
    }
    var toolSubject: String {
        if toolName == "agent_desktop" {
            let values=input["arguments"].array
            if let index=values.firstIndex(of:.string("--app")),values.indices.contains(index+1) { return String(values[index+1].string.prefix(100)) }
            return ""
        }
        if isSkill {
            for key in ["name", "skill_name", "skill", "path", "file_path"] where !input[key].string.isEmpty {
                let value = input[key].string
                return value.hasSuffix("SKILL.md") ? URL(fileURLWithPath: value).deletingLastPathComponent().lastPathComponent : value
            }
        }
        for key in ["path", "file_path", "filePath"] where !input[key].string.isEmpty { return URL(fileURLWithPath: input[key].string).lastPathComponent }
        for key in ["command", "query", "url", "code", "description"] where !input[key].string.isEmpty { return String(input[key].string.prefix(100)) }
        if let colon = title.firstIndex(of: ":") { return String(title[title.index(after: colon)...]).trimmingCharacters(in: .whitespaces) }
        return ""
    }
    var toolFilePath: String {
        if let path = antigravityTool?.locations?.first?.path { return path }
        for key in ["path", "file_path", "filePath"] where !input[key].string.isEmpty { return input[key].string }
        return content.first(where: { $0["type"].string == "diff" })?["path"].string ?? ""
    }
    var isToolPending: Bool { status == "in_progress" || status == "pending" }
}

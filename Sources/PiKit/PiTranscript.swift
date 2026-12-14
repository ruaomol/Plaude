import Foundation

/// Live Pi events carry contentIndex and deltas. The final message and
/// get_messages carry typed content blocks. Both feed one transcript contract.
public struct PiTranscript {
    private var messageID = UUID().uuidString
    private var partial: [Int: String] = [:]
    private var structuredText: Set<Int> = []
    private var observedText: [Int: String] = [:]
    private var rawText: [Int: String] = [:]
    public private(set) var stopReason = ""
    public private(set) var promptFailure: RPCError?
    public init() {}

    public mutating func consume(_ event: JSON) -> [JSON] {
        switch event["type"].string {
        case "message_start":
            guard event["message"]["role"].string == "assistant" else { return [] }
            messageID = Self.messageKey(event["message"], fallback: UUID().uuidString)
            partial.removeAll(keepingCapacity: true)
            structuredText.removeAll(keepingCapacity: true)
            observedText.removeAll(keepingCapacity: true)
            rawText.removeAll(keepingCapacity: true)
            stopReason = ""
            promptFailure = nil
        case "message_update":
            let change = event["assistantMessageEvent"], type = change["type"].string
            let index = change["contentIndex"].integer ?? 0
            switch type {
            case "thinking_delta", "text_delta":
                let value = change["delta"]
                let thought = type == "thinking_delta"
                if !thought, case .array = value { structuredText.insert(index) }
                let delta = thought ? value.string : Self.visibleText(value)
                if !thought {
                    observedText[index, default: ""] += delta
                    rawText[index, default: ""] += Self.coercedPart(value)
                }
                guard !delta.isEmpty else { return [] }
                partial[index, default: ""] += delta
                return [Self.chunk(delta, thought: type == "thinking_delta", id: "\(messageID).\(index)")]
            case "thinking_end", "text_end":
                let content = change["content"]
                if type == "thinking_end" {
                    guard case .string(let text) = content else { return [] }
                    return finish(text, thought: true, index: index)
                }
                guard !content.isNull else { return [] }
                return finish(verifiedText(content, at: index), thought: false, index: index)
            default: break
            }
        case "message_end":
            let message = event["message"]
            guard message["role"].string == "assistant" else { return [] }
            stopReason = message["stopReason"].string
            promptFailure = stopReason == "error" ? .piPromptFailure(message["errorMessage"].string) : nil
            var updates: [JSON] = []
            for (index, block) in message["content"].array.enumerated() {
                switch block["type"].string {
                case "text": updates += finish(verifiedText(block["text"], at: index), thought: false, index: index)
                case "thinking": updates += finish(block["redacted"] == .bool(true) ? "" : block["thinking"].string, thought: true, index: index)
                default: break
                }
            }
            return updates
        case "tool_execution_start", "tool_execution_update", "tool_execution_end":
            let done = event["type"].string == "tool_execution_end"
            let result = done ? event["result"] : event["partialResult"]
            return [Self.tool(id: event["toolCallId"], name: event["toolName"], args: event["args"],
                              result: result, done: done, failed: event["isError"] == .bool(true))]
        default: break
        }
        return []
    }

    // Some compatible providers send typed segments where Pi expects a string.
    private static func visibleText(_ value: JSON) -> String {
        if case .string(let text) = value { return text }
        return value.array.compactMap { part -> String? in
            if case .string(let text) = part { return text }
            guard ["text", "output_text"].contains(part["type"].string),
                  case .string(let text) = part["text"] else { return nil }
            return text
        }.joined()
    }

    private static func coercedPart(_ value: JSON) -> String {
        switch value {
        case .string(let text): return text
        case .array(let parts): return parts.map(coercedPart).joined(separator: ",")
        case .object: return "[object Object]"
        case .null: return ""
        case .bool(let value): return String(value)
        case .number(let value): return value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never))
        }
    }

    // Repair only the repeated coercion prefix seen in old records, without
    // rewriting the stored record or touching literal mentions in the reply.
    private static func removingLegacyPrefix(_ text: String) -> String {
        let marker = "[object Object]"
        var rest = text[...], count = 0
        while rest.hasPrefix(marker) {
            rest = rest.dropFirst(marker.count)
            count += 1
            if rest.hasPrefix("," + marker) { rest = rest.dropFirst() }
        }
        return count > 1 ? String(rest) : text
    }

    private func verifiedText(_ value: JSON, at index: Int) -> String {
        let text = Self.visibleText(value)
        if structuredText.contains(index), let raw = rawText[index], raw.contains("[object Object]"),
           text.hasPrefix(raw), let recovered = observedText[index] {
            return recovered + text.dropFirst(raw.count)
        }
        return text
    }

    private mutating func finish(_ text: String, thought: Bool, index: Int) -> [JSON] {
        let previous = partial[index] ?? ""
        guard text != previous else { return [] }
        partial[index] = text
        return [Self.chunk(text, thought: thought, id: "\(messageID).\(index)", replace: !previous.isEmpty)]
    }

    private static func chunk(_ text: String, thought: Bool, id: String, replace: Bool = false) -> JSON {
        .object(["sessionUpdate": .string(thought ? "agent_thought_chunk" : "agent_message_chunk"),
                 "messageId": .string(id), "replace": .bool(replace),
                 "content": .object(["type": .string("text"), "text": .string(text)])])
    }

    private static func tool(id: JSON, name: JSON, args: JSON, result: JSON, done: Bool, failed: Bool) -> JSON {
        var row: [String: JSON] = ["sessionUpdate": .string(done || !result.isNull ? "tool_call_update" : "tool_call"),
                                   "toolCallId": id, "title": name, "rawInput": args,
                                   "status": .string(done ? (failed ? "failed" : "completed") : "in_progress")]
        if !result.isNull {
            row["content"] = .array(result["content"].array.compactMap { block in
                guard ["text", "image"].contains(block["type"].string) else { return nil }
                return .object(["type": .string("content"), "content": block])
            })
        }
        return .object(row)
    }

    // Pi persists the assistant's millisecond timestamp in get_messages.
    // Interactive state is keyed by this identity and the validated program hash.
    private static func messageKey(_ message: JSON, fallback: String) -> String {
        guard let milliseconds = message["timestamp"].integer, milliseconds > 0 else { return fallback }
        return "pi.t\(milliseconds)"
    }

    public static func history(_ message: JSON, ordinal: Int) -> [JSON] {
        let id = messageKey(message, fallback: "pi.\(ordinal)")
        let content = message["content"]
        let blocks: [JSON] = content.string.isEmpty ? content.array : [.object(["type": .string("text"), "text": content])]
        switch message["role"].string {
        case "user":
            let text = blocks.filter { $0["type"].string == "text" }.map { $0["text"].string }.joined(separator: "\n")
            var updates: [JSON] = [.object(["sessionUpdate": .string("user_message_chunk"), "messageId": .string(id),
                                            "content": .object(["type": .string("text"), "text": .string(text)])])]
            for image in blocks where image["type"].string == "image" {
                updates.append(.object(["sessionUpdate": .string("user_message_chunk"), "messageId": .string(id), "content": image]))
            }
            return updates
        case "assistant":
            return blocks.enumerated().compactMap { index, block in
                let key = "\(id).\(index)"
                switch block["type"].string {
                case "text": return chunk(removingLegacyPrefix(visibleText(block["text"])), thought: false, id: key)
                case "thinking" where block["redacted"] != .bool(true) && !block["thinking"].string.isEmpty:
                    return chunk(block["thinking"].string, thought: true, id: key)
                case "toolCall":
                    return tool(id: block["id"], name: block["name"], args: block["arguments"], result: .null, done: false, failed: false)
                default: return nil
                }
            }
        case "toolResult":
            return [tool(id: message["toolCallId"], name: message["toolName"], args: .null, result: message,
                         done: true, failed: message["isError"] == .bool(true))]
        default: return []
        }
    }
}

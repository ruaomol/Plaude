import Foundation

/// A Pi RPC dialog belongs to the process and session that emitted it.
/// Preserve its original wire ID. Pi confirm has two boolean outcomes, while
/// select returns the original option string, never a display index.
struct PiDialog {
    let id: JSON
    let session: String
    let method: String
    let params: JSON
    let deadline: ContinuousClock.Instant?
    var confirmation: Bool { method == "confirm" || (method == "select" && !params["options"].array.isEmpty) }

    init?(_ request: JSON, session: String) {
        id = request["id"]
        self.session = session
        method = request["method"].string
        let title = request["title"].string
        guard !id.string.isEmpty, !session.isEmpty else { return nil }
        if case let .number(ms) = request["timeout"], ms > 0, ms.isFinite {
            deadline = .now + .milliseconds(min(ms, 86_400_000))
        } else { deadline = nil }
        switch method {
        case "confirm":
            let prefix = "plaude-tool-v1:"
            let message = request["message"].string
            var tool: [String: JSON] = ["title": .string(title)]
            if title.hasPrefix(prefix) {
                let name = String(title.dropFirst(prefix.count))
                guard let input = try? JSONDecoder().decode(JSON.self, from: Data(message.utf8)) else { return nil }
                let kind = ["bash":"execute", "write":"edit", "edit":"edit", "read":"read", "grep":"search", "find":"search"][name] ?? "other"
                tool = ["title": .string("Pi · " + name), "kind": .string(kind), "rawInput": input]
                if input["command"].string.isEmpty && (input["path"].string.isEmpty || kind == "other") {
                    tool["content"] = .array([.object(["text": .string(String(input.pretty.prefix(4096)))])])
                }
            } else {
                tool["content"] = .array([.object(["text": .string(message)])])
            }
            params = .object(["sessionId": .string(session), "toolCall": .object(tool),
                              "options": .array(["allow_once","reject_once"].map { .object(["optionId": .string($0), "kind": .string($0)]) })])
        case "select" where title.hasPrefix("plaude-repeat-command-v1:"):
            let payload = Data(title.dropFirst("plaude-repeat-command-v1:".count).utf8)
            let expected: [JSON] = [.string("allow_once"), .string("allow_repeat"), .string("reject_once")]
            guard request["options"].array == expected,
                  let detail = try? JSONDecoder().decode(JSON.self, from: payload),
                  !detail["input"]["command"].string.isEmpty else { return nil }
            let options: [JSON] = expected.map { value in
                let repeatHere = value.string == "allow_repeat"
                return .object(["optionId": value, "kind": repeatHere ? .string("allow_always") : value,
                                "name": repeatHere ? .string("本轮允许重复运行此命令") : .string("")])
            }
            params = .object(["sessionId": .string(session), "toolCall": .object([
                "title": .string("Pi · bash"), "kind": .string("execute"), "rawInput": detail["input"]]),
                "options": .array(options)])
        case "select" where title.hasPrefix("plaude-batch-v1:"):
            let payload = Data(title.dropFirst("plaude-batch-v1:".count).utf8)
            let expected: [JSON] = [.string("allow_once"), .string("allow_batch"), .string("reject_once")]
            guard request["options"].array == expected,
                  let detail = try? JSONDecoder().decode(JSON.self, from: payload),
                  !detail["input"]["path"].string.isEmpty else { return nil }
            let name = detail["name"].string, scope = detail["scope"].string
            guard (name == "write" && scope == "create") || (name == "edit" && scope == "append") else { return nil }
            let label = scope == "create" ? "本轮允许此目录全部小文档新建" : "本轮允许此目录全部小文档增补"
            let choices: [JSON] = expected.map { value in
                let batch = value.string == "allow_batch"
                return .object(["optionId": value, "kind": batch ? .string("allow_always") : value,
                                "name": batch ? .string(label) : .string("")])
            }
            params = .object(["sessionId": .string(session), "toolCall": .object([
                "title": .string("Pi · " + name), "kind": .string("edit"), "rawInput": detail["input"]]),
                "options": .array(choices)])
        case "select", "input", "editor":
            var field: [String:JSON] = ["type":.string("string"), "placeholder":request["placeholder"]]
            if method == "select" {
                guard !request["options"].array.isEmpty else { return nil }
                field["enum"] = request["options"]; field["allowCustom"] = .bool(false)
            } else if method == "editor" {
                field["multiline"] = .bool(true); field["default"] = request["prefill"]
            }
            params = .object(["sessionId":.string(session), "mode":.string("form"), "message":.string(title.isEmpty ? "Pi" : title),
                              "requestedSchema":.object(["type":.string("object"), "required":.array([.string("answer")]),
                                                         "properties":.object(["answer":.object(field)])])])
        default: return nil
        }
    }

    func reply(option: String?, result: JSON?) throws -> [String:JSON] {
        guard deadline.map({ $0 > .now }) ?? true, confirmation == (result == nil) else { throw RPCError("Pi 请求已失效。") }
        if let option {
            guard params["options"].array.contains(where: { $0["optionId"].string == option }) else { throw RPCError("无效的批准选项。") }
            if method == "select" { return ["value": .string(option)] }
            return ["confirmed":.bool(option == "allow_once")]
        }
        if let result, result["action"].string == "accept" {
            let value = result["content"]["answer"]
            guard case .string = value, method != "select" || params["requestedSchema"]["properties"]["answer"]["enum"].array.contains(value) else {
                throw RPCError("无效的 Pi 选项。")
            }
            return ["value":value]
        }
        return ["cancelled":.bool(true)]
    }
}

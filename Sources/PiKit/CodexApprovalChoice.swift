import Foundation

/// A UI choice backed by a response to one native App Server request.
public struct CodexApprovalChoice: Equatable {
    public let id: String
    public let label: String
    public let kind: String
    public let detail: String
    let result: JSON

    public static func choices(method: String, params: JSON) -> [Self] {
        switch method {
        case "item/commandExecution/requestApproval":
            let offered = params["availableDecisions"]
            if case .array(let decisions) = offered {
                return decisions.enumerated().compactMap { index, decision in command(decision, index: index) }
            }
            guard offered.isNull else { return [] }
            // Older servers send proposals alongside the request instead of a decision list.
            var decisions: [JSON] = [.string("accept")]
            if !params["networkApprovalContext"]["host"].string.isEmpty { decisions.append(.string("acceptForSession")) }
            if !params["proposedExecpolicyAmendment"].isNull {
                decisions.append(.object(["acceptWithExecpolicyAmendment": .object(["execpolicy_amendment": params["proposedExecpolicyAmendment"]])]))
            }
            for proposal in params["proposedNetworkPolicyAmendments"].array {
                decisions.append(.object(["applyNetworkPolicyAmendment": .object(["network_policy_amendment": proposal])]))
            }
            decisions += [.string("decline"), .string("cancel")]
            return decisions.enumerated().compactMap { index, decision in command(decision, index: index) }
        case "item/fileChange/requestApproval":
            return [decision("accept", label: "Allow once", kind: "allow"),
                    decision("acceptForSession", label: "Allow all edits", kind: "session"),
                    decision("decline", label: "Deny", kind: "deny"), decision("cancel", label: "Cancel", kind: "cancel")]
        case "item/permissions/requestApproval":
            let values = params["permissions"]
            var grant: [String: JSON] = [:]
            for key in ["network", "fileSystem"] where !values[key].isNull { grant[key] = values[key] }
            var choices: [Self] = []
            if !grant.isEmpty {
                choices.append(permission("accept", label: "Allow this turn", kind: "allow", grant: grant, scope: "turn"))
                choices.append(permission("acceptForSession", label: "Allow for this conversation", kind: "session", grant: grant, scope: "session"))
            }
            choices.append(permission("decline", label: "Deny", kind: "deny", grant: [:], scope: "turn"))
            return choices
        case "mcpServer/elicitation/request":
            var choices: [Self] = []
            let schema = params["requestedSchema"]
            if params["mode"].string == "form", schema["type"].string == "object",
               schema["properties"] == .object([:]), schema["required"].array.isEmpty {
                choices.append(elicitation("accept", label: "Continue", kind: "allow", content: .object([:])))
            }
            choices.append(elicitation("decline", label: "Deny", kind: "deny"))
            choices.append(elicitation("cancel", label: "Cancel", kind: "cancel"))
            return choices
        default:
            return []
        }
    }

    private static func command(_ native: JSON, index: Int) -> Self? {
        switch native {
        case .string("accept"): return decision("accept", label: "Allow once", kind: "allow")
        case .string("acceptForSession"): return decision("acceptForSession", label: "Allow for this conversation", kind: "session")
        case .string("decline"): return decision("decline", label: "Deny", kind: "deny")
        case .string("cancel"): return decision("cancel", label: "Cancel", kind: "cancel")
        case .object(let value):
            guard value.count == 1, let key = value.keys.first else { return nil }
            switch key {
            case "acceptWithExecpolicyAmendment":
                let prefix = native[key]["execpolicy_amendment"].array.map(\.string)
                guard !prefix.isEmpty, prefix.allSatisfy({ !$0.isEmpty }) else { return nil }
                let display = prefix.map { token in
                    token.allSatisfy { $0.isLetter || $0.isNumber || "_-./".contains($0) } ? token : JSON.string(token).pretty
                }.joined(separator: " ")
                return decision("\(key):\(index)", label: "Allow similar commands", kind: "policy", detail: display, native: native)
            case "applyNetworkPolicyAmendment":
                let amendment = native[key]["network_policy_amendment"]
                let action = amendment["action"].string, host = amendment["host"].string
                guard !host.isEmpty, ["allow", "deny"].contains(action) else { return nil }
                return decision("\(key):\(index)", label: action == "allow" ? "Always allow host" : "Always deny host",
                                kind: action == "allow" ? "policy" : "denyPolicy", detail: host, native: native)
            default: return nil
            }
        default: return nil
        }
    }

    private static func decision(_ id: String, label: String, kind: String, detail: String = "", native: JSON? = nil) -> Self {
        Self(id: id, label: label, kind: kind, detail: detail, result: .object(["decision": native ?? .string(id)]))
    }

    private static func permission(_ id: String, label: String, kind: String, grant: [String: JSON], scope: String) -> Self {
        Self(id: id, label: label, kind: kind, detail: "", result: .object(["permissions": .object(grant), "scope": .string(scope)]))
    }

    private static func elicitation(_ id: String, label: String, kind: String, content: JSON = .null) -> Self {
        Self(id: id, label: label, kind: kind, detail: "", result: .object(["action": .string(id), "content": content, "_meta": .null]))
    }
}

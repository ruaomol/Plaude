import Foundation

/// ACP optionId is opaque. Decisions and shortcuts come from kind, while the
/// original optionId must be returned unchanged to the pending RPC.
public struct PermissionChoice: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: String
    public let label: String
    public var allowsOnce: Bool { kind == "allow_once" }
    public var rejects: Bool { kind == "reject_once" || kind == "reject_always" }
    public init(_ value: JSON) {
        id = value["optionId"].string
        let raw = value["kind"].string
        kind = raw.isEmpty ? (["deny": "reject_once", "deny_always": "reject_always", "allow_session": "allow_always"][id] ?? id) : raw
        let name = value["name"].string
        switch kind {
        case "allow_once": label = "允许一次"
        case "reject_once": label = "拒绝"
        case "reject_always": label = "始终拒绝"
        case "allow_always":
            // Session grants and persistent grants share the ACP kind. Keep the
            // server's scope; never promise persistence from the kind alone.
            if id == "allow_session" || name.localizedCaseInsensitiveContains("session") { label = "本次会话允许" }
            else if id == "allow_always" || name == "Always allow" { label = "始终允许" }
            else { label = name.isEmpty ? "允许" : name }
        default: label = name.isEmpty ? "继续" : name
        }
    }
}

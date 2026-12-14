import Foundation

public enum ApprovalMode: String, CaseIterable, Sendable {
    case smart, manual, off

    public static func interactiveDefault(duet: Bool, chosen: ApprovalMode? = nil) -> ApprovalMode {
        chosen ?? (duet ? .off : .smart)
    }
}

public struct ApprovalState: Equatable, Sendable {
    public let mode: ApprovalMode
    public init(mode: ApprovalMode) { self.mode = mode }
    public init(reply: String) throws {
        guard let match = reply.range(of: #"^Approval mode: (manual|smart|off)\b"#, options: .regularExpression),
              let confirmed = ApprovalMode(rawValue: String(reply[match]).replacingOccurrences(of: "Approval mode: ", with: "")) else { throw RPCError("Pi 未确认权限模式：" + reply) }
        mode = confirmed
    }
}

public enum CodePrompt {
    /// Planning is a tool policy and a temporary Pi system instruction.
    /// Keep the user's actual prompt free of synthetic slash commands.
    public static func text(_ text: String, planning: Bool) -> String {
        guard planning else { return text }
        if text == "/plan" { return "请根据当前对话制定计划。" }
        return text.hasPrefix("/plan ") ? String(text.dropFirst(6)) : text
    }
}

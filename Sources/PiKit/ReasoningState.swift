import Foundation

/// Values and route annotation returned by the original Pi /reasoning control.
public struct ReasoningState: Equatable {
    public static let levels = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"]
    public let level: String
    public let routeLabel: String
    public init(level: String) throws {
        guard Self.levels.contains(level) else { throw RPCError("Pi returned an invalid reasoning state") }
        self.level = level
        self.routeLabel = level
    }
    public init(reply: String) throws {
        // The first inline code value in the upstream status is the effective effort.
        // Never parse the later usage list as an acknowledgement.
        guard let first = reply.range(of: "`[^`\\n]+`", options: .regularExpression) else { throw RPCError("Pi returned no reasoning state") }
        let label = String(reply[first].dropFirst().dropLast())
        let value = String(label.prefix { $0.isLetter })
        guard Self.levels.contains(value) else { throw RPCError("Pi could not confirm reasoning state") }
        level = value; routeLabel = label
    }
}

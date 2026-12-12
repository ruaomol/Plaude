import Foundation

public struct ContextCategory: Identifiable, Sendable {
    public let id: String
    public let label: String
    public let tokens: Int
}

/// The gateway and in-process ACP host acknowledge the same control differently.
/// Negative acknowledgements must never be mistaken for a successful mutation.
public struct ContextCompressionReply: Sendable {
    public let text: String
    public let changed: Bool
    init(changed: Bool, text: String) { self.changed = changed; self.text = text }
    public init(_ reply: String) throws {
        text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("Context compressed:") || text.hasPrefix("Compressed:") || text.hasPrefix("Compressed with fallback:") { changed = true }
        else if text.hasPrefix("No changes from compression") || text.hasPrefix("Nothing to compress") { changed = false }
        else { throw RPCError(text.isEmpty ? "Pi 未确认上下文压缩结果。" : text) }
    }
}

public struct ContextUsageSnapshot: Sendable {
    public let used: Int
    public let maximum: Int
    public let estimated: Bool
    public let categories: [ContextCategory]
    public let files: [JSON]
    public var fraction: Double { maximum > 0 ? min(1, max(0, Double(used) / Double(maximum))) : 0 }
    public init(_ value: JSON) {
        used = max(0, value["context_used"].integer ?? 0)
        maximum = max(0, value["context_max"].integer ?? 0)
        estimated = value["context_estimated"] == .bool(true)
        categories = value["categories"].array.compactMap { row in
            guard let tokens = row["tokens"].integer, tokens > 0, !row["id"].string.isEmpty else { return nil }
            return ContextCategory(id: row["id"].string, label: row["label"].string, tokens: tokens)
        }.sorted { $0.tokens > $1.tokens }
        files = value["context_files"].array
    }
    public static func compact(_ count: Int) -> String {
        let value = Double(max(0, count))
        if count >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000).replacingOccurrences(of: ".0M", with: "M") }
        if count >= 1_000 { return String(format: "%.1fk", value / 1_000).replacingOccurrences(of: ".0k", with: "k") }
        return String(max(0, count))
    }
}

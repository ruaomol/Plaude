import Foundation

/// This Pi gateway returns cumulative session counters in PromptResponse.
/// usage_update instead describes context occupancy; it is never billed usage.
public struct TokenUsage: Codable, Equatable, Sendable {
    public var input: Int
    public var output: Int
    public var total: Int
    public init?(wire: JSON) {
        func count(_ keys: [String]) -> Int? {
            keys.compactMap { wire[$0].integer }.first.map { max(0, $0) }
        }
        let i = count(["inputTokens", "input_tokens", "prompt_tokens"])
        let o = count(["outputTokens", "output_tokens", "completion_tokens"])
        let t = count(["totalTokens", "total_tokens"])
        guard i != nil || o != nil || t != nil else { return nil }
        output = o ?? 0; total = t ?? ((i ?? 0) + output)
        // total includes cached reads as well as uncached input. The model
        // breakdown counts all tokens read, not just the uncached billing lane.
        input = max(i ?? 0, total - output)
    }
    public init(input: Int, output: Int, total: Int) {
        self.input = input; self.output = output; self.total = total
    }
    public func delta(since previous: TokenUsage?) -> TokenUsage {
        guard let previous, total >= previous.total else { return self }
        return TokenUsage(input: max(0, input - previous.input), output: max(0, output - previous.output), total: total - previous.total)
    }
}

public struct CodeUsageSample: Codable, Equatable, Sendable {
    public var timestamp: Double
    public var model: String
    public var usage: TokenUsage
    public init(timestamp: Double, model: String, usage: TokenUsage) {
        self.timestamp = timestamp; self.model = model; self.usage = usage
    }
}

/// A local Git worktree is created only for a new session after the user has
/// selected isolation. Existing checkouts and uncommitted files are preserved.
public enum CodeWorktree {
    public static func create(root: String, destination: URL) throws -> String {
        func git(_ arguments: [String]) throws -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", root] + arguments
            process.standardOutput = pipe; process.standardError = pipe
            var environment = ProcessInfo.processInfo.environment
            environment["GIT_TERMINAL_PROMPT"] = "0"; process.environment = environment
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
            let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard process.terminationStatus == 0 else { throw RPCError(output) }
            return output
        }
        _ = try git(["rev-parse", "--verify", "HEAD"])
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try git(["worktree", "add", "-b", "codex/session-" + UUID().uuidString.prefix(8).lowercased(), destination.path, "HEAD"])
        return destination.path
    }
}

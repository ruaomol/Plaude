import Foundation

public struct GitChange: Identifiable, Sendable {
    public var id: String { path }
    public let path: String
    public let previousPath: String?
    public let status: String
    public let additions: Int
    public let deletions: Int
    public let binary: Bool
    public let large: Bool
    public let revision: String
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
    public var folder: String { (path as NSString).deletingLastPathComponent }
}
public struct GitSnapshot: Sendable {
    public let branch: String
    public let changes: [GitChange]
    public let truncated: Bool
    public var additions: Int { changes.reduce(0) { $0 + $1.additions } }
    public var deletions: Int { changes.reduce(0) { $0 + $1.deletions } }
}
public enum GitRepository {
    private struct Output { let text: String; let status: Int32; let truncated: Bool }
    private static func run(_ args: [String], root: String, limit: Int = 2 * 1024 * 1024) throws -> Output {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-optional-locks", "--literal-pathspecs", "-c", "core.fsmonitor=false", "-c", "status.relativePaths=true", "-C", root] + args
        process.standardOutput = pipe; process.standardError = pipe
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": NSHomeDirectory(), "GIT_TERMINAL_PROMPT": "0", "LC_ALL": "en_US.UTF-8"]
        try process.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) { if process.isRunning { process.terminate() } }
        var buffer = Data(), truncated = false
        while let chunk = try pipe.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
            let remaining = max(0, limit - buffer.count)
            buffer.append(chunk.prefix(remaining)); if chunk.count > remaining { truncated = true }
        }
        process.waitUntilExit()
        return Output(text: String(decoding: buffer, as: UTF8.self), status: process.terminationStatus, truncated: truncated)
    }
    public static func snapshot(root: String) throws -> GitSnapshot? {
        guard try run(["rev-parse", "--is-inside-work-tree"], root: root).text.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else { return nil }
        let branch = try run(["branch", "--show-current"], root: root).text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasHead = try run(["rev-parse", "--verify", "HEAD"], root: root).status == 0
        let status = try run(["status", "--porcelain=v1", "-z", "--untracked-files=all", "--", "."], root: root)
        guard status.status == 0 else { throw RPCError(status.text) }
        let stats = try run(["diff", "--no-ext-diff", "--no-textconv", "--no-renames", "--relative", "--numstat", "-z"] + (hasHead ? ["HEAD"] : ["--cached"]) + ["--", "."], root: root)
        guard stats.status == 0 else { throw RPCError(stats.text) }
        var counts: [String: (Int, Int, Bool)] = [:]
        for line in stats.text.components(separatedBy: "\0") where !line.isEmpty {
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            if fields.count == 3 { counts[String(fields[2])] = (Int(fields[0]) ?? 0, Int(fields[1]) ?? 0, fields[0] == "-") }
        }
        let fields = status.text.components(separatedBy: "\0")
        var index = 0, changes: [GitChange] = []
        while index < fields.count, changes.count < 4000 {
            let record = fields[index]; index += 1
            guard record.count >= 4 else { continue }
            let xy = String(record.prefix(2)), path = String(record.dropFirst(3))
            var previous: String?
            if xy.contains("R") || xy.contains("C"), index < fields.count { previous = fields[index]; index += 1 }
            var value = counts[path] ?? (0, 0, false), large = false
            if let previous, let removed = counts[previous] { value.1 += removed.1 }
            if xy == "??" {
                let url = try scopedFile(path, root: root)
                let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
                large = (info?.fileSize ?? 0) > 2 * 1024 * 1024
                if info?.isSymbolicLink == true { value.0 = 1 }
                else if info?.isRegularFile == true, !large, let data = try? Data(contentsOf: url) {
                    value.2 = data.contains(0) || String(data: data, encoding: .utf8) == nil
                    if !value.2 { value.0 = data.filter { $0 == 10 }.count + (data.isEmpty || data.last == 10 ? 0 : 1) }
                }
            }
            let attributes = try? FileManager.default.attributesOfItem(atPath: URL(fileURLWithPath: root).appendingPathComponent(path).path)
            let revision = String((attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) + String(describing: attributes?[.size])
            changes.append(.init(path: path, previousPath: previous, status: xy, additions: value.0, deletions: value.1, binary: value.2, large: large, revision: revision))
        }
        return .init(branch: branch.isEmpty ? "Detached HEAD" : branch, changes: changes, truncated: status.truncated || stats.truncated || index < fields.count - 1)
    }
    public static func scopedFile(_ relative: String, root: String) throws -> URL {
        let base = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL
        let path = base.appendingPathComponent(relative).standardizedFileURL
        // Allow inspecting a link itself, never dereference it outside the repository.
        guard path.path.hasPrefix(base.path + "/"), (path.deletingLastPathComponent().resolvingSymlinksInPath().path == base.path || path.deletingLastPathComponent().resolvingSymlinksInPath().path.hasPrefix(base.path + "/")), !relative.hasPrefix("/") else { throw RPCError("改动路径不在工作区内。") }
        return path
    }
    public static func patch(_ change: GitChange, root: String, ignoreWhitespace: Bool = false) throws -> String {
        let url = try scopedFile(change.path, root: root)
        if change.status == "??" {
            if change.large { return "File exceeds the 2 MiB inline preview limit." }
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true { return "Symbolic link → " + (try FileManager.default.destinationOfSymbolicLink(atPath: url.path)) }
            if change.binary { return "Binary file" }
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            guard data.count <= 2 * 1024 * 1024, let text = String(data: data, encoding: .utf8) else { return "Binary or large file" }
            return "--- /dev/null\n+++ b/\(change.path)\n@@ -0,0 +1,\(change.additions) @@\n" + text.split(separator: "\n", omittingEmptySubsequences: false).map { "+" + $0 }.joined(separator: "\n")
        }
        let hasHead = try run(["rev-parse", "--verify", "HEAD"], root: root).status == 0
        let output = try run(["diff", "--no-ext-diff", "--no-textconv", "--no-color", "--no-renames", "--relative"] + (ignoreWhitespace ? ["--ignore-all-space"] : []) + (hasHead ? ["HEAD"] : ["--cached"]) + ["--", change.path] + (change.previousPath.map { [$0] } ?? []), root: root)
        guard output.status == 0 else { throw RPCError(output.text) }
        return output.text + (output.truncated ? "\n[Diff truncated to 2 MiB]" : "")
    }
}

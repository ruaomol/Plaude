import Foundation

public struct SkillRecord: Identifiable, Sendable {
    public let url: URL
    public let name: String
    public let description: String
    public let author: String
    public let version: String
    public let modified: Date
    public let identifier: String?
    public var id: String { url.path }
    public var folder: URL { url.deletingLastPathComponent() }
    public static let installedRoot = PiRuntime.home.appendingPathComponent("agent/skills")
    public static let directoryRoot = PiRuntime.workspace.appendingPathComponent(".pi/skills")
    public static let userAgentRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".pi/agent/skills")
    public static let agentsRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agents/skills")
    public static func load(_ root: URL, discover: Bool, namespace: String? = nil) -> [SkillRecord] {
        let fm = FileManager.default
        let boundary = root.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        var pending = [root], visited = Set<String>(), records: [SkillRecord] = []
        while let folder = pending.popLast() {
            guard !Task.isCancelled else { return [] }
            let resolved = folder.resolvingSymlinksInPath().standardizedFileURL.path
            guard (resolved + "/").hasPrefix(boundary), visited.insert(resolved).inserted else { continue }
            let url = folder.appendingPathComponent("SKILL.md")
            if fm.fileExists(atPath: url.path) {
                // A skill's assets and scripts cannot contain additional catalogue entries.
                guard url.resolvingSymlinksInPath().path.hasPrefix(boundary),
                      let handle = try? FileHandle(forReadingFrom: url) else { continue }
                let data = try? handle.read(upToCount: 64 * 1024)
                try? handle.close()
                guard let data else { continue }
                let text = String(decoding: data, as: UTF8.self)
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let header = text.hasPrefix("---") ? String(text.dropFirst(3).components(separatedBy: "\n---").first ?? "") : ""
                func field(_ name: String) -> String {
                    let lines = header.components(separatedBy: "\n")
                    guard let index = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(name + ":") }) else { return "" }
                    let line = lines[index].trimmingCharacters(in: .whitespaces)
                    let value = line.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    if [">", "|", ">-", "|-"].contains(value) {
                        return lines.dropFirst(index + 1).prefix(while: { $0.hasPrefix("  ") || $0.isEmpty }).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
                    }
                    return value
                }
                let name = field("name"), author = field("author")
                let relative = String(url.deletingLastPathComponent().resolvingSymlinksInPath().path.dropFirst(boundary.count))
                let title = name.isEmpty ? url.deletingLastPathComponent().lastPathComponent : name
                records.append(SkillRecord(url: url, name: namespace.map { $0 + ":" + title } ?? title,
                               description: field("description"), author: author.isEmpty ? namespace ?? "Pi" : author,
                               version: field("version"), modified: modified, identifier: discover ? "official/" + relative : nil))
            } else if let children = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
                pending.append(contentsOf: children.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true })
            }
        }
        return records.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    public func namespaced(_ namespace: String) -> SkillRecord {
        SkillRecord(url: url, name: namespace + ":" + name, description: description,
                    author: author == "Pi" ? namespace : author, version: version, modified: modified, identifier: identifier)
    }
    public static func body(_ text: String) -> String {
        guard text.hasPrefix("---"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) else { return text }
        return String(text[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}


/// Shared across page mounts. Concurrent requests reuse the same utility worker.
public actor SkillCatalogCache {
    private struct Key: Hashable { let root: URL; let discover: Bool; let revision: Int }
    private var cached: [Key: [SkillRecord]] = [:]
    private var workers: [Key: Task<[SkillRecord], Never>] = [:]
    public init() {}
    public func records(root: URL, discover: Bool, revision: Int) async -> [SkillRecord] {
        let key = Key(root: root, discover: discover, revision: revision)
        if let value = cached[key] { return value }
        let worker: Task<[SkillRecord], Never>
        if let active = workers[key] { worker = active }
        else {
            worker = Task.detached(priority: .utility) { SkillRecord.load(root, discover: discover) }
            workers[key] = worker
        }
        let value = await worker.value
        cached[key] = value
        workers[key] = nil
        // Retain only the most recent revision for each source.
        cached = cached.filter { $0.key.root != root || $0.key.revision >= revision }
        return value
    }
}

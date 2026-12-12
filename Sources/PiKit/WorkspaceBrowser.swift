import Foundation

public struct WorkspaceBrowserEntry: Sendable {
    public var path: String
    public var relativePath: String
    public var name: String
    public var directory: Bool
    public var depth = 0
    public var parentIndex = -1
    public var expanded = false
    public var matchLine: Int?
    public var matchText: String?
    public init(path: String, relativePath: String, name: String, directory: Bool) {
        self.path = path; self.relativePath = relativePath; self.name = name; self.directory = directory
    }
}
/// Local equivalent of the desktop file lister. Never follows directory links
/// outside the workspace; content search is bounded and skips binary files.
public enum WorkspaceBrowser {
    private static let ignored: Set<String> = [".git", "node_modules", ".build", ".venv", "__pycache__"]
    public static func scoped(_ path: String, root: String) -> URL? {
        let base = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath()
        let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path == base.path || url.path.hasPrefix(base.path + "/") else { return nil }
        return url
    }
    public static func entries(folder: String, root: String) -> [WorkspaceBrowserEntry] {
        guard let folder = scoped(folder, root: root), let contents = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return [] }
        let base = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath().path
        return contents.filter { !ignored.contains($0.lastPathComponent) }.compactMap { url in
            guard let resolved = scoped(url.path, root: root) else { return nil }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            return WorkspaceBrowserEntry(path: resolved.path, relativePath: String(resolved.path.dropFirst(base.count + 1)), name: url.lastPathComponent, directory: values?.isDirectory == true && values?.isSymbolicLink != true)
        }.sorted { a, b in a.directory != b.directory ? a.directory : a.name.localizedStandardCompare(b.name) == .orderedAscending }
    }
    public static func search(_ query: String, root: String, limit: Int = 200) -> (entries: [WorkspaceBrowserEntry], truncated: Bool) {
        let content = query.hasPrefix("?"), term = (content ? String(query.dropFirst()) : query).trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty, let enumeration = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]) else { return ([], false) }
        var results: [WorkspaceBrowserEntry] = [], visited = 0
        let base = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath().path
        while let url = enumeration.nextObject() as? URL {
            if Task.isCancelled { return ([], false) }
            visited += 1
            if visited > 30_000 { return (results, true) }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
            if ignored.contains(url.lastPathComponent) || values?.isSymbolicLink == true || scoped(url.path, root: root) == nil { if values?.isDirectory == true { enumeration.skipDescendants() }; continue }
            guard let resolved = scoped(url.path, root: root) else { continue }
            let relative = String(resolved.path.dropFirst(base.count + 1))
            var entry = WorkspaceBrowserEntry(path: resolved.path, relativePath: relative, name: url.lastPathComponent, directory: values?.isDirectory == true)
            if content {
                guard !entry.directory, (values?.fileSize ?? .max) <= 512 * 1024, let data = try? Data(contentsOf: url), !data.contains(0), let text = String(data: data, encoding: .utf8), let match = text.components(separatedBy: "\n").enumerated().first(where: { $0.element.localizedCaseInsensitiveContains(term) }) else { continue }
                entry.matchLine = match.offset + 1; entry.matchText = String(match.element.prefix(250))
            } else if !relative.localizedCaseInsensitiveContains(term) { continue }
            results.append(entry)
            if results.count >= limit { return (results, true) }
        }
        return (results, false)
    }
}

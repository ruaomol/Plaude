import Foundation

public struct LocalArtifact: Identifiable, Equatable, Sendable {
    /// One shared grammar for transcript discovery and compact file links.
    /// A destination is data, never text to lay out as a local file path.
    public struct FileLink: Sendable {
        public let range: NSRange
        public let label: String
        public let destination: String
    }
    private static let fileLinkPattern = #"\[([^\]]*)\]\(<?((?:file://|sandbox:/|/|\./|[^\s():]+\.[A-Za-z0-9]{1,8})[^\n)]*?)>?\)"#
    private static let fileLinkRegex = try! NSRegularExpression(pattern:fileLinkPattern)
    private static let partialFileLinkRegex = try! NSRegularExpression(pattern:#"\[([^\]]*)\]\(<?((?:file://|sandbox:/|/|\./)[^\n)]*)$"#)
    public static func fileLinks(in text: String, includingIncomplete: Bool = false) -> [FileLink] {
        guard text.contains("](") else { return [] }
        let raw=text as NSString,range=NSRange(location:0,length:(text as NSString).length)
        let matches=fileLinkRegex.matches(in:text,range:range)+(includingIncomplete ? partialFileLinkRegex.matches(in:text,range:range):[])
        return matches.sorted { $0.range.location<$1.range.location }.map {
            .init(range:$0.range,label:raw.substring(with:$0.range(at:1)),destination:raw.substring(with:$0.range(at:2)))
        }
    }
    public static func compactFileLinks(in source:String)->String {
        let links=fileLinks(in:source,includingIncomplete:true)
        guard !links.isEmpty else { return source }
        let result=NSMutableString(string:source)
        for link in links.reversed() {
            let label=link.label.trimmingCharacters(in:.whitespacesAndNewlines)
            let destination=link.destination.removingPercentEncoding ?? link.destination
            let name=URL(fileURLWithPath:destination).lastPathComponent
            result.replaceCharacters(in:link.range,with:label.isEmpty || label.contains("/") ? name:label)
        }
        return result as String
    }
    public var id: String { url.path }
    public let url: URL
    public let byteCount: Int
    public let modifiedAt: Date
    public var revision: String { id + ":" + String(modifiedAt.timeIntervalSince1970) + ":" + String(byteCount) }
    public var name: String { url.lastPathComponent }
    public var fileExtension: String { url.pathExtension.lowercased() }
    public init?(url: URL) {
        var url = url
        url.removeAllCachedResourceValues()
        guard url.isFileURL,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]), values.isRegularFile == true else { return nil }
        self.url = url; byteCount = values.fileSize ?? 0; modifiedAt = values.contentModificationDate ?? .distantPast
    }
    /// The library is an index of live files, not a second copy of a transcript.
    /// Re-read metadata even when discovery returned no files (including after
    /// the last file was removed). Old URLs must never keep a deleted card alive.
    public static func reconcile(_ indexed: [LocalArtifact], discovered: [LocalArtifact] = []) -> [LocalArtifact] {
        var seen = Set<String>()
        return (discovered + indexed).compactMap { previous in
            guard seen.insert(previous.id).inserted else { return nil }
            return LocalArtifact(url: previous.url)
        }
    }
    public static func discover(in items: [TranscriptItem], workspace: String) -> [LocalArtifact] {
        let root = URL(fileURLWithPath: workspace).standardizedFileURL.resolvingSymlinksInPath()
        var paths: [String] = []
        for item in items where item.kind != .user {
            if item.kind == .tool && item.status == "completed" && ["write_file", "patch"].contains(item.toolName) {
                paths.append(item.toolFilePath)
            }
            for block in item.content {
                if block["type"].string == "resource_link" { paths.append(block["uri"].string) }
                if block["type"].string == "content", block["content"]["type"].string == "resource_link" { paths.append(block["content"]["uri"].string) }
            }
            if item.kind == .assistant {
                paths += fileLinks(in:item.text).map(\.destination)
            }
        }
        var seen = Set<String>()
        return paths.compactMap { raw in
            guard !raw.isEmpty else { return nil }
            let decoded = raw.removingPercentEncoding ?? raw
            let url: URL
            if decoded.hasPrefix("file://"), let file = URL(string: raw) { url = file }
            else if decoded.hasPrefix("/") { url = URL(fileURLWithPath: decoded) }
            else { url = root.appendingPathComponent(decoded) }
            let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
            guard resolved.path.hasPrefix(root.path + "/"), seen.insert(resolved.path).inserted else { return nil }
            return LocalArtifact(url: resolved)
        }
    }
}

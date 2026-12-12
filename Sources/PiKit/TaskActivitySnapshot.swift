import Foundation

/// A projection of observed task events and existing files, never inferred activity.
public struct TaskActivitySnapshot {
    public struct Tool: Identifiable {
        public var id: String { name }
        public let name: String
        public let title: String
        public var count: Int
    }
    public let outputs: [LocalArtifact]
    public let references: [LocalArtifact]
    public let sources: [URL]
    public let tools: [Tool]
    public let skills: [String]
    public init(items: [TranscriptItem], workspace: String, attachments: [URL] = []) {
        outputs = LocalArtifact.discover(in: items.filter { $0.kind != .user }, workspace: workspace)
        let root = URL(fileURLWithPath: workspace)
        var files = attachments, links: [URL] = [], observed: [Tool] = [], loadedSkills: [String] = []
        func resource(_ block: JSON) {
            let value = block["type"].string == "content" ? block["content"] : block
            guard value["type"].string == "resource_link", let url = URL(string: value["uri"].string) else { return }
            if url.isFileURL { files.append(url) }
            else if ["https", "http"].contains(url.scheme) { links.append(url) }
        }
        for item in items {
            if item.kind == .tool {
                if item.isSkill, item.toolName != "skills_list", item.status == "completed", !item.toolSubject.isEmpty, !loadedSkills.contains(item.toolSubject) { loadedSkills.append(item.toolSubject) }
                if let index = observed.firstIndex(where: { $0.name == item.toolName }) { observed[index].count += 1 }
                else if !item.toolName.isEmpty { observed.append(Tool(name: item.toolName, title: item.friendlyToolName, count: 1)) }
                if !item.isSkill && !item.toolFilePath.isEmpty {
                    let path = item.toolFilePath
                    files.append(path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path))
                }
                if let url = URL(string: item.input["url"].string), ["https", "http"].contains(url.scheme) { links.append(url) }
            }
            for block in item.content { resource(block) }
        }
        var seenFiles = Set<String>(), seenLinks = Set<String>()
        references = files.compactMap {
            let resolved = $0.standardizedFileURL.resolvingSymlinksInPath()
            guard seenFiles.insert(resolved.path).inserted else { return nil }
            return LocalArtifact(url: resolved)
        }
        sources = links.filter { seenLinks.insert($0.absoluteString).inserted }
        tools = observed
        skills = loadedSkills
    }
}

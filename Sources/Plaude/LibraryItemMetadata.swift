import Foundation
import Combine
import PiKit

struct LibraryItemNotes: Codable, Equatable {
    var displayName = ""
    var description = ""
    var favorite = false
    var archived = false
}

/// UI annotations keyed by the canonical local path. These records never rename
/// a directory, change a Pi workspace, or create a backend project identity.
@MainActor final class LibraryItemMetadata: ObservableObject {
    static let shared = LibraryItemMetadata()
    private struct Contents: Codable {
        var version = 1
        var projects: [String: LibraryItemNotes] = [:]
        var artifacts: [String: LibraryItemNotes] = [:]
    }
    @Published private var contents = Contents()
    @Published private(set) var readError: String?
    private let fileURL: URL
    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? PiRuntime.supportRoot.appendingPathComponent("Library/item-metadata.json")
        guard FileManager.default.fileExists(atPath: self.fileURL.path) else { return }
        do {
            let decoded = try JSONDecoder().decode(Contents.self, from: Data(contentsOf: self.fileURL))
            guard decoded.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
            contents = decoded
        } catch { readError = "无法读取资料库注释：" + error.localizedDescription }
    }
    static func canonicalPath(_ path: String) -> String {
        URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
    }
    func project(_ path: String) -> LibraryItemNotes { contents.projects[Self.canonicalPath(path)] ?? .init() }
    func artifact(_ path: String) -> LibraryItemNotes { contents.artifacts[Self.canonicalPath(path)] ?? .init() }
    var archivedProjectPaths: [String] { contents.projects.filter { $0.value.archived }.map(\.key).sorted() }
    func updateProject(_ path: String, _ change: (inout LibraryItemNotes) -> Void) throws {
        var next = contents
        let key = Self.canonicalPath(path)
        var notes = next.projects[key] ?? .init(); change(&notes)
        next.projects[key] = notes
        try save(next)
    }
    func removeProject(_ path: String) throws {
        var next = contents
        let key = Self.canonicalPath(path)
        let removed = next.projects.keys.filter { Self.canonicalPath($0) == key }
        guard !removed.isEmpty else { return }
        for item in removed { next.projects.removeValue(forKey: item) }
        try save(next)
    }
    /// Drop annotations whose folders are already gone so a deleted project cannot linger in the list.
    func pruneMissingProjects() throws {
        var next = contents
        let missing = next.projects.keys.filter { !Self.directoryExists($0) }
        guard !missing.isEmpty else { return }
        for item in missing { next.projects.removeValue(forKey: item) }
        try save(next)
    }
    static func directoryExists(_ path: String) -> Bool {
        var directory: ObjCBool = false
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("/") && FileManager.default.fileExists(atPath: trimmed, isDirectory: &directory) && directory.boolValue
    }
    func updateArtifact(_ path: String, _ change: (inout LibraryItemNotes) -> Void) throws {
        var next = contents
        let key = Self.canonicalPath(path)
        var notes = next.artifacts[key] ?? .init(); change(&notes)
        next.artifacts[key] = notes
        try save(next)
    }
    private func save(_ next: Contents) throws {
        // Preserve unreadable metadata rather than overwriting it on the first edit.
        if let readError { throw NSError(domain: "Plaude.Library", code: 1, userInfo: [NSLocalizedDescriptionKey: readError]) }
        let data = try JSONEncoder().encode(next)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
        contents = next
    }
}

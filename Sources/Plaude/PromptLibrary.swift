import PiKit
import Foundation
import CryptoKit

/// Pinned image prompts and their original example images. The archive is
/// reference data; selecting an example prepares the existing Pi composer.
struct PromptLibrary {
    struct Entry: Codable, Identifiable {
        let id: String
        let title: String
        let prompt: String
        let tags: [String]
        let author: String
        let poster: String
        let width: Int
        let height: Int
        let sourceURL: String
        let negativePrompt: String?
        let description: String?
        let model: String?
        let imageCaption: String?
        let originalURL: String?
        let images: [String]?
        let imageCaptions: [String]?
        let generatedCover: Bool?
        let modelVersion: String?
        let likes: Int?

        var draft: String { creationDraft(prompt: prompt) }

        func creationDraft(prompt: String) -> String {
            let negative = negativePrompt.flatMap { $0.isEmpty ? nil : "\n\n负面提示词：" + $0 } ?? ""
            return "请根据下面的描述生成一张图片：\n\n" + prompt + negative
        }

    }
    struct Catalog: Codable {
        let version: Int
        let revision: String
        let entries: [Entry]
        let files: [String: String]
        var snapshot: [String: Any] {
            let data = try? JSONEncoder().encode(entries)
            return ["revision": revision,
                    "entries": data.flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [], "error": ""]
        }
        func entry(_ id: String) -> Entry? { entries.first { $0.id == id } }
    }
    enum LibraryError: Error { case invalidCatalog, invalidAsset }
    typealias Asset = CreativeLibrary.Asset
    let root: URL
    let catalog: Catalog
    let snapshot: [String: Any]

    static let shared: Result<PromptLibrary, Error> = Result {
        let bundled = Bundle.main.resourceURL!.appendingPathComponent("ChatSurface/prompts")
        let source = PlaudeEdition.resourceRoot
        let root = FileManager.default.fileExists(atPath: bundled.path) ? bundled : source.appendingPathComponent(".build/ChatSurface/prompts")
        return try PromptLibrary(root: root)
    }

    init(root: URL) throws {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        let file = self.root.appendingPathComponent("catalog.json")
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0, size < 16 * 1024 * 1024 else { throw LibraryError.invalidCatalog }
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
        guard catalog.version == 1, Self.digest(catalog.revision), !catalog.entries.isEmpty, catalog.entries.count <= 3000,
              Set(catalog.entries.map(\.id)).count == catalog.entries.count,
              Set(catalog.entries.flatMap { [$0.poster] + ($0.images ?? []) }) == Set(catalog.files.keys),
              catalog.files.allSatisfy({ Self.imagePath($0.key) && Self.digest($0.value) }) else { throw LibraryError.invalidCatalog }
        for entry in catalog.entries {
            guard entry.id.range(of: "^gloria:[a-zA-Z0-9][a-zA-Z0-9_-]{0,119}$", options: .regularExpression) != nil,
                  !entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, entry.title.utf8.count <= 1000,
                  !entry.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, entry.prompt.utf8.count <= 28000,
                  entry.author.utf8.count <= 1000, entry.tags.count <= 50,
                  entry.tags.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 200 }),
                  [entry.negativePrompt, entry.description, entry.model, entry.imageCaption, entry.originalURL, entry.modelVersion].compactMap({ $0 }).allSatisfy({ $0.utf8.count <= 28000 }),
                  (entry.images ?? []).count <= 32, (entry.images ?? []).allSatisfy(Self.imagePath),
                  (entry.imageCaptions ?? []).count <= 32, (entry.imageCaptions ?? []).allSatisfy({ $0.utf8.count <= 28000 }),
                  (entry.likes ?? 0) >= 0,
                  entry.draft.utf8.count <= 32000,
                  Self.posterPath(entry.poster), entry.width > 0, entry.width <= 8192, entry.height > 0, entry.height <= 8192,
                  Self.source(entry.sourceURL) else { throw LibraryError.invalidCatalog }
        }
        self.catalog = catalog
        self.snapshot = catalog.snapshot
    }

    private static func digest(_ value: String) -> Bool { value.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil }
    private static func posterPath(_ path: String) -> Bool {
        CreativeLibrary.safePath(path) && path.hasPrefix("posters/") && ["jpg", "jpeg", "png", "webp"].contains((path as NSString).pathExtension)
    }
    private static func imagePath(_ path: String) -> Bool {
        CreativeLibrary.safePath(path) && (path.hasPrefix("posters/") || path.hasPrefix("images/")) && ["jpg", "jpeg", "png", "webp"].contains((path as NSString).pathExtension)
    }
    private static func source(_ value: String) -> Bool {
        guard let url = URL(string: value), url.scheme == "https", url.host == "seasnakes.github.io",
              url.port == nil, url.user == nil, url.password == nil else { return false }
        return url.path == "/gloria-prompt-archive" || url.path.hasPrefix("/gloria-prompt-archive/")
    }
    func asset(_ path: String) throws -> Asset {
        guard Self.imagePath(path), let expected = catalog.files[path] else { throw LibraryError.invalidAsset }
        let file = root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"),
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              let size = values.fileSize, size > 0, size < 16 * 1024 * 1024 else { throw LibraryError.invalidAsset }
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        guard SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == expected else { throw LibraryError.invalidAsset }
        let mime = switch file.pathExtension { case "png": "image/png"; case "webp": "image/webp"; default: "image/jpeg" }
        return Asset(bytes: bytes, mime: mime)
    }

    /// The bridge selects a catalog-owned link. It cannot provide a URL.
    func sourceURL(for entry: Entry, target: PromptSourceRequest.Target) -> URL? {
        let text = target == .original ? entry.originalURL : entry.sourceURL
        guard let text, text.utf8.count <= 4096, let url = URL(string: text), url.scheme == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return nil }
        return url
    }
}

/// Edited text is user-authored input. The native catalog still owns identity,
/// provenance and all paths; a web editor cannot replace those fields.
struct ImagePromptRequest: Decodable {
    let id: String
    let revision: String
    let requestID: String
    let prompt: String?
    static func decode(_ value: String) -> Self? {
        guard value.utf8.count <= 64_000, let bytes = value.data(using: .utf8),
              let result = try? JSONDecoder().decode(Self.self, from: bytes),
              UUID(uuidString: result.requestID) != nil, !result.id.isEmpty, result.id.utf8.count <= 150,
              result.revision.utf8.count <= 64,
              result.prompt.map({ $0.utf8.count <= 28_000 }) ?? true else { return nil }
        return result
    }
}

struct PromptSourceRequest: Decodable {
    enum Target: String, Decodable { case original, archive }
    let id: String
    let revision: String
    let requestID: String
    let target: Target
    static func decode(_ value: String) -> Self? {
        guard CreativeUseRequest.decode(value) != nil, let data = value.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

/// Shared bounded poster verification: off-main reads, duplicate-load merging
/// and a small LRU rather than decoding an entire wall on the main thread.
actor PromptPosterLoader {
    static let shared = PromptPosterLoader()
    private struct Cached { let asset: PromptLibrary.Asset; var access: UInt64 }
    private var pending: [String: Task<PromptLibrary.Asset, Error>] = [:]
    private var cached: [String: Cached] = [:]
    private var clock: UInt64 = 0
    private let queue: OperationQueue = {
        let queue = OperationQueue(); queue.name = "Plaude prompt poster verification"
        queue.qualityOfService = .utility; queue.maxConcurrentOperationCount = 2
        return queue
    }()
    func asset(_ path: String, library: PromptLibrary) async throws -> PromptLibrary.Asset {
        let key = library.root.path + ":" + library.catalog.revision + ":" + path
        if var hit = cached[key] { clock &+= 1; hit.access = clock; cached[key] = hit; return hit.asset }
        if let task = pending[key] { return try await task.value }
        let queue = queue
        let task = Task<PromptLibrary.Asset, Error> {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation { continuation.resume(with: Result { try library.asset(path) }) }
            }
        }
        pending[key] = task
        do {
            let asset = try await task.value; pending[key] = nil; clock &+= 1
            cached[key] = Cached(asset: asset, access: clock)
            if cached.count > 24, let oldest = cached.min(by: { $0.value.access < $1.value.access })?.key { cached[oldest] = nil }
            return asset
        } catch { pending[key] = nil; throw error }
    }
}

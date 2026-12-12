import PiKit
import Foundation
import CryptoKit

/// Read-only recipes and preview assets packaged with the app. The model uses
/// the corresponding Pi skill; the gallery never executes recipe content.
struct CreativeLibrary {
    struct Title: Codable { let zh: String; let en: String }
    struct Entry: Codable, Identifiable {
        let id: String
        let family: String
        let title: Title
        let category: String
        let categoryTitle: Title
        let cardName: String
        let styleKey: String
        let recipe: String
        let demos: [String]
        let video: String
        let poster: String
        let duration: Double
        let width: Int
        let height: Int
        let description: Title?
        let detailVideo: String?
        let sourceWidth: Int?
        let sourceHeight: Int?
        let detailWidth: Int?
        let detailHeight: Int?

        var skillName: String {
            switch family {
            case "shotcraft": "plaude-desktop:video-shotcraft"
            case "mg": "plaude-desktop:mg-styles-15"
            case "remocn": "plaude-desktop:remocn"
            default: ""
            }
        }
        var prompt: String {
            let selection: String
            switch family {
            case "shotcraft": selection = "镜头卡：\(cardName)；样式：\(styleKey)。"
            case "remocn": selection = "Remocn 组件：\(title.zh)（\(styleKey)）。"
            default: selection = "MG 风格：\(title.zh)（\(styleKey)）。"
            }
            return """
            请按我在产物页选择的效果制作可编辑动画。使用 Pi 技能 `\(skillName)`。
            \(selection)
            先读取技能内 `\(recipe)`，并读取对应参考源码：\(demos.map { "`" + $0 + "`" }.joined(separator: "、"))。
            保留这款效果的运动语言，使用我的内容、品牌与素材适配。配方和示例只作为制作参考；沿用当前会话的授权与工具规则。自主完成制作和实际渲染检查，交付可编辑源码、本地预览及 MP4；如缺少依赖或素材，说明实际缺少的内容。不要把演示片冒充我的成片，不自动发布到外部平台。

            内容与要求：
            """
        }
    }
    struct Catalog: Codable {
        let version: Int
        let revision: String
        let entries: [Entry]
        let files: [String: String]
        var snapshot: [String: Any] {
            let data = try? JSONEncoder().encode(entries)
            let values = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? []
            return ["revision": revision, "entries": values, "error": ""]
        }
        func entry(_ id: String) -> Entry? { entries.first { $0.id == id } }
    }
    enum LibraryError: Error { case invalidCatalog, invalidAsset }
    struct Asset {
        let bytes: Data
        let mime: String
    }
    let root: URL
    let catalog: Catalog

    static let shared: Result<CreativeLibrary, Error> = Result {
        let resources = Bundle.main.resourceURL!.appendingPathComponent("ChatSurface/creative")
        let source = PlaudeEdition.resourceRoot
        let root = FileManager.default.fileExists(atPath: resources.path) ? resources : source.appendingPathComponent(".build/ChatSurface/creative")
        return try CreativeLibrary(root: root)
    }

    init(root: URL) throws {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        let file = self.root.appendingPathComponent("catalog.json")
        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 2 * 1024 * 1024 else { throw LibraryError.invalidCatalog }
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
        guard catalog.version == 1, catalog.revision.range(of: "^[a-f0-9]{16,64}$", options: .regularExpression) != nil,
              !catalog.entries.isEmpty, catalog.entries.count <= 1000,
              Set(catalog.entries.map(\.id)).count == catalog.entries.count,
              catalog.files.allSatisfy({ Self.safePath($0.key) && $0.value.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil }) else { throw LibraryError.invalidCatalog }
        for entry in catalog.entries {
            let component = entry.family == "remocn"
            let prefix = component ? "content/docs/" : entry.family == "shotcraft" ? "references/shots/" : "prompts/"
            guard ["shotcraft", "mg", "remocn"].contains(entry.family), entry.id == entry.family + ":" + entry.styleKey,
                  entry.styleKey.range(of: "^[a-z0-9][a-z0-9-]{0,119}$", options: .regularExpression) != nil,
                  !entry.title.zh.isEmpty, !entry.title.en.isEmpty,
                  Self.safePath(entry.recipe), entry.recipe.hasPrefix(prefix), entry.recipe.hasSuffix(component ? ".mdx" : ".md"),
                  !entry.demos.isEmpty, entry.demos.allSatisfy({ Self.safePath($0) && (component ? $0.hasPrefix("registry/") && $0.hasSuffix(".tsx") : $0.hasPrefix("demos/")) }),
                  Self.safePath(entry.video), entry.video.hasPrefix("media/" + entry.family + "/"), entry.video.hasSuffix(".mp4"),
                  Self.safePath(entry.poster), entry.poster.hasPrefix("posters/" + entry.family + "/"), entry.poster.hasSuffix(".jpg"),
                  catalog.files[entry.video] != nil, catalog.files[entry.poster] != nil,
                  entry.width > 0, entry.width <= 3840, entry.height > 0, entry.height <= 3840,
                  entry.duration.isFinite, entry.duration > 0, entry.duration <= 600 else { throw LibraryError.invalidCatalog }
            if let detail = entry.detailVideo {
                guard detail == "media/\(entry.family)/\(entry.styleKey)-hd.mp4", Self.safePath(detail), catalog.files[detail] != nil else { throw LibraryError.invalidCatalog }
            }
        }
        self.catalog = catalog
    }

    static func safePath(_ path: String) -> Bool {
        !path.isEmpty && path.utf8.count < 500 && !path.contains("\\") && !path.contains("%") && !path.contains(":") &&
        !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) &&
        path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    func asset(_ path: String) throws -> Asset {
        guard Self.safePath(path), let expected = catalog.files[path],
              catalog.entries.contains(where: { $0.video == path || $0.poster == path || $0.detailVideo == path }) else { throw LibraryError.invalidAsset }
        let file = root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"),
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              let size = values.fileSize, size > 0, size < 32 * 1024 * 1024 else { throw LibraryError.invalidAsset }
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        guard SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == expected else { throw LibraryError.invalidAsset }
        return Asset(bytes: bytes, mime: path.hasSuffix(".mp4") ? "video/mp4" : "image/jpeg")
    }
}

/// One shared, bounded utility pipeline for immutable preview bytes. Neither
/// filesystem reads nor SHA verification run on WKWebView's main-thread owner.
/// Multiple AVFoundation ranges awaiting one movie share its single read.
actor CreativeMediaLoader {
    static let shared = CreativeMediaLoader()
    struct ReadEvidence: Codable {
        let path: String
        let queueMilliseconds: Double
        let readAndVerifyMilliseconds: Double
        let mainThread: Bool
    }
    struct Evidence: Codable {
        let diskLoads: Int
        let cacheHits: Int
        let coalescedLoads: Int
        let cachedMovies: Int
        let cachedPosters: Int
        let maximumWorkers: Int
        let mainThreadReads: Int
        let reads: [ReadEvidence]
    }
    private struct Loaded {
        let asset: CreativeLibrary.Asset
        let evidence: ReadEvidence
    }
    private struct Cached { let asset: CreativeLibrary.Asset; var access: UInt64 }
    private final class Activity: @unchecked Sendable {
        let lock = NSLock()
        var active = 0, maximum = 0, mainReads = 0
        func begin() {
            lock.lock(); defer { lock.unlock() }
            active += 1; maximum = max(maximum, active)
            if Thread.isMainThread { mainReads += 1 }
        }
        func finish() { lock.lock(); defer { lock.unlock() }; active -= 1 }
        func snapshot() -> (maximum: Int, mainReads: Int) {
            lock.lock(); defer { lock.unlock() }; return (maximum, mainReads)
        }
    }
    private let queue: OperationQueue
    private let readAsset: @Sendable (CreativeLibrary, String) throws -> CreativeLibrary.Asset
    private let activity = Activity()
    private var pending: [String: Task<Loaded, Error>] = [:]
    private var cached: [String: Cached] = [:]
    private var access: UInt64 = 0
    private var diskLoads = 0, cacheHits = 0, coalescedLoads = 0
    private var reads: [ReadEvidence] = []

    init(readAsset: @escaping @Sendable (CreativeLibrary, String) throws -> CreativeLibrary.Asset = { try $0.asset($1) }) {
        self.readAsset = readAsset
        queue = OperationQueue()
        queue.name = "Plaude creative media verification"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
    }

    func asset(_ path: String, library: CreativeLibrary) async throws -> CreativeLibrary.Asset {
        let key = library.root.path + ":" + library.catalog.revision + ":" + path
        if var hit = cached[key] {
            cacheHits += 1; access &+= 1; hit.access = access; cached[key] = hit
            return hit.asset
        }
        if let read = pending[key] { coalescedLoads += 1; return try await read.value.asset }
        let queue = queue, activity = activity, readAsset = readAsset, enqueued = ProcessInfo.processInfo.systemUptime
        let read = Task<Loaded, Error> {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation {
                    activity.begin(); defer { activity.finish() }
                    let began = ProcessInfo.processInfo.systemUptime
                    do {
                        let asset = try readAsset(library, path)
                        continuation.resume(returning: Loaded(asset: asset, evidence: .init(path: path,
                            queueMilliseconds: (began - enqueued) * 1000,
                            readAndVerifyMilliseconds: (ProcessInfo.processInfo.systemUptime - began) * 1000,
                            mainThread: Thread.isMainThread)))
                    } catch { continuation.resume(throwing: error) }
                }
            }
        }
        diskLoads += 1; pending[key] = read
        do {
            let loaded = try await read.value
            pending[key] = nil; access &+= 1
            cached[key] = Cached(asset: loaded.asset, access: access)
            let movie = loaded.asset.mime == "video/mp4", limit = movie ? 4 : 16
            let family = cached.filter { ($0.value.asset.mime == "video/mp4") == movie }
            if family.count > limit, let oldest = family.min(by: { $0.value.access < $1.value.access })?.key { cached[oldest] = nil }
            if reads.count < 32 { reads.append(loaded.evidence) }
            return loaded.asset
        } catch { pending[key] = nil; throw error }
    }

    func evidence() -> Evidence {
        let workers = activity.snapshot()
        return .init(diskLoads: diskLoads, cacheHits: cacheHits, coalescedLoads: coalescedLoads,
                     cachedMovies: cached.values.filter { $0.asset.mime == "video/mp4" }.count,
                     cachedPosters: cached.values.filter { $0.asset.mime != "video/mp4" }.count,
                     maximumWorkers: workers.maximum, mainThreadReads: workers.mainReads, reads: reads)
    }
}

struct CreativeUseRequest: Decodable {
    let id: String
    let revision: String
    let requestID: String
    static func decode(_ value: String) -> Self? {
        guard value.utf8.count <= 1024, let bytes = value.data(using: .utf8),
              let request = try? JSONDecoder().decode(Self.self, from: bytes),
              UUID(uuidString: request.requestID) != nil, !request.id.isEmpty, request.id.utf8.count <= 150 else { return nil }
        return request
    }
}

struct CreativeUseReceipt {
    let id: String
    let requestID: String
    let status: String
    let error: String
    var snapshot: [String: String] { ["id": id, "requestID": requestID, "status": status, "error": error] }
}

/// RFC 9110 single byte ranges. Multipart and malformed ranges are rejected;
/// clipping the final byte supports WebKit's initial metadata request.
enum CreativeByteRange {
    static func parse(_ header: String?, count: Int) -> Range<Int>? {
        guard count > 0 else { return nil }
        guard let header else { return 0..<count }
        guard header.hasPrefix("bytes="), !header.contains(",") else { return nil }
        let fields = header.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard fields.count == 2, fields.allSatisfy({ $0.allSatisfy({ $0.isASCII && $0.isNumber }) }) else { return nil }
        if fields[0].isEmpty {
            guard let length = Int(fields[1]), length > 0 else { return nil }
            return max(0, count - length)..<count
        }
        guard let start = Int(fields[0]), start >= 0, start < count else { return nil }
        if fields[1].isEmpty { return start..<count }
        guard let end = Int(fields[1]), end >= start else { return nil }
        return start..<(min(end, count - 1) + 1)
    }
}

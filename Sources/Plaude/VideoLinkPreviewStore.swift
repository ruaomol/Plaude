import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct VideoLinkPreview: Sendable, Equatable {
    let title: String
    let detail: String
    let thumbnail: Data?
}

@MainActor final class VideoLinkPreviewStore: ObservableObject {
    @Published private(set) var revision = 0
    private struct Entry {
        let preview: VideoLinkPreview?
        let expires: Date
    }
    private let loader: VideoLinkPreviewLoader
    private var entries: [String: Entry] = [:]
    private var inFlight: [String: Task<Void, Never>] = [:]

    init(loader: VideoLinkPreviewLoader = VideoLinkPreviewLoader()) {
        self.loader = loader
    }

    func preview(for link: VideoLink) -> VideoLinkPreview? {
        entries[link.id]?.preview
    }

    func load(_ link: VideoLink) async {
        guard link.target != .file, !Task.isCancelled,
              entries[link.id].map({ $0.expires <= .now }) ?? true else { return }
        if let task = inFlight[link.id] {
            await task.value
            return
        }
        guard inFlight.count < 8 else { return }
        let task = Task(priority: .utility) { [weak self, loader] in
            let preview = await loader.load(link)
            guard let self else { return }
            self.inFlight[link.id] = nil
            if self.entries.count >= 48,
               let oldest = self.entries.min(by: { $0.value.expires < $1.value.expires })?.key {
                self.entries[oldest] = nil
            }
            self.entries[link.id] = Entry(preview: preview, expires: .now.addingTimeInterval(preview == nil ? 45 : 1800))
            self.revision &+= 1
        }
        inFlight[link.id] = task
        await task.value
    }
}

/// Fetches metadata and raster thumbnails from video-provider endpoints only.
/// Loading a card never runs a site document or sends the draft to a service.
actor VideoLinkPreviewLoader {
    private struct BilibiliResponse: Decodable {
        struct Video: Decodable {
            struct Owner: Decodable { let name: String? }
            let title: String
            let pic: String?
            let duration: Int?
            let owner: Owner?
        }
        let code: Int
        let data: Video?
    }

    private struct YouTubeResponse: Decodable {
        let title: String
        let author_name: String?
        let thumbnail_url: String?
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let session: URLSession
    private static let bilibiliReferer = "https://www.bilibili.com/"

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 9
        configuration.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Safari/605.1.15"
        ]
        session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }
    deinit { session.invalidateAndCancel() }

    func load(_ link: VideoLink) async -> VideoLinkPreview? {
        do {
            switch link.target {
            case .bilibiliBV(let key):
                return try await bilibili(parameter: "bvid", value: key)
            case .bilibiliAV(let key):
                return try await bilibili(parameter: "aid", value: key)
            case .bilibiliShort(let code):
                switch try await expandBilibiliShortLink(code) {
                case .bilibiliBV(let key): return try await bilibili(parameter: "bvid", value: key)
                case .bilibiliAV(let key): return try await bilibili(parameter: "aid", value: key)
                default: return nil
                }
            case .youtube(let id):
                return try await youtube(id)
            case .file:
                return nil
            }
        } catch { return nil }
    }

    private func bilibili(parameter: String, value: String) async throws -> VideoLinkPreview? {
        var endpoint = URLComponents(string: "https://api.bilibili.com/x/web-interface/view")!
        endpoint.queryItems = [URLQueryItem(name: parameter, value: value)]
        // Series metadata can make the response larger than a single video's metadata.
        let data = try await download(endpoint.url!, limit: 4 * 1024 * 1024, accept: "application/json",
                                      referer: Self.bilibiliReferer)
        let response = try JSONDecoder().decode(BilibiliResponse.self, from: data)
        guard response.code == 0, let video = response.data else { return nil }
        let title = Self.caption(video.title, limit: 240)
        guard !title.isEmpty else { return nil }
        let detail = [Self.caption(video.owner?.name, limit: 100), Self.duration(video.duration)]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let cover = Self.coverURL(video.pic, provider: .bilibili)
        return VideoLinkPreview(title: title, detail: detail, thumbnail: await thumbnail(cover, referer: Self.bilibiliReferer))
    }

    private func youtube(_ id: String) async throws -> VideoLinkPreview? {
        var endpoint = URLComponents(string: "https://www.youtube.com/oembed")!
        endpoint.queryItems = [URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=" + id),
                               URLQueryItem(name: "format", value: "json")]
        let data = try await download(endpoint.url!, limit: 128 * 1024, accept: "application/json")
        let video = try JSONDecoder().decode(YouTubeResponse.self, from: data)
        let title = Self.caption(video.title, limit: 240)
        guard !title.isEmpty else { return nil }
        let cover = Self.coverURL(video.thumbnail_url, provider: .youtube, id: id)
        return VideoLinkPreview(title: title, detail: Self.caption(video.author_name, limit: 100),
                                thumbnail: await thumbnail(cover))
    }

    private func expandBilibiliShortLink(_ code: String) async throws -> VideoLink.Target? {
        var next = code
        var visited: Set<String> = []
        for _ in 0..<3 {
            guard visited.insert(next).inserted,
                  let url = URL(string: "https://b23.tv/" + next) else { return nil }
            let (bytes, response) = try await session.bytes(from: url)
            bytes.task.cancel()
            guard let redirect = response as? HTTPURLResponse,
                  [301, 302, 303, 307, 308].contains(redirect.statusCode),
                  let location = redirect.value(forHTTPHeaderField: "Location"),
                  let target = URL(string: location, relativeTo: url)?.absoluteURL,
                  let link = VideoLink(url: target) else { return nil }
            switch link.target {
            case .bilibiliBV, .bilibiliAV: return link.target
            case .bilibiliShort(let code): next = code
            default: return nil
            }
        }
        return nil
    }

    static func coverURL(_ raw: String?, provider: VideoLink.Provider, id: String = "") -> URL? {
        guard let raw, raw.utf8.count <= 2048, var parts = URLComponents(string: raw),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), parts.port == nil, parts.user == nil, parts.password == nil else { return nil }
        let path = parts.path
        guard !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        switch provider {
        case .bilibili:
            guard (host == "hdslb.com" || host.hasSuffix(".hdslb.com")), path.hasPrefix("/bfs/") else { return nil }
        case .youtube:
            guard host == "i.ytimg.com", path.hasPrefix("/vi/" + id + "/") else { return nil }
        case .file:
            return nil
        }
        parts.scheme = "https"
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    private static func caption(_ text: String?, limit: Int) -> String {
        guard let text else { return "" }
        let cleaned = String(text.unicodeScalars.prefix(4096).filter { !CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) })
        let words = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(words.prefix(limit))
    }

    private static func duration(_ seconds: Int?) -> String {
        guard let seconds, (1...604_800).contains(seconds) else { return "" }
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func download(_ url: URL, limit: Int, accept: String, referer: String? = nil) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              response.url == url, response.expectedContentLength <= limit else { throw URLError(.badServerResponse) }
        let mime = response.mimeType?.lowercased() ?? ""
        guard accept == "application/json" ? mime == "application/json" : mime.hasPrefix("image/") else {
            throw URLError(.cannotDecodeContentData)
        }
        var body = Data()
        body.reserveCapacity(Int(max(0, response.expectedContentLength)))
        for try await byte in bytes {
            guard body.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            if body.count.isMultiple(of: 8192) { try Task.checkCancellation() }
            body.append(byte)
        }
        return body
    }

    private func thumbnail(_ url: URL?, referer: String? = nil) async -> Data? {
        guard let url, let bytes = try? await download(url, limit: 4 * 1024 * 1024, accept: "image/*", referer: referer),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0, width <= 32_000_000 / height,
              let decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512
              ] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(encoder, decoded, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(encoder) && output.length <= 256 * 1024 ? output as Data : nil
    }
}

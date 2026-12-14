import AppKit
import Foundation

/// Queries Apple's public storefront metadata and hands a validated item link to Music.
@MainActor
final class PiriAppleMusicCatalog {
    enum Kind: String, Sendable {
        case song, album, artist, playlist

        fileprivate var searchEntity: String? {
            switch self {
            case .song: "song"
            case .album: "album"
            case .artist: "musicArtist"
            case .playlist: nil
            }
        }
    }

    struct Item: Equatable, Identifiable, Sendable {
        let id: String
        let kind: Kind
        let title: String
        let artist: String?
        let album: String?
        let url: URL
        let storefront: String
        let metadataStorefront: String

        var displayName: String {
            [title, artist].compactMap { $0 }.joined(separator: " · ")
        }
    }

    enum Failure: LocalizedError {
        case invalidQuery, invalidStorefront, playlistNeedsLink, invalidLink, unavailable, openFailed

        var errorDescription: String? {
            switch self {
            case .invalidQuery: "请提供歌名、专辑名或艺人名。"
            case .invalidStorefront: "请使用两个字母的 Apple Music 地区代码，例如 CN 或 JP。"
            case .playlistNeedsLink: "可以打开本机资料库中的歌单，或使用明确的 Apple Music 歌单链接。"
            case .invalidLink: "请提供有效的 Apple Music 曲目、专辑、艺人或歌单链接。"
            case .unavailable: "Apple Music 暂时未返回可用的目录数据。"
            case .openFailed: "macOS 未能将此条目交给「音乐」App。"
            }
        }
    }

    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 5
            configuration.timeoutIntervalForResource = 8
            self.session = URLSession(configuration: configuration)
        }
    }

    func search(_ query: String, kind: Kind, artist: String? = nil, storefront: String? = nil) async throws -> [Item] {
        let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...160).contains(title.count), !Self.normalized(title).isEmpty else { throw Failure.invalidQuery }
        guard let entity = kind.searchEntity else { throw Failure.playlistNeedsLink }
        let country = try Self.storefront(storefront)
        let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        let term = [title, artist].compactMap { $0 }.joined(separator: " ")

        let lookupStores = country == "cn" ? ["hk", "us"] : [country]
        for lookup in lookupStores {
            let records = try await fetch(term: term, entity: entity, storefront: lookup)
            try Task.checkCancellation()
            let items = Self.items(from: records, kind: kind, title: title, artist: artist,
                                   storefront: country, metadataStorefront: lookup)
            if !items.isEmpty { return items }
        }
        return []
    }

    /// Opening a catalog link does not guarantee startup or subscription playback.
    func open(_ item: Item, activates: Bool = false, valid: () -> Bool) async throws {
        try await openLink(item.url, activates: activates, verifyStorefront: item.metadataStorefront != item.storefront,
                           valid: valid)
    }

    func openLink(_ url: URL, activates: Bool = false, valid: () -> Bool) async throws {
        try await openLink(url, activates: activates, verifyStorefront: false, valid: valid)
    }

    private func openLink(_ url: URL, activates: Bool, verifyStorefront: Bool, valid: () -> Bool) async throws {
        guard valid(), !Task.isCancelled else { throw CancellationError() }
        guard let canonical = Self.itemURL(url) else { throw Failure.invalidLink }
        if verifyStorefront {
            var request = URLRequest(url: canonical, timeoutInterval: 4)
            request.httpMethod = "HEAD"
            let (_, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse, response.statusCode == 200,
                  let redirected = response.url.flatMap({ Self.itemURL($0) }),
                  Self.itemIdentity(redirected) == Self.itemIdentity(canonical) else { throw Failure.unavailable }
        }
        guard valid(), !Task.isCancelled else { throw CancellationError() }
        guard let music = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music"),
              var native = URLComponents(url: canonical, resolvingAgainstBaseURL: false) else {
            throw Failure.openFailed
        }
        native.scheme = "music"
        guard let nativeURL = native.url else { throw Failure.invalidLink }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = activates
        configuration.addsToRecentItems = false
        let application = try await NSWorkspace.shared.open([nativeURL], withApplicationAt: music, configuration: configuration)
        guard application.bundleIdentifier == "com.apple.Music" else { throw Failure.openFailed }
    }

    private func fetch(term: String, entity: String, storefront: String) async throws -> [Record] {
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = "itunes.apple.com"
        endpoint.path = "/search"
        endpoint.queryItems = [
            .init(name: "term", value: term),
            .init(name: "country", value: storefront),
            .init(name: "media", value: "music"),
            .init(name: "entity", value: entity),
            .init(name: "limit", value: "18")
        ]
        guard let url = endpoint.url else { throw Failure.invalidQuery }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let payload = try? JSONDecoder().decode(Results.self, from: data) else { throw Failure.unavailable }
        return payload.results
    }

    private static func storefront(_ raw: String?) throws -> String {
        let value = (raw ?? Locale.current.region?.identifier ?? "US")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard value.utf8.count == 2, value.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            if raw == nil { return "us" }
            throw Failure.invalidStorefront
        }
        return value
    }

    fileprivate struct Record: Decodable {
        let wrapperType, kind, trackName, collectionName, artistName: String?
        let trackId, collectionId, artistId: Int64?
        let trackViewUrl, collectionViewUrl, artistLinkUrl, artistViewUrl: URL?
    }

    private struct Results: Decodable { let results: [Record] }

    private static func items(from records: [Record], kind: Kind, title: String, artist: String?,
                              storefront: String, metadataStorefront: String) -> [Item] {
        let targetName = normalized(title)
        let targetArtist = artist.map(normalized)
        var seen = Set<String>()
        var items: [Item] = []
        for record in records {
            let entry: (Int64?, String?, URL?)
            switch kind {
            case .song where record.wrapperType == "track" && record.kind == "song":
                entry = (record.trackId, record.trackName, record.trackViewUrl)
            case .album where record.wrapperType == "collection":
                entry = (record.collectionId, record.collectionName, record.collectionViewUrl)
            case .artist where record.wrapperType == "artist":
                entry = (record.artistId, record.artistName, record.artistLinkUrl ?? record.artistViewUrl)
            default:
                continue
            }
            guard let itemID = entry.0, let itemName = entry.1, let sourceURL = entry.2,
                  let url = itemURL(sourceURL, storefront: storefront), let identity = itemIdentity(url),
                  identity.id == String(itemID), identity.kind == kind else { continue }
            let creditedArtist = kind == .artist ? nil : record.artistName
            if let targetArtist, !targetArtist.isEmpty,
               !matchesArtist(targetArtist, creditedArtist ?? itemName) { continue }
            let id = "\(kind.rawValue):\(itemID)"
            guard seen.insert(id).inserted else { continue }
            items.append(Item(id: id, kind: kind, title: itemName, artist: creditedArtist,
                              album: kind == .song ? record.collectionName : nil, url: url,
                              storefront: storefront, metadataStorefront: metadataStorefront))
        }
        return items.enumerated().sorted {
            let first = titleRank(normalized($0.element.title), target: targetName)
            let second = titleRank(normalized($1.element.title), target: targetName)
            return first == second ? $0.offset < $1.offset : first > second
        }.prefix(8).map(\.element)
    }

    private static func titleRank(_ candidate: String, target: String) -> Int {
        if candidate == target { return 3 }
        if candidate.hasPrefix(target), !target.isEmpty { return 2 }
        if target.contains(candidate), !candidate.isEmpty { return 1 }
        return 0
    }

    private static func matchesArtist(_ target: String, _ artist: String) -> Bool {
        if normalized(artist) == target { return true }
        let split = artist.replacingOccurrences(of: #"(?i)\s+(?:feat\.?|ft\.?|with|and|&|×)\s+|[,、]"#,
                                                with: "|", options: .regularExpression)
        return split.split(separator: "|").contains { normalized(String($0)) == target }
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                      locale: Locale(identifier: "en_US_POSIX"))
            .filter { $0.isLetter || $0.isNumber }
    }

    private struct Identity: Equatable {
        let storefront: String
        let kind: Kind
        let id: String
    }

    private static func itemIdentity(_ url: URL) -> Identity? {
        let segments = url.path.split(separator: "/")
        guard (3...4).contains(segments.count), let store = try? storefront(String(segments[0])),
              let last = segments.last else { return nil }
        let category = String(segments[1])
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let songValues = (components.queryItems ?? []).filter { $0.name == "i" }
        if !songValues.isEmpty {
            guard category == "album", songValues.count == 1, let songID = songValues[0].value,
                  isNumericID(songID), isNumericID(String(last)) else { return nil }
            return Identity(storefront: store, kind: .song, id: songID)
        }
        guard let kind = Kind(rawValue: category) else { return nil }
        let id = String(last)
        if kind == .playlist {
            guard id.hasPrefix("pl."), id.utf8.count <= 110,
                  id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }) else { return nil }
        } else if !isNumericID(id) {
            return nil
        }
        return Identity(storefront: store, kind: kind, id: id)
    }

    private static func isNumericID(_ value: String) -> Bool {
        (1...19).contains(value.utf8.count) && value.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Keeps only the item path and track ID, discarding affiliate URLs and every other query parameter.
    static func itemURL(_ url: URL, storefront: String? = nil) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(), ["music.apple.com", "itunes.apple.com"].contains(host),
              let scheme = components.scheme?.lowercased(), ["https", "http", "music", "musics"].contains(scheme),
              components.user == nil, components.password == nil, components.port == nil else { return nil }
        var path = components.path.split(separator: "/").map(String.init)
        guard (3...4).contains(path.count) else { return nil }
        if host == "itunes.apple.com", path[path.count - 1].hasPrefix("id") {
            path[path.count - 1].removeFirst(2)
        }
        if let storefront {
            guard let store = try? Self.storefront(storefront) else { return nil }
            path[0] = store
        }
        components.scheme = "https"
        components.host = "music.apple.com"
        components.path = "/" + path.joined(separator: "/")
        components.fragment = nil
        let tracks = (components.queryItems ?? []).filter { $0.name == "i" }
        components.queryItems = tracks.isEmpty ? nil : tracks
        guard let canonical = components.url, itemIdentity(canonical) != nil else { return nil }
        return canonical
    }
}

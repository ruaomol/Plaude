import Foundation

struct VideoLink: Identifiable, Hashable, Sendable {
    enum Provider: String, Sendable {
        case bilibili = "Bilibili"
        case youtube = "YouTube"
        case file = "Video"
    }

    enum Target: Hashable, Sendable {
        case bilibiliBV(String), bilibiliAV(String), bilibiliShort(String), youtube(String), file
    }

    let id: String
    let url: URL
    let provider: Provider
    let fallbackTitle: String
    let target: Target

    private static let videoExtensions: Set<String> = ["mp4", "webm", "mov", "m4v", "mkv", "m3u8"]
    private static let bilibiliHosts: Set<String> = ["bilibili.com", "www.bilibili.com", "m.bilibili.com"]
    private static let youtubeHosts: Set<String> = ["youtube.com", "www.youtube.com", "m.youtube.com"]
    private static let links = try! NSRegularExpression(
        pattern: #"https?://[^\s<>"'`，。！？；、（）【】《》「」『』]+"#,
        options: .caseInsensitive)
    private static let trailingPunctuation = CharacterSet(charactersIn: ").,;!?]}")

    init?(url: URL) {
        guard url.absoluteString.utf8.count <= 2048,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil else { return nil }
        let path = parts.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        self.url = url
        if Self.bilibiliHosts.contains(host), path.count == 2, path[0] == "video" {
            let key = path[1]
            provider = .bilibili
            if key.range(of: #"^BV[0-9A-Za-z]{10}$"#, options: .regularExpression) != nil {
                target = .bilibiliBV(key)
            } else if key.range(of: #"^av[1-9][0-9]{0,19}$"#, options: .regularExpression) != nil {
                target = .bilibiliAV(String(key.dropFirst(2)))
            } else { return nil }
            id = "bilibili:" + key
            fallbackTitle = key
        } else if host == "b23.tv", path.count == 1,
                  path[0].range(of: #"^[0-9A-Za-z]{4,24}$"#, options: .regularExpression) != nil {
            provider = .bilibili
            target = .bilibiliShort(path[0])
            id = "b23:" + path[0]
            fallbackTitle = "Bilibili"
        } else if Self.youtubeHosts.contains(host) || host == "youtu.be" {
            let key: String?
            if host == "youtu.be" {
                key = path.count == 1 ? path[0] : nil
            } else if path == ["watch"] {
                key = parts.queryItems?.first(where: { $0.name == "v" })?.value
            } else {
                key = path.count == 2 && ["shorts", "live", "embed"].contains(path[0]) ? path[1] : nil
            }
            guard let key, key.range(of: #"^[0-9A-Za-z_-]{11}$"#, options: .regularExpression) != nil else { return nil }
            provider = .youtube
            target = .youtube(key)
            id = "youtube:" + key
            fallbackTitle = key
        } else if Self.videoExtensions.contains(url.pathExtension.lowercased()) {
            provider = .file
            target = .file
            id = url.absoluteString
            fallbackTitle = String(url.lastPathComponent.prefix(180))
        } else {
            return nil
        }
    }

    static func inText(_ text: String) -> [Self] {
        guard text.contains("://") else { return [] }
        let bounded = String(text.prefix(128 * 1024))
        var seen: Set<String> = [], result: [Self] = []
        links.enumerateMatches(in: bounded, range: NSRange(bounded.startIndex..., in: bounded)) { match, _, stop in
            guard let match, let range = Range(match.range, in: bounded),
                  let link = candidate(in: bounded[range]), seen.insert(link.id).inserted else { return }
            result.append(link)
            if result.count == 4 { stop.pointee = true }
        }
        return result
    }

    private static func candidate(in text: Substring) -> Self? {
        let value = text.trimmingCharacters(in: trailingPunctuation)
        return URL(string: value).flatMap(Self.init(url:))
    }

    func ranges(in text: String) -> [NSRange] {
        Self.links.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text),
                  Self.candidate(in: text[range])?.id == id else { return nil }
            return NSRange(location: match.range.location, length: text[range].trimmingCharacters(in: Self.trailingPunctuation).utf16.count)
        }
    }
}

import Foundation

/// Collects referenced local resources while the imported HTML file is accessible.
enum PiriHTMLAttachmentAssets {
    static let fileExtensions: Set<String> = [
        "css", "js", "mjs", "avif", "bmp", "gif", "ico", "jpeg", "jpg", "png", "svg", "webp",
        "otf", "ttf", "woff", "woff2", "aac", "m4a", "mp3", "mp4", "ogg", "wav", "webm", "vtt"
    ]

    private static let allowedTags: Set<String> = [
        "audio", "image", "img", "input", "link", "script", "source", "track", "use", "video"
    ]
    private static let maxFiles = 48
    private static let maxReferences = 240
    private static let maxFileBytes = 8 * 1024 * 1024
    private static let maxTotalBytes = 20 * 1024 * 1024
    private static let htmlPattern = try! NSRegularExpression(
        pattern: #"<!--[\s\S]*?(?:-->|$)|(<(script|style)\b(?:[^"'<>]|"[^"]*"|'[^']*')*>)([\s\S]*?)(?:</\2\s*>|$)|(<([a-z][\w:-]*)\b(?:[^"'<>]|"[^"]*"|'[^']*')*>)"#,
        options: .caseInsensitive
    )
    private static let attributePattern = try! NSRegularExpression(
        pattern: #"\s+([\w:-]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?"#,
        options: .caseInsensitive
    )
    private static let cssPattern = try! NSRegularExpression(
        pattern: #"/\*[\s\S]*?(?:\*/|$)|\burl\(\s*(?:"([^"]*)"|'([^']*)'|([^\s)]+))\s*\)|@import\s+(?:"([^"]*)"|'([^']*)')"#,
        options: .caseInsensitive
    )

    static func isHTMLFileExtension(_ value: String) -> Bool {
        ["html", "htm"].contains(value.lowercased())
    }

    static func snapshot(html: String, from source: URL) -> [String: Data] {
        let root = source.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var queue = htmlReferences(html).map { (reference: $0, base: root) }
        var examined: Set<String> = []
        var assets: [String: Data] = [:]
        var totalBytes = 0
        var index = 0
        while index < queue.count, index < maxReferences, assets.count < maxFiles, !Task.isCancelled {
            let (reference, base) = queue[index]
            index += 1
            guard let url = localURL(reference, relativeTo: base, within: root), url.path.hasPrefix(rootPrefix) else { continue }
            let path = String(url.path.dropFirst(rootPrefix.count))
            guard !path.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
                  examined.insert(path).inserted,
                  url.resolvingSymlinksInPath().path == url.path,
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size <= maxFileBytes, size <= maxTotalBytes - totalBytes,
                  let file = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? file.close() }
            guard let bytes = try? file.read(upToCount: size + 1), bytes.count == size else { continue }
            assets[path] = bytes
            totalBytes += bytes.count

            if url.pathExtension.lowercased() == "css", let text = String(data: bytes, encoding: .utf8) {
                let base = url.deletingLastPathComponent()
                queue.append(contentsOf: cssReferences(text).prefix(maxReferences - queue.count).map { ($0, base) })
            }
        }
        return assets
    }

    private static func localURL(_ value: String, relativeTo directory: URL, within root: URL) -> URL? {
        let reference = value.replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: reference), parts.scheme == nil, parts.host == nil,
              !parts.path.contains("\\"),
              !parts.path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let isRootRelative = parts.path.hasPrefix("/")
        let base = isRootRelative ? root : directory
        let path = isRootRelative ? String(parts.path.dropFirst()) : parts.path
        let url = base.appendingPathComponent(path, isDirectory: false).standardizedFileURL
        return fileExtensions.contains(url.pathExtension.lowercased()) ? url : nil
    }

    private static func htmlReferences(_ html: String) -> [String] {
        var references: [String] = []
        htmlPattern.enumerateMatches(in: html, range: NSRange(html.startIndex..., in: html)) { match, _, stop in
            guard let match, let tag = capture(2, in: html, match) ?? capture(5, in: html, match),
                  let openingTag = capture(1, in: html, match) ?? capture(4, in: html, match) else { return }
            let name = tag.lowercased()
            let attributes = attributePattern.matches(in: openingTag, range: NSRange(openingTag.startIndex..., in: openingTag))
            for attribute in attributes {
                guard let key = capture(1, in: openingTag, attribute)?.lowercased(),
                      let value = (2...4).compactMap({ capture($0, in: openingTag, attribute) }).first else { continue }
                if key == "style" {
                    references.append(contentsOf: cssReferences(value))
                } else if allowedTags.contains(name), ["src", "href", "xlink:href", "poster"].contains(key) {
                    references.append(value)
                } else if allowedTags.contains(name), key == "srcset" {
                    references.append(contentsOf: value.split(separator: ",").compactMap { item in
                        item.split(whereSeparator: \.isWhitespace).first.map(String.init)
                    })
                }
                if references.count >= maxReferences { break }
            }
            if name == "style", let style = capture(3, in: html, match) {
                references.append(contentsOf: cssReferences(style))
            }
            if references.count >= maxReferences { stop.pointee = true }
        }
        return Array(references.prefix(maxReferences))
    }

    private static func cssReferences(_ css: String) -> [String] {
        var references: [String] = []
        cssPattern.enumerateMatches(in: css, range: NSRange(css.startIndex..., in: css)) { match, _, stop in
            guard let match, let reference = (1...5).compactMap({ capture($0, in: css, match) }).first else { return }
            references.append(reference)
            if references.count == maxReferences { stop.pointee = true }
        }
        return references
    }

    private static func capture(_ index: Int, in text: String, _ match: NSTextCheckingResult) -> String? {
        Range(match.range(at: index), in: text).map { String(text[$0]) }
    }
}

import Foundation
import CoreFoundation
import ImageIO
import UniformTypeIdentifiers

/// Only metadata is parsed. Remote HTML and scripts never enter the transcript.
struct LinkPreviewMetadata {
    var title = "", description = ""
    var imageURL: URL?, iconURL: URL?

    static func webpageURL(_ value: String, relativeTo base: URL? = nil) -> URL? {
        guard var components = URLComponents(url: URL(string: value, relativeTo: base)?.absoluteURL ?? URL(fileURLWithPath: "/"), resolvingAgainstBaseURL: true),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              let host = components.host, !host.isEmpty, components.user == nil, components.password == nil else { return nil }
        components.fragment = nil
        return components.url
    }

    init(html: String, url: URL) {
        // Ignore apparent tags embedded inside scripts/comments. A head-sized
        // input also avoids scanning a large document for presentation data.
        let head = html.range(of: "</head>", options: .caseInsensitive).map { String(html[..<$0.lowerBound]) } ?? html
        let clean = Self.replace(#"<!--[\s\S]*?-->|<script\b[^>]*>[\s\S]*?</script\s*>|<style\b[^>]*>[\s\S]*?</style\s*>"#, in: head, with: "")
        var metadata: [String:String] = [:]
        for tag in Self.matches(#"<meta\b(?:[^>"']|"[^"]*"|'[^']*')*>"#, in: clean) {
            let attributes = Self.attributes(tag)
            if let key = attributes["property"] ?? attributes["name"], let value = attributes["content"], metadata[key.lowercased()] == nil {
                metadata[key.lowercased()] = value
            }
        }
        title = Self.text(metadata["og:title"] ?? metadata["twitter:title"] ?? Self.matches(#"<title\b[^>]*>([\s\S]*?)</title\s*>"#, in: clean, group: 1).first ?? "", limit: 300)
        description = Self.text(metadata["og:description"] ?? metadata["twitter:description"] ?? metadata["description"] ?? "", limit: 600)
        let baseTag = Self.matches(#"<base\b(?:[^>"']|"[^"]*"|'[^']*')*>"#, in: clean).first
        let base = baseTag.flatMap { Self.attributes($0)["href"] }.flatMap { Self.webpageURL($0, relativeTo: url) } ?? url
        imageURL = ["og:image:secure_url", "og:image", "twitter:image", "twitter:image:src"].compactMap { metadata[$0] }.compactMap { Self.webpageURL($0, relativeTo: base) }.first
        for tag in Self.matches(#"<link\b(?:[^>"']|"[^"]*"|'[^']*')*>"#, in: clean) {
            let attributes = Self.attributes(tag), rel = (attributes["rel"] ?? "").lowercased().split(separator: " ")
            if rel.contains("icon"), let href = attributes["href"], let icon = Self.webpageURL(href, relativeTo: base) { iconURL = icon; break }
        }
        if iconURL == nil { iconURL = URL(string: "/favicon.ico", relativeTo: url)?.absoluteURL }
    }

    private static func matches(_ pattern: String, in value: String, group: Int = 0) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let string = value as NSString
        return regex.matches(in: value, range: NSRange(location: 0, length: string.length)).compactMap { match in
            let range = match.range(at: group)
            return range.location == NSNotFound ? nil : string.substring(with: range)
        }
    }
    private static func replace(_ pattern: String, in value: String, with replacement: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return value }
        return regex.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: replacement)
    }
    private static func attributes(_ tag: String) -> [String:String] {
        let pattern = #"([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        let string = tag as NSString
        var result: [String:String] = [:]
        for match in regex.matches(in: tag, range: NSRange(location: 0, length: string.length)) {
            let name = string.substring(with: match.range(at: 1)).lowercased()
            if let range = (2...4).map({ match.range(at: $0) }).first(where: { $0.location != NSNotFound }) { result[name] = entities(string.substring(with: range)) }
        }
        return result
    }
    private static func text(_ value: String, limit: Int) -> String {
        String(replace(#"\s+"#, in: entities(replace(#"<[^>]*>"#, in: value, with: " ")), with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }
    private static func entities(_ value: String) -> String {
        let named = ["amp":"&", "quot":"\"", "apos":"'", "lt":"<", "gt":">", "nbsp":" ", "hellip":"…", "ndash":"–", "mdash":"—", "copy":"©", "reg":"®", "trade":"™"]
        guard let regex = try? NSRegularExpression(pattern: #"&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);"#) else { return value }
        let original = value as NSString
        var result = value
        for match in regex.matches(in: value, range: NSRange(location: 0, length: original.length)).reversed() {
            let key = original.substring(with: match.range(at: 1))
            let number = key.hasPrefix("#x") ? UInt32(key.dropFirst(2), radix: 16) : key.hasPrefix("#") ? UInt32(key.dropFirst()) : nil
            let decoded = number.flatMap(UnicodeScalar.init).map(String.init) ?? named[key]
            if let decoded, let range = Range(match.range, in: result) { result.replaceSubrange(range, with: decoded) }
        }
        return result
    }
}

actor LinkPreviewLoader {
    private struct Cached { let data: [String:String], expires: Date }
    private var cache: [String:Cached] = [:]
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 6
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()
    deinit { session.invalidateAndCancel() }

    func load(_ value: String, didLoadMetadata: (@Sendable ([String:String]) async -> Void)? = nil) async -> [String:String] {
        guard let url = LinkPreviewMetadata.webpageURL(value) else { return ["unavailable":"true"] }
        let key = url.absoluteString
        if let cached = cache[key], cached.expires > .now { return cached.data }
        var result: [String:String] = [:]
        do {
            let (data, response) = try await download(url, limit: 768 * 1024, html: true)
            var encoding = String.Encoding.utf8
            if let charset = response.textEncodingName {
                let converted = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
                if converted != kCFStringEncodingInvalidId { encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(converted)) }
            }
            let html = String(data: data, encoding: encoding) ?? String(decoding: data, as: UTF8.self)
            let metadata = LinkPreviewMetadata(html: html, url: response.url ?? url)
            result["title"] = metadata.title
            result["description"] = metadata.description
            var initial = result
            initial["pending"] = "true"
            if metadata.imageURL != nil { initial["imagePending"] = "true" }
            await didLoadMetadata?(initial)
            // Both images load in parallel and are decoded to small static images.
            async let image = imageData(metadata.imageURL, pixels: 960)
            async let icon = imageData(metadata.iconURL, pixels: 48)
            result["image"] = await image
            result["icon"] = await icon
            try Task.checkCancellation()
        } catch {
            if Task.isCancelled { return ["unavailable":"true"] }
            result = ["unavailable":"true"]
        }
        cache = cache.filter { $0.value.expires > .now }
        if cache.count >= 48, let oldest = cache.min(by: { $0.value.expires < $1.value.expires })?.key { cache.removeValue(forKey: oldest) }
        cache[key] = Cached(data: result, expires: .now.addingTimeInterval(result["unavailable"] == nil ? 1800 : 30))
        return result
    }

    private func download(_ url: URL, limit: Int, html: Bool) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.setValue(html ? "text/html,application/xhtml+xml" : "image/*", forHTTPHeaderField: "Accept")
        request.setValue("Plaude/0.1 LinkPreview", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              let final = response.url, LinkPreviewMetadata.webpageURL(final.absoluteString) != nil else { throw URLError(.badServerResponse) }
        let mime = response.mimeType?.lowercased() ?? ""
        guard html ? ["text/html", "application/xhtml+xml"].contains(mime) : mime.hasPrefix("image/") || mime == "application/octet-stream" else { throw URLError(.cannotDecodeContentData) }
        if !html && response.expectedContentLength > limit { throw URLError(.dataLengthExceedsMaximum) }
        var data = Data(); data.reserveCapacity(min(limit, max(0, Int(response.expectedContentLength))))
        for try await byte in bytes {
            if data.count >= limit { if html { break }; throw URLError(.dataLengthExceedsMaximum) }
            if data.count % 8192 == 0 { try Task.checkCancellation() }
            data.append(byte)
        }
        return (data, response)
    }

    private func imageData(_ url: URL?, pixels: Int) async -> String? {
        guard let url, !Task.isCancelled, let (data, _) = try? await download(url, limit: 4 * 1024 * 1024, html: false), !Task.isCancelled,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways:true, kCGImageSourceThumbnailMaxPixelSize:pixels, kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else { return nil }
        let output = NSMutableData()
        let type = pixels > 48 ? UTType.jpeg : UTType.png
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality:0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination), output.length < 1024 * 1024 else { return nil }
        return "data:\(type.preferredMIMEType!);base64," + (output as Data).base64EncodedString()
    }
}

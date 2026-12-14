import Foundation
import CryptoKit

struct PiCommunityCatalog: Decodable, Sendable {
    enum Kind: String, CaseIterable, Decodable, Sendable {
        case skill, extensionTool = "extension", prompt, theme
    }

    struct Package: Decodable, Identifiable, Sendable {
        var id: String { name }
        var displayDescription: String { description.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let name, description, author: String
        let types: [Kind]
        let downloads, updatedAt: Int

        /// Only the validated name selects a package; never consume a URL,
        /// command, or repository location supplied by the catalog.
        var npmURL: URL? {
            guard PiCommunityCatalog.validName(name) else { return nil }
            return URL(string: "https://www.npmjs.com/package/" + name)
        }
    }

    struct Page: Sendable {
        let rows: [Package]
        let number, totalPages, totalRows: Int
    }

    private static let limit = 4 * 1_024 * 1_024
    private static let endpoint = URL(string: "https://raw.githubusercontent.com/Jaxton07/pi-package-catalog/main/catalog-v1.json")!
    static let cacheURL = URL.cachesDirectory.appendingPathComponent("Plaude/PiCommunityCatalog/catalog-v1.json")
    private static let seedDigest = "b9bdf09e3d97d56f0564c19f2405485f81bec727dd85b2bb3e70039f1f0c9b05"
    private static let packagePattern = try! NSRegularExpression(pattern: #"^(?:@[a-z0-9][a-z0-9._~-]*/)?[a-z0-9][a-z0-9._~-]*$"#)
    private static let bidiControls = CharacterSet(charactersIn: "\u{061C}\u{200E}\u{200F}\u{202A}\u{202B}\u{202C}\u{202D}\u{202E}\u{2066}\u{2067}\u{2068}\u{2069}")

    let schemaVersion: Int
    let source, generatedAt: String
    let total: Int
    let packages: [Package]
    var date: Date {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.date(from: generatedAt) ?? .distantPast
    }

    enum Failure: Error { case invalid, backwards, transport }

    static func validName(_ name: String) -> Bool {
        guard (1...214).contains(name.utf8.count), name.utf8.allSatisfy({ $0 < 128 }) else { return false }
        let range = NSRange(name.startIndex..., in: name)
        return packagePattern.firstMatch(in: name, range: range)?.range == range
    }

    private static func plain(_ s: String, limit: Int, multiline: Bool = false) -> Bool {
        s.utf8.count <= limit && s.unicodeScalars.allSatisfy { scalar in
            let value = scalar.value
            if bidiControls.contains(scalar) { return false }
            if value < 32 || (127...159).contains(value) { return multiline && [9, 10, 13].contains(value) }
            return !CharacterSet.controlCharacters.contains(scalar) || [0x200C, 0x200D].contains(value)
        }
    }

    static func decode(_ bytes: Data, now: Date = .now) throws -> Self {
        guard !bytes.isEmpty, bytes.count <= limit else { throw Failure.invalid }
        let snapshot = try JSONDecoder().decode(Self.self, from: bytes)
        guard snapshot.schemaVersion == 1, snapshot.source == "https://pi.dev/packages",
              snapshot.total == snapshot.packages.count, (1...20_000).contains(snapshot.total),
              snapshot.generatedAt.utf8.count <= 32,
              snapshot.generatedAt.hasSuffix("Z"),
              snapshot.date > Date(timeIntervalSince1970: 1_700_000_000),
              snapshot.date.timeIntervalSince(now) <= 86_400 else { throw Failure.invalid }
        var names = Set<String>()
        for row in snapshot.packages {
            guard validName(row.name), names.insert(row.name).inserted,
                  plain(row.author, limit: 180), plain(row.description, limit: 1_024, multiline: true),
                  row.types.count <= Kind.allCases.count, Set(row.types).count == row.types.count,
                  (0...Int(Int32.max)).contains(row.downloads), (0...4_102_444_800_000).contains(row.updatedAt)
            else { throw Failure.invalid }
        }
        return snapshot
    }

    func results(query raw: String, kind: Kind?, page: Int, sort: String = "relevance") -> Page {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(150).lowercased()
        let words = query.split(whereSeparator: \.isWhitespace)
        func rank(_ row: Package) -> Int {
            if row.name == query { return 0 }
            if row.name.hasPrefix(query) { return 1 }
            if row.name.contains(query) { return 2 }
            return 3
        }
        let items = packages.filter { row in
            guard kind.map(row.types.contains) ?? true else { return false }
            guard !words.isEmpty else { return true }
            let haystack = (row.name + " " + row.author + " " + row.description).lowercased()
            return words.allSatisfy(haystack.contains)
        }.map { (rank($0), $0) }.sorted { lhs, rhs in
            if sort == "name" { return lhs.1.name.localizedStandardCompare(rhs.1.name) == .orderedAscending }
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            if lhs.1.downloads != rhs.1.downloads { return lhs.1.downloads > rhs.1.downloads }
            return lhs.1.name < rhs.1.name
        }.map(\.1)
        let size = 24
        let totalPages = max(1, (items.count + size - 1) / size)
        let number = min(max(1, page), totalPages)
        return .init(rows: Array(items.dropFirst((number - 1) * size).prefix(size)),
                     number: number, totalPages: totalPages, totalRows: items.count)
    }

    enum Origin: Sendable { case bundled, cached }

    static func choose(seed: Data?, cached: Data?, now: Date = .now) throws -> (Self, Origin) {
        let initial = seed.flatMap { try? decode($0, now: now) }
        let saved = cached.flatMap { try? decode($0, now: now) }
        if let saved, initial.map({ saved.date >= $0.date }) ?? true { return (saved, .cached) }
        if let initial { return (initial, .bundled) }
        throw Failure.invalid
    }

    static func load(seed: URL, cache: URL) throws -> (Self, Origin) {
        let bundled = read(seed).flatMap { data -> Data? in
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            return digest == seedDigest ? data : nil
        }
        return try choose(seed: bundled, cached: read(cache))
    }

    private static func read(_ url: URL) -> Data? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: limit + 1), d.count <= limit else { return nil }
        return d
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func accept(_ data: Data, atLeast minimum: Date?, cache: URL, now: Date = .now) throws -> Self {
        let decoded = try decode(data, now: now)
        let current = read(cache).flatMap { try? decode($0, now: now) }
        if let newest = [minimum, current?.date].compactMap({ $0 }).max(), decoded.date < newest { throw Failure.backwards }
        try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: cache, options: .atomic)
        return decoded
    }

    static func refresh(atLeast minimum: Date?, cache: URL) async throws -> Self {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 18
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (stream, response) = try await session.bytes(from: endpoint)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == endpoint,
              http.expectedContentLength <= limit, ["application/json", "text/plain"].contains(http.mimeType ?? "")
        else { throw Failure.transport }
        var data = Data()
        data.reserveCapacity(max(0, min(Int(http.expectedContentLength), limit)))
        for try await byte in stream {
            guard data.count < limit else { throw Failure.invalid }
            data.append(byte)
        }
        try Task.checkCancellation()
        return try accept(data, atLeast: minimum, cache: cache)
    }
}

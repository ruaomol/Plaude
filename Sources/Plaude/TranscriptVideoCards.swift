import Foundation

/// Presentation of authored links and local covers for one WebKit document.
@MainActor final class TranscriptVideoCards {
    struct Message: Equatable {
        let id: String
        let text: String
    }
    struct Card: Equatable {
        let link: VideoLink
        let title: String
        let source: String
        let detail: String
        let cover: String
        let hasMetadata: Bool

        var wire: [String: Any] {
            ["id": link.id, "title": title, "source": source, "detail": detail,
             "url": link.url.absoluteString, "cover": cover, "needsPreview": !hasMetadata && link.provider != .file]
        }
    }
    struct Row: Equatable {
        let owner: String
        let cards: [Card]
        let prose: String

        var wire: [String: Any] {
            ["owner": owner, "cards": cards.map(\.wire), "prose": prose]
        }
    }
    private struct Body {
        let links: [VideoLink]
        let prose: String
    }
    private struct Cover {
        let url: String
        let bytes: Data
    }
    private var scope: String?
    private var owner = UUID().uuidString
    private var sources: [Message] = []
    private var parsed: [String: (text: String, body: Body)] = [:]
    private var rows: [String: Row] = [:]
    private var covers: [String: Cover] = [:]
    private var coverBytes: [String: Data] = [:]
    private var previewRevision: Int?

    func update(scope newScope: String, messages: [Message], previews: VideoLinkPreviewStore) -> [String: Row] {
        if scope != newScope {
            scope = newScope; owner = UUID().uuidString
            parsed = [:]; rows = [:]; covers = [:]; coverBytes = [:]; previewRevision = nil
        }
        guard sources != messages || previewRevision != previews.revision else { return rows }
        sources = messages; previewRevision = previews.revision
        var nextParsed: [String: (text: String, body: Body)] = [:]
        var nextRows: [String: Row] = [:]
        var nextCovers: [String: Cover] = [:]
        for message in messages {
            let body = parsed[message.id].flatMap { $0.text == message.text ? $0.body : nil } ?? Self.body(message.text)
            nextParsed[message.id] = (message.text, body)
            guard !body.links.isEmpty else { continue }
            let cards = body.links.map { link -> Card in
                let preview = previews.preview(for: link)
                var cover = ""
                if let bytes = preview?.thumbnail {
                    let asset = nextCovers[link.id] ?? covers[link.id].flatMap { $0.bytes == bytes ? $0 : nil }
                        ?? Cover(url: "plaude-chat://video-cover/\(UUID().uuidString).jpg", bytes: bytes)
                    nextCovers[link.id] = asset; cover = asset.url
                }
                let source = link.provider == .file ? link.url.host ?? link.provider.rawValue : link.provider.rawValue
                return Card(link: link, title: preview?.title ?? link.fallbackTitle, source: source,
                            detail: preview?.detail ?? "", cover: cover, hasMetadata: preview != nil)
            }
            nextRows[message.id] = Row(owner: owner, cards: cards, prose: body.prose)
        }
        parsed = nextParsed; rows = nextRows; covers = nextCovers
        coverBytes = Dictionary(uniqueKeysWithValues: nextCovers.values.map { ($0.url, $0.bytes) })
        return rows
    }

    func link(row: String, id: String, owner: String) -> VideoLink? {
        guard self.owner == owner else { return nil }
        return rows[row]?.cards.first { $0.link.id == id }?.link
    }

    func cover(_ url: URL) -> Data? { coverBytes[url.absoluteString] }

    func owns(_ scope: String) -> Bool { self.scope == scope }

    static func contains(_ link: VideoLink, in text: String) -> Bool {
        body(text).links.contains(link)
    }

    // Quoted text and code keep their literal content. All other edits are
    // confined to the display projection of the URLs represented by cards.
    private static func body(_ text: String) -> Body {
        guard text.contains("://") else { return Body(links: [], prose: text) }
        let source = text as NSString
        let literals = literalText.matches(in: text, range: NSRange(location: 0, length: source.length)).map(\.range)
        let candidateText = NSMutableString(string: text)
        for literal in literals.reversed() {
            candidateText.replaceCharacters(in: literal, with: "\n")
        }
        let links = VideoLink.inText(candidateText as String)
        let occurrences = links.compactMap { link -> (VideoLink, [NSRange])? in
            let ranges = link.ranges(in: text).filter { range in
                !literals.contains { NSIntersectionRange($0, range).length > 0 }
            }
            return ranges.isEmpty ? nil : (link, ranges)
        }
        guard !occurrences.isEmpty else { return Body(links: [], prose: text) }
        let edits = occurrences.flatMap { $0.1 }.flatMap { displayRemovals($0, in: source) }
        let visible = NSMutableString(string: text)
        var before = source.length
        for edit in edits.sorted(by: { $0.location > $1.location }) where NSMaxRange(edit) <= before {
            visible.deleteCharacters(in: edit)
            before = edit.location
        }
        return Body(links: occurrences.map { $0.0 }, prose: visible.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func displayRemovals(_ range: NSRange, in text: NSString) -> [NSRange] {
        let line = text.lineRange(for: range)
        var start = range.location
        var end = NSMaxRange(range)
        if start > line.location, end < NSMaxRange(line),
           text.character(at: start - 1) == 60, text.character(at: end) == 62 {
            start -= 1
            end += 1
        }
        if end < NSMaxRange(line), text.character(at: end) == 41,
           let label = linkLabel.firstMatch(in: text.substring(with: NSRange(location: line.location, length: start - line.location)),
                                            range: NSRange(location: 0, length: start - line.location)) {
            let opening = line.location + label.range.location
            let labelEnd = line.location + NSMaxRange(label.range(at: 1))
            return [NSRange(location: opening, length: 1), NSRange(location: labelEnd, length: end + 1 - labelEnd)]
        }
        if start > line.location, end < NSMaxRange(line),
           let closing = pairedWrapper[text.character(at: start - 1)], text.character(at: end) == closing {
            start -= 1
            end += 1
        }
        let prefix = text.substring(with: NSRange(location: line.location, length: start - line.location))
        let suffix = text.substring(with: NSRange(location: end, length: NSMaxRange(line) - end))
        let leading = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let trailing = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
        if leading.isEmpty, trailing.allSatisfy({ "，。！？；、,.!?;".contains($0) }) { return [line] }
        if prefix.last?.isWhitespace == true,
           suffix.first?.isWhitespace == true || suffix.first.map({ "，。！？；、,.!?;".contains($0) }) == true {
            start -= 1
        }
        return [NSRange(location: start, length: end - start)]
    }

    private static let literalText = try! NSRegularExpression(
        pattern: #"(?m)^ {0,3}>[^\r\n]*|^ {0,3}(`{3,}|~{3,})[^\r\n]*(?:\r?\n|$)[\s\S]*?(?:^ {0,3}\1[`~]*[ \t]*\r?$|\z)|(`+)(?!`)[^\r\n]*?(?<!`)\2(?!`)"#
    )
    private static let pairedWrapper: [unichar: unichar] = [40: 41, 0xFF08: 0xFF09]
    private static let linkLabel = try! NSRegularExpression(pattern: #"(?<!!)\[([^\[\]\r\n]+)\]\($"#)
}

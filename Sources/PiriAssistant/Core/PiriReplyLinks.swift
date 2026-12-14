import Foundation

struct PiriReplyLinks: Equatable {
    struct Entry: Identifiable, Equatable {
        let url: URL
        let label: String?

        private var address: String {
            let host = url.host(percentEncoded: true) ?? ""
            if let port = url.port { return "\(host):\(port)" }
            return host
        }

        var id: String {
            guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
            parts.scheme = parts.scheme?.lowercased()
            parts.host = parts.host?.lowercased()
            if parts.path.isEmpty { parts.path = "/" }
            if (parts.scheme == "https" && parts.port == 443) || (parts.scheme == "http" && parts.port == 80) {
                parts.port = nil
            }
            return parts.string ?? url.absoluteString
        }

        var title: String { label ?? address }

        var detail: String? {
            if label != nil && label != address { return address }
            let path = url.path(percentEncoded: false)
            return path.isEmpty || path == "/" ? nil : String(path.prefix(120))
        }

        var symbol: String {
            let host = url.host(percentEncoded: true)?.lowercased() ?? ""
            if host == "music.apple.com" { return "music.note" }
            if host == "maps.apple.com" { return "map" }
            if host == "github.com" || host == "developer.apple.com" { return "chevron.left.forwardslash.chevron.right" }
            if host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com") { return "play.rectangle" }
            if url.pathExtension.lowercased() == "pdf" { return "doc.richtext" }
            return "link"
        }
    }

    let displayText: String
    let markup: PiriReplyMarkdown
    let entries: [Entry]

    private struct Match {
        let range: Range<String.Index>
        let entry: Entry
        let inlineText: String
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let markdownStart = try? NSRegularExpression(pattern: #"(?<!\\)(!?)\[([^\[\]\r\n]{1,240})\]\([ \t]*"#)
    private static let codeSpans = try? NSRegularExpression(pattern: #"(?<!`)(`+)(?!`)[^\r\n]+?(?<!`)\1(?!`)"#)
    private static let listMarker = try? NSRegularExpression(pattern: #"^(?:[-+*•]|[0-9]{1,3}[.)])$"#)

    init(text: String, confirmed: [(url: URL, title: String?)] = []) {
        let originalMarkup = PiriReplyMarkdown(text: text)
        let fenced = originalMarkup.fencedSourceRanges
        let matches = Self.findLinks(in: text, fenced: fenced)
        let verified = confirmed.compactMap { Self.entry(url: $0.url, label: $0.title) }
        var cards: [Entry] = []
        var indices: [String: Int] = [:]
        for entry in verified + matches.map(\.entry) {
            if let index = indices[entry.id] {
                if cards[index].label == nil && entry.label != nil { cards[index] = entry }
            } else if cards.count < 3 {
                indices[entry.id] = cards.count
                cards.append(entry)
            }
        }
        entries = cards

        let selected = matches.filter { indices[$0.entry.id] != nil }
        guard !selected.isEmpty else {
            displayText = text
            markup = originalMarkup
            return
        }
        let prose = NSMutableString(string: text)
        for match in selected.reversed() {
            let line = Self.standaloneLine(containing: match.range, in: text)
            let replacement = line == nil ? match.inlineText : ""
            prose.replaceCharacters(in: NSRange(line ?? match.range, in: text), with: replacement)
        }
        displayText = fenced.isEmpty ? prose.trimmingCharacters(in: .whitespacesAndNewlines) : prose as String
        markup = PiriReplyMarkdown(text: displayText)
    }

    private static func entry(url: URL, label: String?) -> Entry? {
        guard url.absoluteString.utf8.count <= 4_096, let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host(percentEncoded: true), !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        let label = label?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Entry(url: url, label: label.flatMap { $0.isEmpty ? nil : String($0.prefix(160)) })
    }

    private static func findLinks(in text: String, fenced: [Range<String.Index>]) -> [Match] {
        let entire = NSRange(text.startIndex..., in: text)
        var ignored = fenced + (codeSpans?.matches(in: text, range: entire).compactMap { Range($0.range, in: text) } ?? [])
        var found: [Match] = []

        for prefix in markdownStart?.matches(in: text, range: entire) ?? [] {
            guard let opening = Range(prefix.range, in: text), !ignored.contains(where: { $0.overlaps(opening) }),
                  let labelRange = Range(prefix.range(at: 2), in: text),
                  let destination = markdownDestination(in: text, after: opening.upperBound) else { continue }
            let range = opening.lowerBound..<destination.end
            ignored.append(range)
            // Markdown images and unsupported destinations should not acquire an independent link card.
            guard prefix.range(at: 1).length == 0, let url = URL(string: destination.target) else { continue }
            let label = plainLabel(String(text[labelRange]))
            guard let entry = entry(url: url, label: label) else { continue }
            found.append(Match(range: range, entry: entry, inlineText: label.isEmpty ? entry.title : label))
        }

        for match in detector?.matches(in: text, range: entire) ?? [] {
            guard let detected = Range(match.range, in: text), !ignored.contains(where: { $0.overlaps(detected) }),
                  let url = URL(string: String(text[detected])), let entry = entry(url: url, label: nil) else { continue }
            var range = detected
            if detected.lowerBound > text.startIndex, detected.upperBound < text.endIndex {
                let opening = text.index(before: detected.lowerBound)
                if text[opening] == "<", text[detected.upperBound] == ">" {
                    range = opening..<text.index(after: detected.upperBound)
                }
            }
            found.append(Match(range: range, entry: entry, inlineText: entry.title))
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func plainLabel(_ label: String) -> String {
        let attributed = try? AttributedString(markdown: label, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return (attributed.map { String($0.characters) } ?? label).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func markdownDestination(in text: String, after start: String.Index) -> (target: String, end: String.Index)? {
        guard start < text.endIndex else { return nil }
        var target = ""
        var cursor = start
        if text[cursor] == "<" {
            cursor = text.index(after: cursor)
            let targetStart = cursor
            while cursor < text.endIndex, text[cursor] != ">", !text[cursor].isWhitespace {
                cursor = text.index(after: cursor)
            }
            guard cursor < text.endIndex, text[cursor] == ">" else { return nil }
            target = String(text[targetStart..<cursor])
            cursor = text.index(after: cursor)
        } else {
            var nested = 0
            while cursor < text.endIndex, !text[cursor].isWhitespace {
                let character = text[cursor]
                if character == ")" && nested == 0 { break }
                let next = text.index(after: cursor)
                if character == "\\", next < text.endIndex, text[next] == "(" || text[next] == ")" {
                    target.append(text[next])
                    cursor = text.index(after: next)
                    continue
                }
                if character == "(" { nested += 1 }
                if character == ")" { nested -= 1 }
                target.append(character)
                cursor = next
            }
            guard nested == 0 else { return nil }
        }
        guard !target.isEmpty else { return nil }
        cursor = skippingSpaces(in: text, after: cursor)
        if cursor < text.endIndex, text[cursor] == "\"" || text[cursor] == "'" {
            let quote = text[cursor]
            cursor = text.index(after: cursor)
            while cursor < text.endIndex, text[cursor] != quote, !text[cursor].isNewline {
                cursor = text.index(after: cursor)
            }
            guard cursor < text.endIndex, text[cursor] == quote else { return nil }
            cursor = skippingSpaces(in: text, after: text.index(after: cursor))
        }
        guard cursor < text.endIndex, text[cursor] == ")" else { return nil }
        return (target, text.index(after: cursor))
    }

    private static func skippingSpaces(in text: String, after start: String.Index) -> String.Index {
        var cursor = start
        while cursor < text.endIndex, text[cursor] == " " || text[cursor] == "\t" {
            cursor = text.index(after: cursor)
        }
        return cursor
    }

    private static func standaloneLine(containing range: Range<String.Index>, in text: String) -> Range<String.Index>? {
        let start = text[..<range.lowerBound].lastIndex(where: \.isNewline).map { text.index(after: $0) } ?? text.startIndex
        let end = text[range.upperBound...].firstIndex(where: \.isNewline) ?? text.endIndex
        let before = text[start..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        let after = text[range.upperBound..<end].trimmingCharacters(in: .whitespaces)
        let isBullet = listMarker?.firstMatch(in: before, range: NSRange(before.startIndex..., in: before)) != nil
        guard (before.isEmpty || isBullet), after.allSatisfy({ ".。!！?？".contains($0) }) else { return nil }
        return start..<(end == text.endIndex ? end : text.index(after: end))
    }
}

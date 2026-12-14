import Foundation

/// Splits a streamed reply at Markdown fences without changing the bytes users copy.
struct PiriReplyMarkdown: Equatable {
    enum Block: Equatable {
        case prose(String)
        case code(Code)
    }

    struct Code: Equatable {
        let language: String?
        let source: String
        let isClosed: Bool
    }

    let blocks: [Block]
    let fencedSourceRanges: [Range<String.Index>]
    /// A line-ending fragment such as ` `` ` which may become an opening fence in the next token.
    let potentialFenceSuffix: Range<String.Index>?

    var prose: String {
        blocks.compactMap { block in
            guard case .prose(let text) = block else { return nil }
            return text
        }.joined(separator: "\n\n")
    }

    var speechText: String {
        let text = prose
        let plain = Self.inlineProse(text).characters
        return String(plain).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keeps prose offsets stable as code streams in. Each fenced block becomes one line break.
    static func speechSource(in text: String, final: Bool) -> String {
        guard text.contains("`") || text.contains("~") else { return text }
        let markup = Self(text: text)
        let end = final ? text.endIndex : markup.potentialFenceSuffix?.lowerBound ?? text.endIndex
        var cursor = text.startIndex
        var source = ""
        for fence in markup.fencedSourceRanges {
            source += text[cursor..<fence.lowerBound]
            source += "\n"
            cursor = fence.upperBound
        }
        source += text[cursor..<end]
        return source
    }

    init(text: String) {
        var blocks: [Block] = []
        var fenced: [Range<String.Index>] = []
        var pending: Range<String.Index>?
        var open: (marker: Character, count: Int, language: String?, start: String.Index, codeStart: String.Index)?
        var lineStart = text.startIndex
        var proseStart = text.startIndex

        func appendProse(through end: String.Index) {
            let value = text[proseStart..<end]
            if value.contains(where: { !$0.isWhitespace }) { blocks.append(.prose(String(value))) }
        }

        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(where: \.isNewline) ?? text.endIndex
            let next = lineEnd < text.endIndex ? text.index(after: lineEnd) : lineEnd
            let line = text[lineStart..<lineEnd]
            if let token = Self.fenceToken(line) {
                if let current = open {
                    if token.marker == current.marker, token.count >= current.count,
                       token.suffix.allSatisfy(\.isWhitespace) {
                        blocks.append(.code(.init(language: current.language,
                                                  source: String(text[current.codeStart..<lineStart]), isClosed: true)))
                        fenced.append(current.start..<next)
                        open = nil
                        proseStart = next
                    }
                } else if token.count >= 3, token.marker != "`" || !token.suffix.contains("`") {
                    appendProse(through: lineStart)
                    let info = token.suffix.split(maxSplits: 1, whereSeparator: \.isWhitespace).first
                    open = (token.marker, token.count, info.map { String($0.prefix(40)) }, lineStart, next)
                } else if lineEnd == text.endIndex, token.count < 3, token.suffix.isEmpty {
                    pending = lineStart..<lineEnd
                }
            }
            lineStart = next
        }

        if let current = open {
            blocks.append(.code(.init(language: current.language,
                                      source: String(text[current.codeStart...]), isClosed: false)))
            fenced.append(current.start..<text.endIndex)
        } else {
            appendProse(through: text.endIndex)
        }
        self.blocks = blocks
        fencedSourceRanges = fenced
        potentialFenceSuffix = pending
    }

    private static func fenceToken(_ line: Substring) -> (marker: Character, count: Int, suffix: Substring)? {
        let indent = line.prefix(while: { $0 == " " }).count
        guard indent <= 3 else { return nil }
        let unindented = line.dropFirst(indent)
        guard let marker = unindented.first, marker == "`" || marker == "~" else { return nil }
        let count = unindented.prefix(while: { $0 == marker }).count
        return (marker, count, unindented.dropFirst(count))
    }

    static func inlineProse(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

extension PiriReplyMarkdown {
    static func validateFixtures() throws {
        struct Failure: LocalizedError {
            let errorDescription: String?
            init(_ detail: String) { errorDescription = detail }
        }

        let fenced = "````swift\r\n    let emoji = \"🎵\"\r\n    ```\r\n\r\n````\r\n"
        let example = "说明 **可复制**\r\n\r\n" + fenced + "出处 https://example.org\r\n~~~sh\r\n  pwd"
        let parsed = Self(text: example)
        guard parsed.blocks == [.prose("说明 **可复制**\r\n\r\n"),
                                .code(.init(language: "swift", source: "    let emoji = \"🎵\"\r\n    ```\r\n\r\n", isClosed: true)),
                                .prose("出处 https://example.org\r\n"),
                                .code(.init(language: "sh", source: "  pwd", isClosed: false))],
              parsed.fencedSourceRanges.map({ String(example[$0]) }) == [fenced, "~~~sh\r\n  pwd"],
              !parsed.prose.contains("pwd"), !parsed.speechText.contains("**") else {
            throw Failure("Markdown fences must preserve code verbatim, including whitespace and a live unfinished block.")
        }

        let streaming = "正文。\n \t\n  ``"
        let suffix = Self(text: streaming).potentialFenceSuffix
        guard suffix.map({ String(streaming[$0]) }) == "  ``",
              Self(text: "内容含 `inline`，仍应渲染。\n    ```swift").fencedSourceRanges.isEmpty,
              Self(text: "```\n").blocks == [.code(.init(language: nil, source: "", isClosed: false))],
              Self(text: "~~~\n```\n~~\n~~~ ").blocks == [.code(.init(language: nil, source: "```\n~~\n", isClosed: true))] else {
            throw Failure("Inline, indented and mismatched delimiters must not close or open a fenced Markdown block.")
        }
    }
}

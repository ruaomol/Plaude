import Foundation

/// Projects ACP's cumulative text onto Eidolon's paired language lanes.
/// Stable Japanese sentences and validated Chinese captions advance independently.
public struct CompanionBilingualReply: Equatable, Sendable {
    public struct SpokenUnit: Equatable, Sendable {
        public let segmentID: Int
        public let text: String
        public let expression: CompanionExpression
    }

    public struct Segment: Equatable, Sendable, Identifiable {
        public let id: Int
        public private(set) var japanese = ""
        public private(set) var chinese = ""
        public private(set) var japaneseComplete = false
        public private(set) var isComplete = false
        fileprivate var expressions: [CompanionExpressionCue] = []

        fileprivate mutating func append(_ text: Substring, to lane: Lane) {
            switch lane {
            case .japanese: japanese.append(contentsOf: text)
            case .chinese: chinese.append(contentsOf: text)
            }
        }

        fileprivate mutating func finishJapanese() {
            japaneseComplete = true
        }

        fileprivate mutating func finishPair() {
            isComplete = true
        }

        fileprivate mutating func trim() {
            let projection = CompanionExpressionProjection.parse(japanese.trimmingCharacters(in: .whitespacesAndNewlines))
            japanese = projection.text
            expressions = projection.cues
            chinese = CompanionBilingualReply.validatedCaption(CompanionExpressionProjection.parse(chinese).text, complete: isComplete)
        }
    }

    public let segments: [Segment]
    public let containsLanguageTags: Bool
    public let caption: String
    public var speech: String { segments.map(\.japanese).filter { !$0.isEmpty }.joined(separator: "\n") }
    public var spokenUnits: [SpokenUnit] {
        segments.flatMap(Self.sentences)
    }

    fileprivate enum Lane {
        case japanese, chinese
    }

    private enum Tag: String, CaseIterable {
        case openJapanese = "<ja>"
        case closeJapanese = "</ja>"
        case openChinese = "<zh>"
        case closeChinese = "</zh>"
        case openPhoto = "<photo>"
        case closePhoto = "</photo>"
    }

    private static let quoteEnds: [Character: Character] = [
        "“": "”", "‘": "’", "「": "」", "『": "』", "《": "》", "〈": "〉",
        "（": "）", "【": "】"
    ]

    private static func sentences(_ segment: Segment) -> [SpokenUnit] {
        let source = segment.japanese
        var result: [SpokenUnit] = []
        var start = source.startIndex
        var quotes: [Character] = []
        var offset = 0
        var cues = segment.expressions[...]
        var expression = CompanionExpression.neutral
        func append(through end: String.Index) {
            let part = source[start..<end]
            let line = part.trimmingCharacters(in: .whitespacesAndNewlines)
            offset += part.utf16.count
            while let cue = cues.first, cue.at < offset {
                expression = cue.expression
                cues.removeFirst()
            }
            if line.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) {
                result.append(.init(segmentID: segment.id, text: line, expression: expression))
            }
            start = end
        }
        for index in source.indices {
            let character = source[index]
            if let end = quoteEnds[character] { quotes.append(end) }
            else if character == quotes.last { quotes.removeLast() }
            // A period in a URL or a sentence inside quotation marks is not a
            // safe live boundary. A closed lane still delivers its final clause.
            if quotes.isEmpty && "。！？".contains(character) { append(through: source.index(after: index)) }
        }
        if segment.japaneseComplete { append(through: source.endIndex) }
        return result
    }

    private static func isKana(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3041...0x309F, 0x30A1...0x30FA, 0x30FC...0x30FF,
             0x31F0...0x31FF, 0xFF66...0xFF9F, 0x1AFF0...0x1B16F: return true
        default: return false
        }
    }

    private static func validatedCaption(_ source: String, complete: Bool) -> String {
        var text = ""
        var start = source.startIndex
        var hasKana = false
        var quotes: [Character] = []
        for index in source.indices {
            let character = source[index]
            if let end = quoteEnds[character] { quotes.append(end) }
            else if character == quotes.last { quotes.removeLast() }
            hasKana = hasKana || character.unicodeScalars.contains(where: isKana)
            // Expose complete Chinese sentences while the stream is open.
            // Kana later in the same sentence can reveal that its initial
            // Han characters were part of a Japanese quote.
            if quotes.isEmpty && "。！？".contains(character) {
                let end = source.index(after: index)
                if !hasKana { text += source[start..<end] }
                start = end
                hasKana = false
            }
        }
        if complete && !hasKana { text += source[start...] }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Parse the current snapshot rather than replaying a possibly coalesced ACP delta.
    /// The caller owns the turn identity and any speech already queued for that turn.
    public static func parse(_ snapshot: String, finished: Bool = false) -> Self {
        var segments: [Segment] = []
        var lane: Lane?
        var chineseStarted = false
        var insidePhoto = false

        func append(_ text: Substring) {
            guard !insidePhoto else { return }
            if let lane, let index = segments.indices.last {
                segments[index].append(text, to: lane)
            }
        }

        func closeJapanese() {
            if lane == .japanese, let index = segments.indices.last {
                segments[index].finishJapanese()
            }
        }

        func finishPair() {
            if let index = segments.indices.last { segments[index].finishPair() }
        }

        func beginPair() {
            finishPair()
            segments.append(.init(id: segments.count))
        }

        var remaining = snapshot[...]
        while !remaining.isEmpty {
            guard let start = remaining.firstIndex(of: "<") else {
                append(remaining)
                break
            }
            append(remaining[..<start])
            remaining = remaining[start...]
            guard let tag = Tag.allCases.first(where: { remaining.hasPrefix($0.rawValue) }) else {
                // An open or close tag may straddle any ACP update.
                if Tag.allCases.contains(where: { $0.rawValue.hasPrefix(remaining) }) { break }
                append(remaining.prefix(1))
                remaining = remaining.dropFirst()
                continue
            }
            remaining = remaining.dropFirst(tag.rawValue.count)
            if insidePhoto {
                if tag == .closePhoto { insidePhoto = false }
                continue
            }
            switch tag {
            case .openJapanese:
                closeJapanese()
                beginPair()
                lane = .japanese
                chineseStarted = false
            case .closeJapanese:
                if lane == .japanese {
                    closeJapanese()
                    lane = nil
                }
            case .openChinese:
                closeJapanese()
                if segments.isEmpty || chineseStarted {
                    beginPair()
                }
                lane = .chinese
                chineseStarted = true
            case .closeChinese:
                if lane == .chinese {
                    finishPair()
                    lane = nil
                }
            case .openPhoto: insidePhoto = true
            case .closePhoto: break
            }
        }
        if finished {
            closeJapanese()
            finishPair()
        }
        for index in segments.indices { segments[index].trim() }
        let caption = segments.map(\.chinese).filter { !$0.isEmpty }.joined(separator: "\n")
        return .init(segments: segments, containsLanguageTags: !segments.isEmpty, caption: caption)
    }
}

import Foundation
import PiKit

/// An audio projection, never a rewrite of the stored reply. Stable complete
/// sentences can play while Pi streams; code, URLs and tool output cannot.
struct BotVoiceReplyCursor {
    private var consumed: [String: Int] = [:]
    mutating func take(id: String, text: String, complete: Bool) -> [String] {
        let text = Self.spoken(text)
        let offset = consumed[id] ?? 0
        guard text.count >= offset else { consumed[id] = text.count; return [] }
        let tail = String(text.dropFirst(offset))
        var boundary = tail.startIndex
        for index in tail.indices where "。！？!?\n".contains(tail[index]) || tail[index] == "." && (tail.index(after: index) == tail.endIndex || tail[tail.index(after: index)].isWhitespace) {
            boundary = tail.index(after: index)
        }
        if complete { boundary = tail.endIndex }
        else {
            let language = ClawdPhonemizer.language(for: tail, fallback: "zh")
            let stable = ClawdSpeechPlayback.stableText(tail, language: language, complete: false)
            boundary = max(boundary, tail.index(tail.startIndex, offsetBy: stable.count))
        }
        guard boundary > tail.startIndex else { return [] }
        consumed[id] = offset + tail[..<boundary].count
        let spoken = String(tail[..<boundary]).trimmingCharacters(in: .whitespacesAndNewlines)
        return spoken.isEmpty ? [] : [spoken]
    }
    static func spoken(_ source: String) -> String {
        var text = source
        // Include an unfinished fence in the omitted range. Streaming code
        // must never become speech while its closing fence has not arrived.
        text = text.replacingOccurrences(of: #"(?s)```.*?(?:```|$)|~~~.*?(?:~~~|$)"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"`[^`]*(?:`|$)"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"!?\[[^\]]*(?:\]\([^)]*)?$"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"https?://[^\s<>]+|file://[^\s<>]+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^\s*(?:[|].*|[-:| ]{3,})$"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^\s*(?:#{1,6}\s+|[-*>]\s+|\d+[.)]\s+)"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]*>|[`*_]"#, with: "", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum BotVoiceTarget: Equatable, Codable {
    case coworker(id: String, session: String)
    case room(id: String, members: [String])
    var id: String { switch self { case .coworker(let id, _), .room(let id, _): id } }
    var key: String { switch self { case .coworker(_, let session): "bot:" + session; case .room(let id, _): "room:" + id } }
}

struct BotVoiceReply: Equatable {
    let id: String, speaker: String, text: String
    let complete: Bool
}

struct BotVoiceSnapshot {
    var valid = false, busy = false, decision = false, failed = false
    var name = ""
    var members: [BotCoworker] = []
    var replies: [BotVoiceReply] = []
}

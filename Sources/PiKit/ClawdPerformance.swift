import Foundation

/// Timing follows Coopanion v0.2.5's speech.js / pet-app.js. Swift uses
/// grapheme boundaries for the display and UTF-16 offsets for its phoneme data.
public struct ClawdTypewriter {
    public private(set) var text: String
    public private(set) var characters: [Character]
    public private(set) var shown = 0
    public private(set) var visible = ""
    private var offsets: [Int] = [0]
    private var credit = 0.0
    public init(_ text: String) {
        self.text=text;characters=Array(text)
        for ch in characters { offsets.append(offsets.last!+String(ch).utf16.count) }
    }
    public var finished: Bool { shown == characters.count }
    public var utf16End: Int { offsets[shown] }
    public mutating func append(_ suffix:String) {
        guard !suffix.isEmpty else { return }
        text += suffix;characters=Array(text);offsets=[0]
        for ch in characters { offsets.append(offsets.last!+String(ch).utf16.count) }
        shown=min(shown,characters.count);visible=String(characters.prefix(shown))
    }
    public mutating func advance(_ dt: Double, speed: Double = 1, immediate: Bool = false) -> Range<Int> {
        let old=utf16End
        if immediate { shown=characters.count;visible=text;return old..<utf16End }
        guard dt.isFinite,dt>0 else { return old..<old }
        // Keep a small punctuation breath, without sentence-sized stalls.
        credit += min(dt,0.1)*28*min(2,max(0.5,speed))
        while credit>=1,shown<characters.count {
            let ch=characters[shown];credit -= Self.steps(ch);visible.append(ch);shown += 1
        }
        // Waiting for the network never earns a burst of typing credit.
        if finished { credit=min(0,credit) }
        return old..<utf16End
    }
    public static func steps(_ ch: Character) -> Double {
        if ",，、".contains(ch) { return 2.2 }
        if ";；:：".contains(ch) { return 2.6 }
        if ".。!！?？".contains(ch) { return 3.4 }
        if ch == "…" { return 2 }
        if ch == "\n" { return 1.5 }
        return ch.unicodeScalars.allSatisfy { $0.isASCII } ? 0.7:1
    }
}

public struct ClawdVoiceClock {
    public private(set) var last = -Double.infinity
    public private(set) var end = 0.0
    private var gap = 0.0
    private var free = 0.0
    public init() {}
    public mutating func reset(_ now: Double = 0) { last = -.infinity; end = now; free = now; gap = 0 }
    public mutating func mark(_ ch: Character) {
        let seconds: Double
        if ",，、".contains(ch) { seconds = 0.14 }
        else if ";；:：".contains(ch) { seconds = 0.2 }
        else if ".。".contains(ch) { seconds = 0.45 }
        else if "!！?？".contains(ch) { seconds = 0.5 }
        else if ch == "…" { seconds = 0.3 }
        else if "~～".contains(ch) { seconds = 0.1 }
        else { seconds = 0 }
        gap += seconds;free=end+gap
    }
    public mutating func place(now: Double, weak: Bool, final: Bool, rate: Double, length: Double, lagScale: Double = 1) -> Double? {
        let t = max(now, last + 1 / max(1, rate), free)
        // A deliberately slower language must not be skipped merely because
        // its audio clock trails the independent text reveal by more seconds.
        let lag = (t - now) / (lagScale.isFinite ? min(4,max(1,lagScale)) : 1)
        guard final || lag <= 2 && (!weak || lag <= 1) else { return nil }
        last = t; end = max(end, t + length); gap = 0
        return t
    }
}

/// Consumes append-only assistant output once. A different turn, an edited
/// message and a cancelled turn cannot replay an already spoken answer.
public struct ClawdReplyStream {
    private var message = ""
    private var previous = ""
    private var offset = 0
    public init() {}
    public mutating func prime(id: String, text: String) {
        guard id != message || text != previous else { return }
        message=id;previous=text;offset=Self.bubbleText(text).count
    }
    public mutating func consume(id: String, text: String, running: Bool) -> [String] {
        if id == message,text == previous { return [] }
        if id != message { message = id; previous = ""; offset = 0 }
        if !text.hasPrefix(previous) { prime(id: id, text: text); return [] }
        previous = text
        let chars = Array(Self.bubbleText(text))
        guard offset < chars.count else { return [] }
        let suffix=String(chars[offset...]);offset=chars.count
        return suffix.isEmpty ? []:[suffix]
    }

    public static func bubbleText(_ raw: String) -> String {
        var text = LocalArtifact.compactFileLinks(in:raw).replacingOccurrences(of: "(?s)```.*?(?:```|$)", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "`[^`]*(?:`|$)", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "!?\\[([^\\]]*)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?m)^\\s*(?:#{1,6}\\s+|[-*>]\\s+|\\d+\\.\\s+)", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "[*_]{1,3}", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "https?://\\S+", with: "", options: .regularExpression)
        return text.replacingOccurrences(of: "\\n{2,}", with: "\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

}

public enum ClawdWorkKind: String, Sendable { case think, read, search, write, execute, delegate, context, workspace, done, decision, error, rest }

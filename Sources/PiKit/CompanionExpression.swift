import Foundation

/// Inline performance metadata chosen by the same model that writes the reply.
/// It grants no tool authority and never becomes visible/spoken dialogue.
public enum CompanionExpression:String,CaseIterable,Sendable {
    case neutral,happy,amused,shy,sad,annoyed,angry,surprised,curious,tired
    public var asset:String? { self == .neutral ? nil:"clawd-call-face-\(rawValue).svg" }
}

public struct CompanionExpressionCue:Equatable,Sendable {
    public let expression:CompanionExpression
    public let at:Int
}

public struct CompanionExpressionProjection {
    public let text:String
    public let cues:[CompanionExpressionCue]
    /// Parse a snapshot at any stream boundary, including half-arrived tags.
    /// `format` maps cue positions into the same text the typewriter displays.
    public static func parse(_ raw:String,format:(String)->String = { $0 })->Self {
        let marker="[EMO "
        var text="",cues:[CompanionExpressionCue]=[],index=raw.startIndex
        while index<raw.endIndex {
            let tail=raw[index...]
            if tail.hasPrefix(marker) {
                guard let end=tail.firstIndex(of:"]") else { break }
                let name=raw[raw.index(index,offsetBy:marker.count)..<end].trimmingCharacters(in:.whitespacesAndNewlines)
                if let expression=CompanionExpression(rawValue:name) {
                    cues.append(.init(expression:expression,at:format(text).utf16.count))
                }
                index=raw.index(after:end);continue
            }
            if raw[index] == "[",marker.hasPrefix(String(tail)) { break }
            text.append(raw[index]);index=raw.index(after:index)
        }
        return .init(text:format(text),cues:cues)
    }
}

import Foundation

/// Like Eidolon's linePacing, keep the user's words while waiting, then show
/// the reply as it arrives. Reading time applies to paging/farewells, never to
/// hiding a ready reply behind the recognized input.
struct ClawdCallPresentation {
    enum Content:Equatable {
        case signal,thinking,recognizing(String),recognized(String),reply(String)
    }
    struct Frame:Equatable { let content:Content;let messageID:UInt64 }
    private(set) var content=Content.signal
    private(set) var messageID:UInt64=0
    private(set) var acceptsReply=false
    var frame:Frame { .init(content:content,messageID:messageID) }
    private var receipt=""
    private var incoming=""
    mutating func reset() { let next=messageID &+ 1;self=Self();messageID=next }
    mutating func beginInput() { reset() }
    mutating func partial(_ text:String) {
        let text=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,receipt.isEmpty,!acceptsReply else { return }
        content = .recognizing(text)
    }
    mutating func confirm(_ text:String,at time:Double) {
        let text=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        receipt=text
        incoming="";acceptsReply=false
        content = .recognized(receipt)
    }
    mutating func beginReply(retainInput:Bool=true) {
        incoming=""
        acceptsReply=true
        if !retainInput { receipt="" }
        content=receipt.isEmpty ? .thinking:.recognized(receipt)
    }
    mutating func reveal(_ text:String,at time:Double) {
        guard acceptsReply else { return }
        if !text.isEmpty { if case .reply = content {} else { messageID &+= 1 } }
        incoming=text;advance(at:time)
    }
    mutating func advance(at time:Double) {
        guard acceptsReply,!incoming.isEmpty else { return }
        content = .reply(incoming)
    }
    static func readingTime(_ text:String)->Double {
        let cjk=text.unicodeScalars.filter { (0x2E80...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }.count
        let words=text.split { $0.isWhitespace || $0.isPunctuation }.filter { $0.unicodeScalars.contains { $0.isASCII && CharacterSet.letters.contains($0) } }.count
        return min(7.5,max(2.4,1+Double(cjk)*0.055+Double(words)*0.18))
    }
}

import Foundation

/// ACP supplies plain text rather than Eidolon's structured segments. Carry
/// each sentence's deltas and completion in order, so FlushVoice never releases
/// an unfinished word from the next sentence in the same network chunk.
struct ClawdCallSegments {
    enum Event:Equatable {
        case delta(String,Int),complete(Int)
    }
    private var number=0
    private var open=false
    mutating func append(_ text:String)->[Event] {
        var events:[Event]=[],pending=""
        for character in text {
            pending.append(character)
            if "。！？.!?\n".contains(character) {
                events.append(.delta(pending,number));events.append(.complete(number))
                pending="";number += 1;open=false
            }
        }
        if !pending.isEmpty { events.append(.delta(pending,number));open=true }
        return events
    }
    mutating func finish()->[Event] {
        guard open else { return [] }
        open=false;defer { number += 1 }
        return [.complete(number)]
    }
}

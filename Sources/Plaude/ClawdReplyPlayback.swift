import Foundation
import PiKit

/// Coopanion's active-item / pending-item contract, adapted to ACP suffixes.
/// Pending output is kept as cheap string slices. ONLY the next three-line
/// page is measured; a whole long response never blocks the render thread.
@MainActor final class ClawdReplyPlayback {
    @MainActor private final class Pending {
        var content:ClawdBubbleContent
        var chunks:[Substring]=[]
        var head=0
        var metrics:ClawdSurfaceMetrics
        init(_ content:ClawdBubbleContent,_ text:Substring,_ metrics:ClawdSurfaceMetrics) { self.content=content;chunks=[text];self.metrics=metrics }
        func append(_ text:Substring) { if !text.isEmpty { chunks.append(text) } }
        func next()->String {
            var preview:[Character]=[];preview.reserveCapacity(181)
            outer:for chunk in chunks[head...] {
                for ch in chunk { preview.append(ch);if preview.count==181 { break outer } }
            }
            let page=ClawdBubblePages.first(preview,metrics:metrics)
            var count=page.consumed
            while count>0,head<chunks.count {
                let n=chunks[head].prefix(count).count
                chunks[head]=chunks[head].dropFirst(n);count -= n
                if chunks[head].isEmpty { head += 1 }
            }
            if head>32 { chunks.removeFirst(head);head=0 }
            return page.text
        }
        var empty:Bool { head==chunks.count }
    }
    private(set) var active:ClawdBubbleContent?
    private(set) var retained:ClawdBubbleContent?
    private(set) var session:String?
    private(set) var writer=ClawdTypewriter("")
    private var pending:[Pending]=[]
    private var head=0
    private var sequence=0
    var hasQueued:Bool { head<pending.count }
    var isReading:Bool { active != nil }
    func begin(session:String) { if self.session != session { retained=nil };self.session=session }
    func end() { session=nil;retained=nil;cancel() }
    func clearRetained() { retained=nil }
    @discardableResult func append(_ fragment:String,row:ClawdConversation,metrics:ClawdSurfaceMetrics)->Bool {
        let key=row.id+"|"+row.replyID
        func enqueue(_ text:Substring) {
            guard !text.isEmpty else { return }
            if hasQueued,let tail=pending.last,tail.content.replyKey==key { tail.append(text) }
            else { pending.append(Pending(.init(id:"",kind:.reply,text:"",session:row.id,replyKey:key,streaming:row.running),text,metrics)) }
        }
        if var page=active,page.replyKey==key,!hasQueued {
            let oldCount=page.text.count
            let preview=Array(page.text)+Array(fragment.prefix(max(0,181-oldCount)))
            let first=ClawdBubblePages.first(preview,metrics:metrics)
            if first.text.hasPrefix(page.text) {
                let suffix=String(first.text.dropFirst(oldCount))
                page.text=first.text;page.streaming=row.running;active=page;writer.append(suffix)
                enqueue(fragment.dropFirst(max(0,first.consumed-oldCount)))
                return !suffix.isEmpty
            }
        }
        enqueue(fragment[...]);return false
    }
    @discardableResult func generation(session:String,running:Bool)->Bool {
        var changed=false
        if active?.session==session,active?.streaming != running { active?.streaming=running;changed=true }
        if retained?.session==session { retained?.streaming=running }
        for item in pending[head...] where item.content.session==session { item.content.streaming=running }
        return changed
    }
    func startNext()->ClawdBubbleContent? {
        guard active==nil,hasQueued else { return nil }
        let item=pending[head];var next=item.content
        next.text=item.next();sequence += 1;next.id="reply:\(next.replyKey):\(sequence)"
        if item.empty { head += 1 }
        if head>32 { pending.removeFirst(head);head=0 }
        active=next;writer=ClawdTypewriter(next.text);retained=nil
        return next
    }
    func advance(_ dt:Double,speed:Double)->Range<Int> { writer.advance(dt,speed:speed) }
    func finishPage() { if !hasQueued,active?.session==session { retained=active };active=nil }
    func stopReading() {
        if var page=active { page.text=writer.visible;page.streaming=false;retained=page }
        cancel()
    }
    func cancel() { pending=[];head=0;active=nil;writer=ClawdTypewriter("") }
}

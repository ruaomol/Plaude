import AppKit
import PiKit
@testable import Plaude

@main struct ReplyFlowChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.reply-flow."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=false;prefs.clawdBubbleSpeed=1
            let store=AppStore(starting:false,defaults:defaults)
            let owner=ClawdDesktopPanel(contentRect:CGRect(x:400,y:300,width:120,height:120),styleMask:[.borderless],backing:.buffered,defer:false)
            owner.isReleasedWhenClosed=false;owner.isOpaque=false;owner.backgroundColor = .clear
            owner.orderFrontRegardless()
            let director=ClawdPerformanceDirector(store:store,preferences:prefs,dryRun:true)
            let torso=CGRect(x:440,y:312,width:40,height:27),screen=NSScreen.main!.visibleFrame
            var reply="",running=false,turn="history"
            func row()->ClawdConversation {
                .init(id:"dialogue",title:"桌宠对话",mode:.chat,workspace:"",activity:.init(sessionID:"dialogue",phase:running ? .thinking:.attention),running:running,permissions:[],question:nil,reply:reply,lastUser:"你好",replyID:turn,turnID:turn,companionTurnID:turn == "history" ? "":turn)
            }
            @MainActor func update() { let r=row();director.update(rows:[r],dominant:r.activity,phase:r.activity.phase,frame:torso,screen:screen,owner:owner,visible:true,dragging:false,menu:false,entry:false,typing:false,reduced:false,bodyWidth:40) }
            func wait(_ ms:Int) async { try! await Task.sleep(for:.milliseconds(ms)) }
            update();director.beginDialogue(session:"dialogue")
            running=true;turn="streaming";update();await wait(650);update();await wait(200)
            precondition(director.bubble.model.content?.icon == .think && director.bubble.frame.size==director.bubble.model.metrics.thinkingSize && !director.bubble.hasShadow,"Thinking bubble was not compact/translucent")
            @MainActor func capture(_ name:String) {
                let view=director.bubble.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                view.cacheDisplay(in:view.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/"+name+".png"))
            }
            capture("thinking-active")
            reply="你好，";update();await wait(80)
            let pageID=director.bubble.model.content!.id
            reply += "我们接着聊。";update();await wait(180)
            precondition(director.bubble.model.content?.id == pageID && director.bubble.model.content?.text == reply,"A token became a separate page")
            precondition(director.bubble.model.content?.streaming == true && director.bubble.model.content?.primaryAction == .stop)
            await wait(1700)
            precondition(director.isSpeaking && director.bubble.model.content?.streaming == true,"Network silence ended an active response")
            capture("reply-streaming")
            let before=director.bubble.model.visibleText
            reply += "等待之后还会接着输出。";update();await wait(120)
            precondition(director.bubble.model.visibleText.hasPrefix(before) && director.bubble.model.content?.id == pageID)
            running=false;update()
            precondition(director.bubble.model.content?.streaming == false,"Finished response kept generation indicator")
            await wait(3200)
            precondition(!director.isSpeaking && director.bubble.model.content?.kind == .reply && director.bubble.model.content?.canReply == true)
            capture("reply-followup-icons")
            // A long answer arrives in incremental chunks. Every non-space
            // character must survive pagination, including a backlog >8 pages.
            turn="long";reply="";running=true;update()
            let source=String(repeating:"Work on this machine. Run shell commands, read and write files. 这是完整的长文输出，不应该丢失，也不应该逐段卡住。",count:8)
            let chars=Array(source)
            reply=String(chars.prefix(12));update();await wait(50)
            let begin=ProcessInfo.processInfo.systemUptime
            var end=12
            while end<chars.count {
                let next=min(chars.count,end+13);reply += String(chars[end..<next]);end=next;update()
            }
            let ingest=ProcessInfo.processInfo.systemUptime-begin
            precondition(ingest<1.0,"Long streaming updates blocked the main thread: \(ingest)")
            running=false;update();prefs.clawdBubbleSpeed=2
            var seen:[String]=[],lastID="",gaps=0,largestFrame=0.0,last=ProcessInfo.processInfo.systemUptime
            let timeout=last+45
            while ProcessInfo.processInfo.systemUptime<timeout {
                await wait(16)
                let n=ProcessInfo.processInfo.systemUptime;largestFrame=max(largestFrame,n-last);last=n
                if let page=director.bubble.model.content,page.kind == .reply {
                    if page.id != lastID { seen.append(page.text);lastID=page.id }
                } else if director.isSpeaking { gaps += 1 }
                if !director.isSpeaking { break }
            }
            precondition(!director.isSpeaking && gaps==0,"Long response got stuck or flashed another state between pages")
            precondition(seen.count>8 && seen.joined().filter { !$0.isWhitespace } == source.filter { !$0.isWhitespace },"Long response lost text or truncated its backlog")
            precondition(largestFrame<0.2,"Visible main-loop stall: \(largestFrame)")
            let huge=ClawdReplyPlayback(),largeText=String(repeating:source,count:200)
            let bigStart=ProcessInfo.processInfo.systemUptime
            huge.append(largeText,row:row(),metrics:director.bubble.model.metrics)
            let first=huge.startNext()!
            let bigTime=ProcessInfo.processInfo.systemUptime-bigStart
            precondition(first.text.count<181 && huge.hasQueued && bigTime<0.1,"Whole long answer was eagerly laid out: \(bigTime)")
            let report:[String:Any] = ["incrementalSamePage":"PASS","exclusiveStopOrMessage":"PASS","generationIndicatorDuringNetworkWait":"PASS","iconContinuation":"PASS","longPages":seen.count,"ingestMilliseconds":ingest*1000,"largestMainLoopGapMilliseconds":largestFrame*1000,"noTextLossOrStateFlash":"PASS","largeAnswerCharacters":largeText.count,"firstPageMilliseconds":bigTime*1000]
            try! JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/reply-flow-checks.json"))
            director.stop();owner.orderOut(nil);defaults.removePersistentDomain(forName:suite)
            print("PASS: live reply coalescing, compact thinking, generation indicator across network silence, backend stop/message exclusivity, icon follow-up, \(seen.count) continuous long-answer pages; ingest \(Int(ingest*1000)) ms, largest main-loop gap \(Int(largestFrame*1000)) ms")
            app.terminate(nil)
        }
        app.run()
    }
}

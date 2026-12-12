import AppKit
import SwiftUI
import PiKit
@testable import Plaude

/// Exercise production surface and dialogue events, including their repeated
/// projections. Isolated preferences; no model request or microphone access.
@main struct BubbleAudioChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.bubble-audio."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!,prefs=InterfacePreferences(defaults:defaults)
            prefs.clawdSounds=true;prefs.clawdVoice=false;prefs.clawdMovementSounds=false;prefs.clawdBubbleSpeed=2
            let store=AppStore(starting:false,defaults:defaults)
            let owner=ClawdDesktopPanel(contentRect:CGRect(x:350,y:260,width:120,height:120),styleMask:[.borderless],backing:.buffered,defer:false)
            owner.isReleasedWhenClosed=false;owner.orderFrontRegardless()
            let director=ClawdPerformanceDirector(store:store,preferences:prefs,dryRun:true)
            let bubble=director.bubble,audio=director.audio,screen=NSScreen.main!.visibleFrame
            let body=CGRect(x:owner.frame.midX-20,y:owner.frame.minY+10,width:40,height:27)
            func wait(_ ms:Int) async { try! await Task.sleep(for:.milliseconds(ms)) }
            func row(_ turn:String, _ phase:DesktopClawdPhase, _ running:Bool, _ reply:String="",cancelled:Bool=false,owned:Bool=true)->ClawdConversation {
                .init(id:"audio",title:"Sound checks",mode:.code,workspace:"",activity:.init(sessionID:"audio",phase:phase),running:running,permissions:[],question:nil,reply:reply,lastUser:"你好",replyID:turn+"-reply",turnID:turn,cancelled:cancelled,companionTurnID:owned ? turn:"")
            }
            @MainActor func update(_ row:ClawdConversation,visible:Bool=true,typing:Bool=false) {
                director.update(rows:[row],dominant:row.activity,phase:row.activity.phase,frame:body,screen:screen,owner:owner,visible:visible,dragging:false,menu:false,entry:bubble.hasInteraction,typing:typing,reduced:true)
            }
            @MainActor func count(_ cue:ClawdSoundCue)->Int { audio.scheduledCues[cue,default:0] }
            bubble.anchor(to:body,screen:screen,owner:owner,reduced:true)
            bubble.installComposer(Text("Native input").frame(height:60))
            director.prepareInteractionAudio(visible:true)
            bubble.showComposer();await wait(90)
            precondition(count(.pop)==1,"First native opening lost its sound before the first projection")
            bubble.showComposer();await wait(70)
            precondition(count(.pop)==1,"Refocusing replayed the input sound")
            bubble.model.controlSound(.tick);bubble.model.controlSound(.tick)
            precondition(count(.tick)==1,"Hover feedback was absent or repeated without a new hover")
            let actions=[ClawdSurfaceAction(id:"back",title:"返回",icon:.rest,symbol:.chat,perform:{})]
            bubble.showMenu(actions);await wait(80)
            precondition(count(.pop)==2)
            bubble.showMenu(actions);await wait(80)
            precondition(count(.pop)==2,"An unchanged menu replayed its opening cue")
            bubble.model.actions[0].perform();await wait(80)
            precondition(count(.select)==1 && bubble.isComposing,"Menu selection lost its cue or native return path")
            bubble.setAwaitingReply(true);await wait(80)
            precondition(count(.pop)==3)
            bubble.setAwaitingReply(true);await wait(80)
            precondition(count(.pop)==3,"Thinking projection repeated its appearance cue")
            bubble.setAwaitingReply(false);bubble.dismissInteraction()
            update(row("history",.idle,false,"历史回复",owned:false));await wait(80)
            precondition(count(.happy)==0 && count(.babble)==0,"History produced output or completion sound")
            director.acceptTurn(session:"audio",turnID:"stream")
            update(row("stream",.thinking,true));await wait(650);update(row("stream",.thinking,true))
            let thinkingPops=count(.pop)
            precondition(thinkingPops==4,"Passive thinking arrival was silent")
            update(row("stream",.thinking,true));await wait(80)
            precondition(count(.pop)==thinkingPops,"Passive thinking refresh replayed its cue")
            let text="你好，小螃蟹在这里。我们一起测试声音，回复分成几页也只弹一次。"
            update(row("stream",.thinking,true,text));await wait(900)
            let replyPops=count(.pop)
            precondition(replyPops==thinkingPops+1 && count(.babble)>0,"Reply arrival or original output babble was silent")
            update(row("stream",.thinking,true,text+"继续。"));await wait(1800)
            precondition(count(.pop)==replyPops && count(.happy)==0,"A page/suffix replayed arrival or prematurely completed")
            update(row("stream",.attention,false,text+"继续。"))
            for _ in 0..<100 { if count(.happy)>0 { break };await wait(50) }
            precondition(count(.happy)==1 && !director.isSpeaking,"Completion cue did not follow the terminal turn and its final output")
            update(row("stream",.attention,false,text+"继续。"));await wait(200)
            precondition(count(.happy)==1,"Repeated terminal projections replayed completion")
            // Typing suppresses speech only; arrival and completion remain UI feedback.
            bubble.selectConversation("audio");bubble.showComposer();await wait(80)
            director.acceptTurn(session:"audio",turnID:"typing")
            update(row("typing",.thinking,true),typing:true)
            let babbles=count(.babble)
            update(row("typing",.attention,false,"好的。"),typing:true);await wait(1900)
            precondition(count(.happy)==2 && count(.babble)==babbles,"Typing swallowed completion or allowed reply babble")
            // A transport may finish between projections. The accepted ID still owns completion.
            director.acceptTurn(session:"audio",turnID:"instant")
            update(row("instant",.attention,false,"好。"));await wait(1800)
            precondition(count(.happy)==3,"An accepted fast reply lost its completion")
            for (turn,phase,cancelled) in [("cancelled",DesktopClawdPhase.attention,true),("error",.error,false)] {
                director.acceptTurn(session:"audio",turnID:turn)
                update(row(turn,.thinking,true))
                update(row(turn,phase,false,"未完成",cancelled:cancelled));await wait(1500)
                precondition(count(.happy)==3,"A cancelled or failed turn sounded successful")
            }
            prefs.clawdVoice=true
            director.acceptTurn(session:"audio",turnID:"voice")
            update(row("voice",.thinking,true))
            update(row("voice",.attention,false,"你好。"));await wait(1900)
            precondition(audio.scheduledUnits>0 && count(.happy)==4,"Original speech bank or voiced reply completion was missing")
            director.acceptTurn(session:"audio",turnID:"hidden")
            update(row("hidden",.thinking,true));update(row("hidden",.attention,false,"隐藏以后",cancelled:false),visible:false)
            let hiddenCount=audio.scheduledCues.values.reduce(0,+)
            bubble.model.controlSound(.select);await wait(200)
            precondition(audio.scheduledCues.values.reduce(0,+)==hiddenCount && count(.happy)==4,"Hidden/call-suspended output leaked sound")
            update(row("hidden",.attention,false,"隐藏以后"));await wait(200)
            precondition(count(.happy)==4,"Showing the pet replayed an old completion")
            prefs.clawdSounds=false;director.prepareInteractionAudio(visible:true)
            let mutedCount=audio.scheduledCues.values.reduce(0,+)
            bubble.showComposer();bubble.model.controlSound(.select);bubble.setAwaitingReply(true);await wait(200)
            precondition(audio.scheduledCues.values.reduce(0,+)==mutedCount,"Master mute was ignored")
            let report:[String:Any]=["scheduledCues":Dictionary(uniqueKeysWithValues:audio.scheduledCues.map { ($0.key.rawValue,$0.value) }),"bankUnits":audio.scheduledUnits,"firstOpeningBeforeProjection":true,"inputMenuThoughtReplyOnce":true,"streamAndPaginationDoNotReplay":true,"completionAfterFinalOutput":true,"typingKeepsUICues":true,"acceptedInstantCompletion":true,"cancelledErrorHiddenHistoryMutedSilent":true,"physicalDevice":false]
            let destination=URL(fileURLWithPath:"Artifacts/companion-motion/bubble-audio-checks.json")
            try! JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:destination)
            director.stop();owner.orderOut(nil);defaults.removePersistentDomain(forName:suite)
            print("PASS: native first opening, menu/hover/selection, thought and reply arrival, streaming babble, once-only final completion, voiced output, typing, cancel/error/history/hidden/mute")
            app.terminate(nil)
        };app.run()
    }
}

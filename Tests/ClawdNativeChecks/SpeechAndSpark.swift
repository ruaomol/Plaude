import AppKit
import PiKit
@testable import Plaude

@main struct SpeechAndSparkChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.sfx-spark."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let prefs=InterfacePreferences(defaults:defaults)
            var sounds=Set<String>()
            let start=ProcessInfo.processInfo.systemUptime
            for cue in ClawdSoundCue.allCases {
                let pcm=ClawdSoundEffects.samples(cue)
                precondition(!pcm.isEmpty && pcm.allSatisfy(\.isFinite) && pcm.map(abs).max()!<=0.85 && pcm.map(abs).max()!>0.0001,"Invalid original sound recipe: \(cue)")
                sounds.insert(cue.upstreamName)
            }
            precondition(sounds.count==34)
            let renderTime=ProcessInfo.processInfo.systemUptime-start
            let audio=ClawdAudio(preferences:prefs,dryRun:true);audio.setShown(true)
            audio.cue(.pop);audio.cue(.pop);precondition(audio.cueRequests[.pop]==1)
            prefs.clawdSounds=false;audio.cue(.happy);precondition(audio.cueRequests[.happy]==nil)
            prefs.clawdSounds=true;prefs.clawdMovementSounds=false;audio.cue(.jump);precondition(audio.cueRequests[.jump]==nil)
            prefs.clawdMovementSounds=true;audio.cue(.jump);precondition(audio.cueRequests[.jump]==1)
            audio.setShown(false);audio.cue(.listenStart);precondition(audio.cueRequests[.listenStart]==nil)
            var frames=Set<Data>()
            for i in 0..<35 {
                guard let frame=ClawdSparkAssets.frame(at:Double(i)*0.033,reduced:false),let data=frame.dataProvider?.data else { fatalError("Missing original Claude spark frame") }
                precondition(frame.width>24 && frame.height>24,"Claude spark was rasterized to the old pixel grid")
                let bytes=Data(data as Data);frames.insert(bytes)
            }
            precondition(frames.count>4,"Official Claude spark animation became static")
            let owner=ClawdDesktopPanel(contentRect:CGRect(x:300,y:280,width:120,height:120),styleMask:[.borderless],backing:.buffered,defer:false)
            owner.isReleasedWhenClosed=false;owner.orderFrontRegardless()
            let bubble=ClawdBubbleWindow(),torso=CGRect(x:340,y:300,width:40,height:27),screen=NSScreen.main!.visibleFrame
            @MainActor func capture(_ name:String) {
                let view=bubble.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                view.cacheDisplay(in:view.bounds,to:rep)
                try! rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/"+name+".png"))
            }
            bubble.present(.init(id:"think",kind:.status,text:"",icon:.think),revealed:"",near:torso,screen:screen,owner:owner,reduced:false)
            try! await Task.sleep(for:.milliseconds(160));capture("claude-native-thinking")
            precondition(bubble.frame.size == bubble.model.metrics.thinkingSize && !bubble.hasShadow)
            for dark in [false,true] {
                bubble.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
                bubble.present(.init(id:"reply",kind:.reply,text:"文字还在生成，\n我们可以继续聊。",session:"dialogue",canReply:true,streaming:true),revealed:"文字还在生成，",near:torso,screen:screen,owner:owner,reduced:false)
                try! await Task.sleep(for:.milliseconds(200));capture(dark ? "claude-native-reply-dark":"claude-native-reply-light")
            }
            bubble.appearance=NSAppearance(named:.aqua)
            bubble.present(.init(id:"finished",kind:.reply,text:"接着说，我在。",session:"dialogue",canReply:true),revealed:"接着说，我在。",near:torso,screen:screen,owner:owner,reduced:true)
            capture("claude-native-right-arrow")
            bubble.hide();owner.orderOut(nil);audio.stop();defaults.removePersistentDomain(forName:suite)
            let report:[String:Any] = ["originalRecipes":sounds.count,"nativePCMFiniteAndBounded":"PASS","muteHiddenMovementAndRateLimits":"PASS","distinctOriginalSparkFrames":frames.count,"originalResolution":true,"allSoundColdRenderMilliseconds":renderTime*1000]
            try! JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/speech-spark-checks.json"))
            print("PASS: 34 original Coopanion sound recipes; native bounded PCM, hidden/mute/category/rate gates; original full-resolution Claude spark and animated frames; light/dark reply previews")
            app.terminate(nil)
        }
        app.run()
    }
}

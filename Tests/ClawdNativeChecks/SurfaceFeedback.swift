import AppKit
import SwiftUI
import PiKit
import ImageIO
import UniformTypeIdentifiers
@testable import Plaude

@main struct SurfaceFeedbackChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            let output=URL(fileURLWithPath:"Artifacts/clawd-feedback")
            try! FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
            let suite="local.plaude.surface-feedback."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!,prefs=InterfacePreferences(defaults:defaults)
            prefs.clawdSounds=true;prefs.clawdMovementSounds=false
            let audio=ClawdAudio(preferences:prefs,dryRun:true);audio.setShown(true)
            let owner=ClawdDesktopPanel(contentRect:CGRect(x:400,y:100,width:120,height:120),styleMask:[.borderless],backing:.buffered,defer:false)
            owner.isReleasedWhenClosed=false;owner.isOpaque=false;owner.backgroundColor = .clear;owner.orderFrontRegardless()
            let bubble=ClawdBubbleWindow();bubble.model.sound={ audio.cue($0) }
            bubble.anchor(to:CGRect(x:440,y:110,width:40,height:27),screen:NSScreen.main!.visibleFrame,owner:owner,reduced:false)
            var activations=0,pages=0,returns=0
            bubble.installComposer(FeedbackControls(action:{ activations+=1 },next:{ pages+=1 },back:{ returns+=1 }))
            bubble.showComposer()
            func wait(_ ms:Int=180) async { try! await Task.sleep(for:.milliseconds(ms)) }
            @MainActor func value(_ n:NSObject,_ key:String)->Any? { n.responds(to:NSSelectorFromString(key)) ? n.value(forKey:key):nil }
            @MainActor func nodes(_ object:Any)->[NSObject] {
                guard let n=object as? NSObject else { return [] }
                return [n]+(((value(n,"accessibilityChildren") ?? n.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap { nodes($0) }
            }
            @MainActor func press(_ id:String)->Bool {
                guard let n=nodes(bubble.contentView!).first(where:{value($0,"accessibilityIdentifier") as? String == id}) else { fatalError("Missing control: "+id) }
                return (n as AnyObject).accessibilityPerformPress?() == true
            }
            @MainActor func capture(_ root:NSView)->NSBitmapImageRep {
                root.layoutSubtreeIfNeeded();root.displayIfNeeded()
                let bitmap=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
                root.cacheDisplay(in:root.bounds,to:bitmap);return bitmap
            }
            await wait()
            let before=audio.scheduledCues[.select] ?? 0
            precondition(press("feedback.enabled"));await wait()
            precondition(activations==1 && audio.scheduledCues[.select]==before+1,"Accessible activation lost its action/sound or emitted twice")
            _=press("feedback.disabled");await wait()
            precondition(activations==1 && audio.scheduledCues[.select]==before+1,"Disabled control activated or emitted sound")
            prefs.clawdSounds=false
            precondition(press("feedback.enabled"));await wait()
            precondition(activations==2 && audio.scheduledCues[.select]==before+1,"Master mute did not silence control feedback")
            prefs.clawdSounds=true
            bubble.model.controlSound(.tick);bubble.model.controlSound(.tick);bubble.model.controlSound(.tick)
            precondition(audio.scheduledCues[.tick]==1,"Fast pointer crossings stacked ticks")
            await wait(130);bubble.model.controlSound(.tick)
            precondition(audio.scheduledCues[.tick]==2,"Hover feedback did not rearm")
            @MainActor func find<T:NSView>(_ type:T.Type,_ root:NSView)->T? {
                if let view=root as? T { return view };return root.subviews.lazy.compactMap { find(type,$0) }.first
            }
            let arrow=find(ClawdReplyArrowButton.self,bubble.contentView!)!
            let arrowCount=audio.scheduledCues[.select] ?? 0
            arrow.performClick(nil);await wait()
            precondition(pages==1 && audio.scheduledCues[.select]==arrowCount+1,"Native next-page lost activation feedback")
            arrow.allowsSingle=false;arrow.performClick(nil);await wait()
            precondition(pages==1 && audio.scheduledCues[.select]==arrowCount+1,"Disabled page advanced or emitted a click")
            bubble.showMenu([.init(id:"verify",title:"快捷对话",icon:.context,symbol:.chat,perform:{ activations+=1 })])
            await wait();let menuCount=audio.scheduledCues[.select] ?? 0
            precondition(press("clawd.menu.verify"));await wait()
            precondition(activations==3 && audio.scheduledCues[.select]==menuCount+1,"Menu activation did not use one native feedback cue")
            precondition(ClawdSymbol.symbol(.voice)=="Voice" && ClawdSymbol.symbol(.phone)=="Phone","Quick voice entry diverged from the main composer's Voice glyph")
            bubble.hide();owner.orderOut(nil)

            // Render the glyph state independently of its unchanged native hit target.
            let probe=IconProbe(),iconRoot=ClawdSurfaceHosting(rootView:FeedbackIcons(probe:probe))
            let window=NSWindow(contentRect:CGRect(x:120,y:120,width:260,height:60),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.isOpaque=false;window.backgroundColor = .clear;window.contentView=iconRoot;window.orderFrontRegardless()
            await wait();let still=capture(iconRoot).representation(using:.png,properties:[:])!
            probe.hovered=true;await wait(220)
            let hover=capture(iconRoot).representation(using:.png,properties:[:])!
            precondition(still != hover && iconRoot.bounds.size==CGSize(width:260,height:60),"Hover changed no glyphs or stretched the layout")
            try! hover.write(to:output.appendingPathComponent("hover-icons.png"))
            probe.reduced=true;probe.hovered=false;await wait();let reduced=capture(iconRoot).representation(using:.png,properties:[:])!
            probe.hovered=true;await wait(220)
            precondition(reduced==capture(iconRoot).representation(using:.png,properties:[:])!,"Reduced motion still moved local glyphs")
            window.orderOut(nil)

            // Hold the authored cel fixed: changes must come from the added
            // object drift/sway, not the star's existing sparkle animation.
            for dream in ClawdDaydream.allCases {
                var frames=Set<Data>()
                for t in [0.0,1.3,2.7,4.1] {
                    let motion=ClawdDreamMotion(dream:dream,time:t)
                    precondition(abs(motion.x)<=0.3 && abs(motion.y)<=0.85 && abs(motion.rotation)<=2.2)
                    let root=ClawdSurfaceHosting(rootView:ClawdSpriteStage(layers:ClawdDreamComposition.layers(dream,tick:0),motion:motion))
                    root.frame=CGRect(x:0,y:0,width:72,height:54)
                    frames.insert(capture(root).representation(using:.png,properties:[:])!)
                    let frozen=ClawdDreamMotion(dream:dream,time:t,reduced:true)
                    precondition(frozen.x==0 && frozen.y==0 && frozen.rotation==0)
                }
                precondition(frames.count>=3,"Thought object still behaves like a static sticker: "+dream.rawValue)
            }
            let thoughts=ClawdSurfaceHosting(rootView:MotionThoughtBoard())
            window.setContentSize(CGSize(width:600,height:130));window.contentView=thoughts;window.orderFrontRegardless()
            await wait()
            let dest=CGImageDestinationCreateWithURL(output.appendingPathComponent("thought-float.gif") as CFURL,UTType.gif.identifier as CFString,60,nil)!
            CGImageDestinationSetProperties(dest,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
            var motionFrames=Set<Data>()
            for i in 0..<60 {
                let bitmap=capture(thoughts),data=bitmap.representation(using:.png,properties:[:])!
                motionFrames.insert(data)
                if i==18 { try! data.write(to:output.appendingPathComponent("thought-float.png")) }
                CGImageDestinationAddImage(dest,bitmap.cgImage!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:1.0/15,kCGImagePropertyGIFUnclampedDelayTime:1.0/15]] as CFDictionary)
                await wait(67)
            }
            precondition(CGImageDestinationFinalize(dest) && motionFrames.count>30,"Native thought timeline did not animate")
            window.orderOut(nil);audio.stop();defaults.removePersistentDomain(forName:suite)
            print("PASS: real native/AX control activation, single feedback cue, disabled/mute, hover rate gate, menu/native paging, shared Voice glyph, glyph hover/reduced motion, nine independently drifting/swaying thought objects, native 60-frame motion preview")
            app.terminate(nil)
        };app.run()
    }
}

private struct FeedbackControls:View {
    let action:()->Void
    let next:()->Void
    let back:()->Void
    var body:some View {
        HStack {
            ClawdButton(action:action) { ClawdSymbol(kind:.microphone).frame(width:16,height:16).padding(4) }
                .accessibilityIdentifier("feedback.enabled")
            ClawdButton(action:action) { ClawdSymbol(kind:.voice).frame(width:16,height:16).padding(4) }
                .disabled(true).accessibilityIdentifier("feedback.disabled")
            ClawdReplyArrow(kind:.reply,size:14,label:"下一页",action:next,returnToInput:back).frame(width:24,height:24)
        }.buttonStyle(ClawdButtonStyle())
    }
}
private final class IconProbe:ObservableObject {
    @Published var hovered=false
    @Published var reduced=false
}
private struct FeedbackIcons:View {
    @ObservedObject var probe:IconProbe
    var body:some View {
        HStack(spacing:24) {
            ClawdMenuIcon(symbol:.settings).frame(width:20,height:20)
            ClawdMenuIcon(symbol:.chat).frame(width:20,height:20)
            ClawdSymbol(kind:.voice).frame(width:20,height:20)
            ClawdSymbol(kind:.microphone).frame(width:20,height:20)
        }.frame(width:260,height:60).foregroundStyle(Theme.text).background(Theme.canvas)
            .environment(\.cdsIconHovered,probe.hovered).environment(\.plaudeReduceMotion,probe.reduced)
    }
}
private struct MotionThoughtBoard:View {
    var body:some View {
        HStack(spacing:0) {
            ForEach([ClawdDaydream.stars,.coffee,.book,.music,.breeze],id:\.self) { dream in
                MotionThoughtTile(dream:dream)
            }
        }.frame(width:600,height:130).background(Color(hex:0xfaf9f5)).environment(\.colorScheme,.light)
    }
}
private struct MotionThoughtTile:View {
    let dream:ClawdDaydream
    @StateObject private var model=ClawdBubbleModel()
    var body:some View {
        VStack(spacing:2) {
            ClawdCompanionBubble(model:model)
            if let image=ClawdArtworkSource.image("clawd-static-base.svg") {
                Image(nsImage:image).resizable().interpolation(.none).frame(width:40,height:128/3)
                    .offset(y:-16).frame(width:40,height:24,alignment:.top).clipped()
            }
        }.frame(width:120,height:130).onAppear {
            model.width=model.metrics.thoughtSize.width;model.height=model.metrics.thoughtSize.height;model.tailX=model.width/2
            model.content = .init(id:dream.rawValue,kind:.daydream,text:"",dream:dream)
        }
    }
}

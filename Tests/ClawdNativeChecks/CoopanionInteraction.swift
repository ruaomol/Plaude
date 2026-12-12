import AppKit
import WebKit
import PiKit
@testable import Plaude

@main struct CoopanionInteractionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run();print("PASS: pinned Coopanion component in native WebKit; native action identity and stale rejection; pointer linger; control held under resize; original motion/size/hover rules in JavaScriptCore; source and light/dark evidence");app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func wait(_ label:String,_ check:()->Bool) async throws {
        for _ in 0..<160 { if check() { return };try await Task.sleep(for:.milliseconds(25)) }
        throw RPCError("Timed out: "+label)
    }
    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/orb-cordis-integration")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let actor=ClawdDesktopHitView(frame:CGRect(x:0,y:0,width:120,height:120))
        let owner=NSPanel(contentRect:CGRect(x:500,y:100,width:120,height:120),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        owner.contentView=actor;owner.backgroundColor = .clear;owner.isOpaque=false;owner.orderFrontRegardless()
        actor.artwork.display("clawd-idle-follow.svg",reduced:false)
        let tools=ClawdHoverTools();var actions=[String]();tools.perform={actions.append($0)}
        defer { tools.stop();actor.artwork.stop();owner.orderOut(nil) }
        try await wait("actor and component") { !tools.webView.isLoading && actor.artwork.displayedAsset == "clawd-idle-follow.svg" && actor.artwork.animatedBodyRect != nil }
        let screen=NSScreen.screens.first{$0.visibleFrame.contains(CGPoint(x:owner.frame.midX,y:owner.frame.midY))}!.visibleFrame
        let body=owner.convertToScreen(actor.convert(actor.artwork.animatedBodyRect!,from:actor.artwork))
        let choices:[ClawdHoverTools.Action]=[
            .init(id:"chat",title:"与小 C 聊聊",glyph:ClawdHoverTools.glyph("Chat")),
            .init(id:"dictation",title:"语音输入",glyph:ClawdHoverTools.glyph("Microphone")),
            .init(id:"voice",title:"语音通话",glyph:ClawdHoverTools.glyph("Phone"))
        ]
        precondition(choices.allSatisfy{!$0.glyph.isEmpty},"Hover actions lost the actual Claude icon font")
        func update(_ cursor:CGPoint,_ dark:Bool=false,_ newBody:CGRect?=nil) { tools.update(body:newBody ?? body,screen:screen,owner:owner,cursor:cursor,enabled:true,dark:dark,reduced:false,actions:choices) }
        update(CGPoint(x:body.midX,y:body.midY))
        for _ in 0..<120 {
            if (try? await tools.webView.evaluateJavaScript("!document.querySelector('#tools').hidden && document.querySelectorAll('.tool').length===3 && getComputedStyle(document.querySelector('.tool')).width==='28px'")) as? Bool == true { break }
            update(CGPoint(x:body.midX,y:body.midY));try await Task.sleep(for:.milliseconds(25))
        }
        let buttonsReady=(try await tools.webView.evaluateJavaScript("!document.querySelector('#tools').hidden && document.querySelectorAll('.tool').length===3")) as? Bool == true
        if !buttonsReady {
            let debug=(try? await tools.webView.evaluateJavaScript("({html:document.body.innerHTML,update:typeof window.plaudePetToolsUpdate,url:location.href,theme:document.documentElement.dataset.theme})")) ?? "no document"
            throw RPCError("Original hover component failed: \(debug); \(tools.failure ?? "no bridge failure")")
        }
        let box=tools.window.frame
        let overButton=CGPoint(x:box.midX,y:box.maxY-24)
        update(overButton);try await Task.sleep(for:.milliseconds(60));update(overButton,false,body.offsetBy(dx:90,dy:40))
        precondition(tools.window.frame == box,"An action moved away from the pointer during body/size changes")
        _=try await tools.webView.evaluateJavaScript("document.querySelector('[data-action=chat]').click();void 0")
        try await wait("real native action") { actions == ["chat"] }
        _=try await tools.webView.evaluateJavaScript("document.querySelector('[data-action=dictation]').click();void 0")
        try await wait("dictation stays separate from call") { actions == ["chat","dictation"] }
        _=try await tools.webView.evaluateJavaScript("window.webkit.messageHandlers.petTools.postMessage({action:'action',value:'voice',generation:'expired'});void 0")
        try await Task.sleep(for:.milliseconds(60));precondition(actions == ["chat","dictation"],"A stale component identity reached a native action")
        for dark in [false,true] {
            update(overButton,dark);try await Task.sleep(for:.milliseconds(220))
            let image=try await tools.webView.takeSnapshot(configuration:nil)
            try NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(dark ? "dark-hover-tools.png":"light-hover-tools.png"))
        }
        let far=CGPoint(x:screen.minX-100,y:screen.minY-100)
        update(far);try await Task.sleep(for:.milliseconds(900));update(far)
        try await Task.sleep(for:.milliseconds(200));update(far)
        let controlsHidden=(try await tools.webView.evaluateJavaScript("document.querySelector('#tools').hidden")) as? Bool == true
        precondition(controlsHidden,"Hover controls did not leave after the original 0.8 s linger")
        let hold=ClawdCoopanionBubbleHold(),point=CGPoint(x:20,y:20)
        hold.open(at:point)
        precondition(!hold.containsEntry(point,in:CGRect(x:100,y:100,width:100,height:100)))
        precondition(!hold.containsEntry(point,in:CGRect(x:0,y:0,width:100,height:100)),"A bubble animation captured a stationary pointer")
        _=hold.containsEntry(CGPoint(x:120,y:20),in:CGRect(x:0,y:0,width:100,height:100))
        precondition(hold.containsEntry(point,in:CGRect(x:0,y:0,width:100,height:100)))
        let motion=ClawdCoopanionMotion(body:body,window:owner.frame,screen:screen)!
        precondition(motion.walk(to:owner.frame.origin.applying(.init(translationX:200,y:80))))
        var frames=[[String:Any]](),previous=owner.frame.origin,maxStep=0.0
        for i in 0..<480 {
            let frame=motion.step(1/60)!,origin=motion.windowOrigin(frame)
            maxStep=max(maxStep,hypot(origin.x-previous.x,origin.y-previous.y));previous=origin
            frames.append(["t":Double(i)/60,"x":origin.x,"y":origin.y,"tilt":frame.tilt,"sx":frame.scaleX,"sy":frame.scaleY,"mode":frame.mode])
            if frame.mode == "idle" { break }
        }
        try JSONSerialization.data(withJSONObject:["commit":"8829fd4fd0916f2c65f824daa63e503eff042b8a","screen":NSStringFromRect(screen),"body":NSStringFromRect(body),"window":NSStringFromRect(owner.frame),"largestFrameStep":maxStep,"motionFrames":frames,"nativeActions":actions],options:[.prettyPrinted]).write(to:folder.appendingPathComponent("coopanion-native-interaction.json"))
        if maxStep>=2 || frames.last?["mode"] as? String != "idle" { throw RPCError("Native original motion: largest step \(maxStep), last \(frames.last ?? [:]), window \(owner.frame), body \(body), screen \(screen)") }
        let spring=ClawdCoopanionSizeSpring(1);spring.set(1.6)
        for _ in 0..<40 { _=spring.step(1/60) }
        precondition(abs(spring.step(1/60)!.0-1.6)<0.001)
    }
}

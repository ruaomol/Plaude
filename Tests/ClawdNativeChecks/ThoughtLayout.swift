import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct ThoughtLayoutChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.thought-layout."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!,prefs=InterfacePreferences(defaults:defaults)
            prefs.desktopClawdDetached=true;prefs.motion="reduced";prefs.clawdSounds=false
            var allocating:CheckedContinuation<JSON,Error>?,pending:CheckedContinuation<JSON,Error>?,cancels=0
            let transport=ClawdSessionTransport(request:{ method,_,_ in
                try await withCheckedThrowingContinuation { continuation in
                    if method=="session/new" { allocating=continuation } else { pending=continuation }
                }
            },notify:{ method,_ in if method=="session/cancel" { cancels += 1 } },bridge:{ _,_,_ in .null })
            let store=AppStore(starting:false,defaults:defaults,companionTransport:transport);store.isConnected=true
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,pointerLocation:{.zero})
            try! await Task.sleep(for:.milliseconds(180));controller.showQuickChat()
            try! await Task.sleep(for:.milliseconds(160))
            let bubble=app.windows.first { $0.identifier?.rawValue=="PlaudeClawdBubble" } as! ClawdBubbleWindow
            bubble.appearance=NSAppearance(named:.aqua)
            @MainActor func editor(_ view:NSView)->ComposerTextView? {
                if let field=view as? ComposerTextView { return field }
                return view.subviews.lazy.compactMap { editor($0) }.first
            }
            @MainActor func capture(_ name:String,_ window:NSWindow)->NSBitmapImageRep {
                let view=window.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                view.cacheDisplay(in:view.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/"+name+".png"))
                return bitmap
            }
            @MainActor func checkThought(_ bitmap:NSBitmapImageRep) {
                var xs:[Int]=[],opaqueDark=0
                for y in 0..<bitmap.pixelsHigh { for x in 0..<bitmap.pixelsWide {
                    let color=bitmap.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!
                    if x<2 || x>=bitmap.pixelsWide-2 { precondition(color.alphaComponent<0.01,"Thought chrome or content reached a native window edge") }
                    if color.alphaComponent>0.8 && color.redComponent<0.3 && color.greenComponent<0.3 && color.blueComponent<0.3 { opaqueDark += 1 }
                    if color.alphaComponent>0.7 && color.redComponent>0.65 && color.greenComponent<0.65 && color.blueComponent<0.55 && color.redComponent>color.greenComponent+0.12 { xs.append(x) }
                } }
                let faceAlpha=bitmap.colorAt(x:bitmap.pixelsWide/4,y:bitmap.pixelsHigh/2)!.alphaComponent
                precondition(faceAlpha>0.6 && faceAlpha<=0.92,"Thought paper fill is too transparent or fully opaque: \(faceAlpha)")
                precondition(xs.count>15,"Claude spark is missing or clipped away")
                precondition(abs(Double(xs.min()!+xs.max()!)/2-Double(bitmap.pixelsWide-1)/2)<3,"Spark was pushed out of the center by hidden controls")
                precondition(opaqueDark==0,"A stop square or text leaked into the spark-only thought")
            }
            let original=editor(bubble.contentView!)!
            _=capture("input-toolbar-refined",bubble)
            controller.quickDraft="Start fixture";controller.submitQuickChat()
            while allocating==nil { await Task.yield() }
            try! await Task.sleep(for:.milliseconds(150))
            precondition(bubble.model.awaitingReply && bubble.frame.size==bubble.model.metrics.thinkingSize && editor(bubble.contentView!)===original && !original.isEditable)
            checkThought(capture("waiting-only-spark",bubble))
            allocating!.resume(returning:.object(["sessionId":.string("thought-fixture")]));allocating=nil
            while pending==nil || controller.quickSubmitting { await Task.yield() }
            try! await Task.sleep(for:.milliseconds(150))
            checkThought(capture("waiting-prompt-only-spark",bubble))
            bubble.cancelOperation(nil);try! await Task.sleep(for:.milliseconds(70))
            precondition(cancels==1,"Escape no longer stops the live request after removing its visual waiting button")
            pending!.resume(returning:.object(["stopReason":.string("cancelled")]));pending=nil
            try! await Task.sleep(for:.milliseconds(150))
            precondition(!bubble.model.awaitingReply && editor(bubble.contentView!)===original)
            controller.quickDraft="A preserved follow-up draft";store.sessionTitle="一个很长的会话名称 · A long conversation title"
            try! await Task.sleep(for:.milliseconds(120));_ = capture("input-toolbar-long-title",bubble)
            precondition(bubble.frame.height<=bubble.model.metrics.composerMaxHeight)
            controller.stop();defaults.removePersistentDomain(forName:suite)

            // Stronger than a fixed window-size assertion: even an oversized
            // retained editor must contribute zero geometry while waiting.
            let owner=ClawdDesktopPanel(contentRect:CGRect(x:300,y:180,width:120,height:120),styleMask:[.borderless],backing:.buffered,defer:false)
            owner.isReleasedWhenClosed=false;owner.orderFrontRegardless()
            let surface=ClawdBubbleWindow();surface.appearance=NSAppearance(named:.aqua)
            surface.installComposer(Text("Oversized retained editor").frame(width:600,height:500))
            let screen=NSScreen.main!.visibleFrame
            for width in [34.0,40,56,70] {
                for upper in [false,true] {
                    let body=CGRect(x:screen.midX,y:upper ? screen.maxY-28:screen.minY+90,width:width,height:27)
                    surface.anchor(to:body,screen:screen,owner:owner,reduced:true,bodyWidth:width)
                    surface.showComposer();surface.setAwaitingReply(true)
                    try! await Task.sleep(for:.milliseconds(60))
                    let metrics=ClawdSurfaceMetrics(bodyWidth:width)
                    precondition(surface.frame.size==metrics.thinkingSize && surface.model.tailOnTop==upper)
                    checkThought(capture("thought-bounds-\(Int(width))-\(upper ? "below":"above")",surface))
                    surface.hide()
                }
            }
            surface.hide();owner.orderOut(nil)
            let board=NSHostingView(rootView:ThoughtContrastBoard())
            let window=NSWindow(contentRect:CGRect(x:60,y:60,width:660,height:240),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=board;window.orderFrontRegardless()
            try! await Task.sleep(for:.milliseconds(160));_ = capture("thought-background-contrast",window)
            window.orderOut(nil)
            print("PASS: real first-request wait reproduced and fixed; spark-only content centered with clear native edges; retained input, Escape cancellation, eight scale/tail bounds and light/dark/color background preview")
            app.terminate(nil)
        };app.run()
    }
}
private struct ThoughtContrastBoard:View {
    let colors:[UInt32]=[0xfaf9f5,0x1e1f24,0xbcd7ec,0xd97757,0x899c85]
    var body:some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                ForEach(Array(colors.enumerated()),id:\.offset) { index,color in
                    ContrastTile(color:color,dark:false,dream:index==0 ? nil:.coffee)
                }
            }
            HStack(spacing:0) {
                ForEach(Array(colors.enumerated()),id:\.offset) { _,color in
                    ContrastTile(color:color,dark:true,dream:.book)
                }
            }
        }.frame(width:660,height:240)
    }
}
private struct ContrastTile:View {
    let color:UInt32
    let dark:Bool
    let dream:ClawdDaydream?
    @StateObject private var model=ClawdBubbleModel()
    var body:some View {
        ClawdCompanionBubble(model:model).frame(width:132,height:120)
            .background(Color(hex:UInt(color))).environment(\.colorScheme,dark ? .dark:.light)
            .onAppear {
                model.width=model.metrics.thinkingSize.width;model.height=model.metrics.thinkingSize.height
                model.tailX=model.width/2;model.reduced=true
                model.content = .init(id:"contrast",kind:dream == nil ? .status:.daydream,text:"",icon:.think,dream:dream)
            }
    }
}

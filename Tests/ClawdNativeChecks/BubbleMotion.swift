import AppKit
import PiKit
@testable import Plaude

/// Production native windows, actual routed keys and a suspended ACP fixture.
/// Samples real intermediate frames; no user profile or microphone is used.
@main struct BubbleMotionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.bubble-motion."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let folder=URL(fileURLWithPath:"Artifacts/companion-motion",isDirectory:true)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let temp=FileManager.default.temporaryDirectory.appendingPathComponent(suite,isDirectory:true)
            try! FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
            var allocating:CheckedContinuation<JSON,Error>?,pending:CheckedContinuation<JSON,Error>?
            let transport=ClawdSessionTransport(request:{ method,_,_ in
                try await withCheckedThrowingContinuation { c in if method=="session/new" { allocating=c } else { pending=c } }
            },notify:{_,_ in },bridge:{_,_,_ in .null})
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:temp.appendingPathComponent("index.json"),companionTransport:transport)
            store.isConnected=true;store.draft="主界面草稿"
            let screen=NSScreen.main!.visibleFrame
            defaults.set([screen.midX-60,screen.minY+200],forKey:"desktopClawdPosition")
            let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdDetached=true;prefs.motion="system";prefs.clawdSounds=false
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,pointerLocation:{.zero})
            func wait(_ ms:Int) async { try! await Task.sleep(for:.milliseconds(ms)) }
            await wait(220);app.activate(ignoringOtherApps:true);controller.showQuickChat();await wait(45)
            let bubble=app.windows.first{$0.identifier?.rawValue=="PlaudeClawdBubble"} as! ClawdBubbleWindow
            @MainActor func findEditor(_ view:NSView)->ComposerTextView? {
                (view as? ComposerTextView) ?? view.subviews.lazy.compactMap { findEditor($0) }.first
            }
            let editor=findEditor(bubble.contentView!)!
            @MainActor func key(_ text:String) {
                app.sendEvent(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:bubble.windowNumber,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:0)!)
            }
            @MainActor func capture(_ name:String) {
                let host=bubble.contentView!;host.layoutSubtreeIfNeeded();host.displayIfNeeded()
                let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                host.cacheDisplay(in:host.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
            }
            key("x");await wait(40)
            precondition(controller.quickDraft=="x" && bubble.firstResponder === editor,"Input arrival stole native keyboard focus")
            let inputArrival=bubble.model.surfaceArrival
            precondition(inputArrival.kind == .input)
            controller.showQuickChat();await wait(260)
            precondition(bubble.model.surfaceArrival==inputArrival && findEditor(bubble.contentView!) === editor,"Refocusing restarted input arrival or replaced its editor")
            editor.setMarkedText("ni",selectedRange:NSRange(location:2,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
            controller.showQuickChat();await wait(30)
            precondition(editor.hasMarkedText(),"Animated input reopening committed IME text")
            editor.unmarkText();editor.setSelectedRange(NSRange(location:0,length:1))
            controller.showConversationMenu();await wait(35);capture("menu-arriving")
            let menuArrival=bubble.model.surfaceArrival
            precondition(menuArrival.kind == .menu && menuArrival.revision==inputArrival.revision+1)
            await wait(230);capture("menu-settled")
            precondition(bubble.model.surfaceArrival==menuArrival,"Menu projection replayed its arrival")
            bubble.dismissInteraction();await wait(240)
            precondition(findEditor(bubble.contentView!) === editor && bubble.firstResponder === editor && editor.selectedRange()==NSRange(location:0,length:1),"Menu transition lost editor, selection or focus")
            controller.quickDraft="Motion fixture";await wait(100);capture("input-before-thinking")
            controller.submitQuickChat()
            while allocating==nil { await Task.yield() }
            var samples:[[String:Double]]=[]
            @MainActor func sample(_ stage:String,_ count:Int) async {
                for n in 0..<count {
                    await wait(22)
                    precondition(findEditor(bubble.contentView!) === editor,"Thought handoff replaced the native editor")
                    let r=bubble.frame
                    precondition(screen.insetBy(dx:6,dy:6).contains(r) && r.width>=40 && r.height>=30,"Handoff escaped the screen or collapsed its window")
                    samples.append(["stage":stage=="shrinking" ? 0:1,"width":r.width,"height":r.height])
                    if n==1 || n==4 || n==count-1 { capture(stage+"-"+String(n)) }
                }
            }
            await sample("shrinking",12)
            precondition(bubble.model.awaitingReply && bubble.frame.size==bubble.model.metrics.thinkingSize,"Thought did not settle at its own compact size")
            bubble.resizeComposer(height:24) // Hidden thinking content must not overwrite the editor's destination.
            allocating!.resume(returning:.object(["sessionId":.string("motion-session")]));allocating=nil
            while pending==nil { await Task.yield() }
            pending!.resume(returning:.object(["stopReason":.string("cancelled")]));pending=nil
            while controller.quickSubmitting || bubble.model.awaitingReply { await wait(10) }
            await sample("expanding",12)
            precondition(bubble.frame.width==bubble.model.metrics.width && bubble.frame.height>80 && bubble.frame.height<=bubble.model.metrics.composerMaxHeight,"Returning input kept thinking's height or a blank shell")
            precondition(bubble.isKeyWindow && bubble.firstResponder === editor && editor.isEditable)
            key("y");await wait(60);precondition(controller.quickDraft=="y","Input did not accept actual keys after thought handoff")
            for _ in 0..<3 { bubble.setAwaitingReply(true);await wait(25);bubble.setAwaitingReply(false);await wait(25) }
            await wait(300)
            precondition(findEditor(bubble.contentView!) === editor && controller.quickDraft=="y" && bubble.firstResponder === editor && bubble.frame.width==bubble.model.metrics.width,"Rapid handoff left stale layout/focus")
            prefs.motion="reduced";await wait(180);bubble.setAwaitingReply(true)
            precondition(bubble.frame.size==bubble.model.metrics.thinkingSize,"Reduce Motion retained animated intermediate geometry")
            bubble.setAwaitingReply(false);await wait(80)
            precondition(findEditor(bubble.contentView!) === editor && controller.quickDraft=="y" && store.draft=="主界面草稿")
            precondition(ClawdSymbol.symbol(.read)=="Book","Reader does not use the original Claude open-book glyph")
            capture("input-settled")
            let unique=Set(samples.map { Int(($0["width"]! * 10).rounded()) })
            precondition(unique.count>=4,"No actual intermediate handoff frames were sampled")
            let report:[String:Any]=["intermediateFrames":samples,"distinctWidths":unique.count,"editorIdentityPreserved":true,"keysDuringArrivalAndAfterThinking":true,"IMEAndSelectionPreserved":true,"menuArrivalOnce":true,"rapidHandoffStable":true,"reducedMotionImmediate":true,"mainDraftIsolated":true,"readerGlyph":"Book"]
            try! JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("native-motion-checks.json"))
            controller.stop();defaults.removePersistentDomain(forName:suite);try! FileManager.default.removeItem(at:temp)
            print("PASS: real native input/menu arrival, \(unique.count) intermediate handoff widths, persistent editor/focus/IME, rapid reversal, reduced motion and original open-book glyph")
            app.terminate(nil)
        };app.run()
    }
}

import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct ComposerCallActionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            let folder=URL(fileURLWithPath:"Artifacts/composer-call-action")
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let suite="local.plaude.composer-call-action."+UUID().uuidString,defaults:UserDefaults
            defaults=UserDefaults(suiteName:suite)!
            let store=AppStore(starting:false,defaults:defaults),prefs=InterfacePreferences(defaults:defaults)
            store.isConnected=true;prefs.motion="reduced";prefs.clawdSounds=false;prefs.desktopClawdDetached=true
            var calls=0;prefs.startComposerCall={ calls+=1 }
            let window=NSWindow(contentRect:CGRect(x:300,y:200,width:680,height:170),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false
            window.contentView=NSHostingView(rootView:ComposerView().environmentObject(store).environmentObject(prefs).environment(\.plaudeReduceMotion,true))
            window.makeKeyAndOrderFront(nil)
            @MainActor func wait() async { try! await Task.sleep(for:.milliseconds(180)) }
            @MainActor func value(_ n:NSObject,_ key:String)->Any? { n.responds(to:NSSelectorFromString(key)) ? n.value(forKey:key):nil }
            @MainActor func nodes(_ object:Any)->[NSObject] {
                guard let n=object as? NSObject else { return [] }
                return [n]+(((value(n,"accessibilityChildren") ?? n.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap { nodes($0) }
            }
            @MainActor func button(_ root:NSView,_ id:String)->NSObject {
                guard let n=nodes(root).first(where:{value($0,"accessibilityIdentifier") as? String == id}) else { fatalError("Missing primary control: "+id) };return n
            }
            @MainActor func editor(_ root:NSView)->ComposerTextView? { (root as? ComposerTextView) ?? root.subviews.lazy.compactMap { editor($0) }.first }
            @MainActor func capture(_ root:NSView,_ name:String) {
                root.layoutSubtreeIfNeeded();let bitmap=root.bitmapImageRepForCachingDisplay(in:root.bounds)!;root.cacheDisplay(in:root.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
            }
            await wait();let root=window.contentView!,input=editor(root)!
            let empty=button(root,"composer.primary.call");precondition(value(empty,"isAccessibilityEnabled") as? Bool == true)
            precondition((empty as AnyObject).accessibilityPerformPress?() == true);await wait()
            precondition(calls==1 && store.draft.isEmpty,"Empty composer sent a message instead of opening a call")
            capture(root,"main-empty-call")
            input.string="你好 👩🏽‍💻";NotificationCenter.default.post(name:NSText.didChangeNotification,object:input);await wait()
            _=button(root,"composer.primary.send");precondition(store.draft==input.string && editor(root) === input);capture(root,"main-draft-send")
            store.draft="";await wait();_=button(root,"composer.primary.call")
            store.attachments=[Attachment(url:URL(fileURLWithPath:"/tmp/plaude-call-action.txt"),block:.object([:]))];await wait()
            _=button(root,"composer.primary.send");precondition(calls==1,"Attachment-only composer became a call")
            store.attachments=[];store.isRunning=true;await wait();_=button(root,"composer.primary.stop");capture(root,"main-running-stop")
            store.isRunning=false;await wait()
            store.mode = .code
            window.contentView=NSHostingView(rootView:CodeComposerView(home:false,branch:"").environmentObject(store).environmentObject(prefs).environment(\.plaudeReduceMotion,true))
            await wait();let code=window.contentView!
            let codeCall=button(code,"composer.primary.call");precondition((codeCall as AnyObject).accessibilityPerformPress?() == true);await wait();precondition(calls==2)
            capture(code,"code-empty-call")
            store.draft="继续修改";await wait();_=button(code,"composer.primary.send")
            store.draft="";store.isRunning=true;await wait();_=button(code,"composer.primary.stop")
            store.isRunning=false;store.mode = .chat;await wait()
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,pointerLocation:{.zero})
            await wait();controller.showQuickChat();await wait()
            let bubble=app.windows.first { $0.identifier?.rawValue=="PlaudeClawdBubble" } as! ClawdBubbleWindow
            let bubbleRoot=bubble.contentView!,quick=editor(bubbleRoot)!
            _=button(bubbleRoot,"companion.primary.call");capture(bubbleRoot,"pet-empty-call")
            quick.string="继续修改";NotificationCenter.default.post(name:NSText.didChangeNotification,object:quick);await wait()
            _=button(bubbleRoot,"companion.primary.send")
            precondition(editor(bubbleRoot) === quick && controller.quickDraft=="继续修改");capture(bubbleRoot,"pet-draft-send")
            controller.quickDraft="";await wait()
            // No microphone access: the disconnected controller can expose its
            // real call panel/error without starting recording or a backend.
            store.isConnected=false;await wait()
            let petCall=button(bubbleRoot,"companion.primary.call")
            precondition((petCall as AnyObject).accessibilityPerformPress?() == true);await wait()
            precondition(app.windows.contains { $0.identifier?.rawValue=="PlaudeClawdCall" && $0.isVisible })
            precondition(controller.callController.phase == .ended && controller.callController.error != nil)
            controller.stop();window.orderOut(nil);defaults.removePersistentDomain(forName:suite)
            print("PASS: native chat/code/pet empty-to-call, Unicode draft-to-send, stop priority, attachment-only send, unchanged editor identity, call press routing; no microphone or backend started")
            app.terminate(nil)
        };app.run()
    }
}

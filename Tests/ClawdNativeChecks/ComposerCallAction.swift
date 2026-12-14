import AppKit
import SwiftUI
import PiKit
import PiriAssistant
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
            let assistant = PlaudeAssistant(profile: store.profile, window: nil, openMain: {})
            store.bindCuet(assistant, openMain: {})
            var calls=0
            store.makeConversationVoice = { store in
                calls += 1
                return ConversationVoiceController(store: store, voice: VoiceInput(requestMicrophone: { false }, makeSession: { fatalError("unexpected mic") }))
            }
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
            store.sessionID = "chat-existing"
            await wait();let root=window.contentView!,input=editor(root)!
            let empty=button(root,"composer.primary.call");precondition(value(empty,"isAccessibilityEnabled") as? Bool == true)
            precondition((empty as AnyObject).accessibilityPerformPress?() == true);await wait()
            precondition(calls==1 && store.draft.isEmpty,"Empty composer sent a message instead of opening a call")
            precondition(store.conversationVoice?.mode == .chat && !store.companionInCall && store.conversationVoice?.voice.error != nil)
            store.conversationVoice?.end(); await wait()
            capture(root,"main-empty-call")
            input.string="你好 👩🏽‍💻";NotificationCenter.default.post(name:NSText.didChangeNotification,object:input);await wait()
            _=button(root,"composer.primary.send");precondition(store.draft==input.string && editor(root) === input);capture(root,"main-draft-send")
            store.draft="";await wait();_=button(root,"composer.primary.call")
            store.attachments=[Attachment(url:URL(fileURLWithPath:"/tmp/plaude-call-action.txt"),block:.object([:]))];await wait()
            _=button(root,"composer.primary.send");precondition(calls==1,"Attachment-only composer became a call")
            store.attachments=[];store.isRunning=true;await wait();_=button(root,"composer.primary.stop");capture(root,"main-running-stop")
            store.isRunning=false;await wait()
            store.mode = .code
            store.sessionID = "code-existing"
            window.contentView=NSHostingView(rootView:CodeComposerView(home:false,branch:"").environmentObject(store).environmentObject(prefs).environment(\.plaudeReduceMotion,true))
            await wait();let code=window.contentView!
            let codeCall=button(code,"composer.primary.call");precondition((codeCall as AnyObject).accessibilityPerformPress?() == true);await wait();precondition(calls==2)
            precondition(store.conversationVoice?.mode == .code && !store.companionInCall)
            store.conversationVoice?.end(); await wait()
            capture(code,"code-empty-call")
            store.draft="继续修改";await wait();_=button(code,"composer.primary.send")
            store.draft="";store.isRunning=true;await wait();_=button(code,"composer.primary.stop")
            store.isRunning=false;store.mode = .chat;await wait()
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,pointerLocation:{.zero})
            await wait();controller.showQuickChat();await wait()
            let bubble=app.windows.first { $0.identifier?.rawValue=="PlaudeClawdBubble" } as! ClawdBubbleWindow
            let bubbleRoot=bubble.contentView!,quick=editor(bubbleRoot)!
            precondition(!nodes(bubbleRoot).contains { value($0,"accessibilityIdentifier") as? String == "companion.primary.call" })
            _=button(bubbleRoot,"companion.primary.send");capture(bubbleRoot,"pet-empty-draft")
            quick.string="继续修改";NotificationCenter.default.post(name:NSText.didChangeNotification,object:quick);await wait()
            _=button(bubbleRoot,"companion.primary.send")
            precondition(editor(bubbleRoot) === quick && controller.quickDraft=="继续修改");capture(bubbleRoot,"pet-draft-send")
            controller.quickDraft="";await wait()
            let emptyPetSend=button(bubbleRoot,"companion.primary.send")
            precondition(value(emptyPetSend,"isAccessibilityEnabled") as? Bool == false)
            precondition(calls==2 && !app.windows.contains { $0.identifier?.rawValue=="PlaudeClawdCall" && $0.isVisible })
            precondition(store.conversationVoice == nil && !store.companionInCall)
            controller.stop();window.orderOut(nil);defaults.removePersistentDomain(forName:suite)
            print("PASS: native Chat/Code dial; desktop pet does not expose Cuet, Unicode draft and attachment send, stop priority, unchanged editor identity; microphone denied or not requested")
            app.terminate(nil)
        };app.run()
    }
}

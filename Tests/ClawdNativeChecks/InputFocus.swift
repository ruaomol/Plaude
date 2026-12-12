import AppKit
import PiKit
@testable import Plaude

@main struct InputFocusChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.input-focus."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!,prefs=InterfacePreferences(defaults:UserDefaults(suiteName:suite)!)
            let store=AppStore(starting:false,defaults:defaults);store.isConnected=true
            store.sessionID="focus";store.sessionTitle="Keyboard fixture"
            store.transcript.user("Fixture")
            store.transcript.apply(.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string("A previous response for the reader.")])]))
            let other=NSWindow(contentRect:CGRect(x:120,y:120,width:200,height:160),styleMask:[.titled],backing:.buffered,defer:false)
            other.isReleasedWhenClosed=false;other.makeKeyAndOrderFront(nil)
            prefs.desktopClawdDetached=true;prefs.motion=CommandLine.arguments.contains("--motion") ? "system":"reduced";prefs.clawdSounds=false
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults)
            try! await Task.sleep(for:.milliseconds(200));controller.selectConversation(store.companionConversations().first { $0.id == "focus" }!);controller.showQuickChat()
            try! await Task.sleep(for:.milliseconds(200))
            let bubble=app.windows.first { $0.identifier?.rawValue == "PlaudeClawdBubble" } as! ClawdBubbleWindow
            @MainActor func editor(_ root:NSView)->ComposerTextView? {
                if let result=root as? ComposerTextView { return result }
                return root.subviews.lazy.compactMap { editor($0) }.first
            }
            let field=editor(bubble.contentView!)!
            @MainActor func key(_ text:String) {
                let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:bubble.windowNumber,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:0)!
                app.sendEvent(event)
            }
            print("INITIAL key=\(bubble.isKeyWindow) first=\(bubble.firstResponder === field) editable=\(field.isEditable) active=\(app.isActive)");fflush(stdout)
            precondition(bubble.isKeyWindow && bubble.firstResponder === field && field.isEditable,"Opening input did not acquire real keyboard focus")
            key("a");try! await Task.sleep(for:.milliseconds(60))
            precondition(controller.quickDraft == "a","Window-routed keyboard input did not reach the composer")
            other.makeKeyAndOrderFront(nil);try! await Task.sleep(for:.milliseconds(100))
            precondition(!bubble.isKeyWindow && bubble.isComposing)
            controller.showQuickChat();try! await Task.sleep(for:.milliseconds(100))
            print("REOPEN key=\(bubble.isKeyWindow) first=\(bubble.firstResponder === field)");fflush(stdout)
            precondition(bubble.isKeyWindow && bubble.firstResponder === field,"Reopening an already visible composer failed to recover keyboard focus")
            key("b");try! await Task.sleep(for:.milliseconds(60))
            precondition(controller.quickDraft == "ab")
            controller.toggleReplyReading();try! await Task.sleep(for:.milliseconds(100))
            precondition(bubble.model.readingReply && !field.isEditable)
            controller.toggleReplyReading();try! await Task.sleep(for:.milliseconds(100))
            key("c");try! await Task.sleep(for:.milliseconds(60))
            precondition(controller.quickDraft == "abc" && bubble.firstResponder === field,"Returning from the reader lost keyboard entry")
            controller.showConversationMenu();try! await Task.sleep(for:.milliseconds(100))
            bubble.dismissInteraction();try! await Task.sleep(for:.milliseconds(100))
            key("d");try! await Task.sleep(for:.milliseconds(60))
            print("MENU key=\(bubble.isKeyWindow) first=\(bubble.firstResponder === field) editable=\(field.isEditable) draft=\(controller.quickDraft)");fflush(stdout)
            precondition(controller.quickDraft == "abcd" && editor(bubble.contentView!) === field,"Menu return lost input focus or remounted the editor")
            let file=FileManager.default.temporaryDirectory.appendingPathComponent("plaude-focus-"+UUID().uuidString+".txt")
            try! "Preview fixture".write(to:file,atomically:true,encoding:.utf8)
            bubble.showArtifacts([LocalArtifact(url:file)!]);try! await Task.sleep(for:.milliseconds(100))
            bubble.dismissInteraction();try! await Task.sleep(for:.milliseconds(100))
            key("e");try! await Task.sleep(for:.milliseconds(60))
            precondition(controller.quickDraft == "abcde" && bubble.firstResponder === field,"File preview return left input without keyboard focus")
            other.makeKeyAndOrderFront(nil);try! await Task.sleep(for:.milliseconds(60))
            let pet=app.windows.first { $0.identifier?.rawValue == "PlaudeDesktopClawd" }!.contentView as! ClawdDesktopHitView
            pet.onClick?(true);try! await Task.sleep(for:.milliseconds(100))
            key("f");try! await Task.sleep(for:.milliseconds(60))
            precondition(controller.quickDraft == "abcdef" && bubble.isKeyWindow,"Body interaction did not recover input focus")
            field.setMarkedText("ni",selectedRange:NSRange(location:2,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
            controller.showQuickChat();try! await Task.sleep(for:.milliseconds(60))
            precondition(field.hasMarkedText() && bubble.firstResponder === field,"Refocusing committed or discarded marked IME text")
            field.unmarkText()
            other.makeKeyAndOrderFront(nil);try! await Task.sleep(for:.milliseconds(60))
            store.setInterfaceLocale("ja-JP");try! await Task.sleep(for:.milliseconds(180))
            precondition(!bubble.isKeyWindow && bubble.isComposing,"A background language/model update stole keyboard focus")
            controller.stop();other.orderOut(nil);defaults.removePersistentDomain(forName:suite)
            try! FileManager.default.removeItem(at:file)
            print("PASS: actual key-window focus and window-routed keyboard entry, visible composer reopening, reading/menu/file returns, body click, marked IME and no background focus stealing")
            app.terminate(nil)
        };app.run()
    }
}

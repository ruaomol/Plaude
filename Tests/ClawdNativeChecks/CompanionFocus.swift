import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Keyboard events are routed through actual isolated native windows. They
/// never go to the user's application, session, microphone or OS cursor.
@main struct CompanionFocusChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let suite="plaude.companion-focus."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let out=URL(fileURLWithPath:"Artifacts/companion-focus-20261115")
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let index=out.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let transport=ClawdSessionTransport(request:{ method,_,_ in
            if method == "_plaude/companion" { return .object([:]) }
            throw RPCError("Unexpected model request in focus fixture: "+method)
        },notify:{_,_ in},bridge:{operation,_,_ in operation == "call_tasks" ? .array([]):.object([:])})
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.mode = .code;store.sessionID="main-focus-owner";store.draft="主窗口草稿"
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.desktopClawdEnabled=true;prefs.desktopClawdDetached=true;prefs.motion="system";prefs.clawdSounds=false;prefs.clawdVoice=false;prefs.clawdCallTopics=false;prefs.companionSelectionEnabled=false;prefs.companionWakeEnabled=false
        let desktop=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,pointerLocation:{CGPoint(x:-10000,y:-10000)},observeCompanionClicks:{_ in nil})
        let other=NSWindow(contentRect:CGRect(x:160,y:180,width:340,height:180),styleMask:[.titled],backing:.buffered,defer:false)
        other.identifier=NSUserInterfaceItemIdentifier("FocusFixtureOtherWindow");other.isReleasedWhenClosed=false
        let mainEditor=ComposerTextView(frame:CGRect(x:20,y:20,width:300,height:100));mainEditor.string="主窗口"
        other.contentView!.addSubview(mainEditor);other.makeKeyAndOrderFront(nil);other.makeFirstResponder(mainEditor)
        defer { desktop.stop();store.shutdown();other.orderOut(nil) }
        func wait(_ label:String,_ check:()->Bool) async throws {
            for _ in 0..<250 { if check() { return };try await Task.sleep(for:.milliseconds(20)) }
            throw RPCError("Timeout: "+label)
        }
        func require(_ value:Bool,_ reason:String) throws { if !value { throw RPCError(reason) } }
        func descendants(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(descendants) }
        func nodes(_ object:Any)->[NSObject] {
            guard let object=object as? NSObject else { return [] }
            let children=(object.responds(to:NSSelectorFromString("accessibilityChildren")) ? object.value(forKey:"accessibilityChildren") as? [Any]:nil) ?? object.accessibilityAttributeValue(.children) as? [Any] ?? []
            return [object]+children.flatMap(nodes)
        }
        var states=[[String:Any]]()
        NSApp.deactivate();try await Task.sleep(for:.milliseconds(100))
        desktop.showCompanion()
        try await wait("native companion and editor") { NSApp.windows.contains{$0.identifier?.rawValue == "PlaudeClawdCall" && $0.isVisible && $0.contentView.map{descendants($0).contains{$0 is ComposerTextView}} == true} }
        let bubble=NSApp.windows.first{$0.identifier?.rawValue == "PlaudeClawdCall"}!
        let field=descendants(bubble.contentView!).compactMap{$0 as? ComposerTextView}.first!
        func record(_ phase:String) throws {
            let state:[String:Any]=["phase":phase,"applicationActive":NSApp.isActive,"frontmostIsFixture":NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,"key":bubble.isKeyWindow,"appKeyWindow":NSApp.keyWindow?.identifier?.rawValue ?? "none","editorFirstResponder":bubble.firstResponder === field,"editable":field.isEditable,"visible":bubble.isVisible,"editorVisible":!field.visibleRect.isEmpty && !field.isHiddenOrHasHiddenAncestor]
            states.append(state);print("FOCUS \(state)");fflush(stdout)
            try JSONSerialization.data(withJSONObject:states,options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("focus-states.json"))
        }
        func focused()->Bool { bubble.isKeyWindow && NSApp.keyWindow === bubble && bubble.firstResponder === field && field.isEditable && !field.visibleRect.isEmpty }
        func key(_ text:String) throws {
            guard let window=NSApp.keyWindow else { throw RPCError("No real key window") }
            let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:0)!
            NSApp.sendEvent(event)
        }
        try await Task.sleep(for:.milliseconds(350));try record("open")
        try require(focused(),"Explicit companion entry did not acquire the actual key window and editor")
        try key("a");try await wait("first keyboard entry") { store.companionInput.text == "a" }
        other.makeKeyAndOrderFront(nil);other.makeFirstResponder(mainEditor)
        try await Task.sleep(for:.milliseconds(80));desktop.showCompanion()
        try await Task.sleep(for:.milliseconds(200));try record("reopen-visible")
        try require(focused(),"Reopening the visible bubble left focus in another window")
        try key("b");try await wait("reopened keyboard entry") { store.companionInput.text == "ab" }
        NSApp.deactivate();try await Task.sleep(for:.milliseconds(100))
        desktop.showCompanion();try await Task.sleep(for:.milliseconds(120));try record("inactive-open")
        try require(focused(),"Input kept its first responder but lost the actual key window after deactivation/reopen")
        let trigger=nodes(bubble).first { $0.responds(to:NSSelectorFromString("accessibilityLabel")) && $0.value(forKey:"accessibilityLabel") as? String == "添加附件" }
        try require((trigger as AnyObject?)?.accessibilityPerformPress?() == true,"The actual attachment menu could not open")
        try await wait("source menu key") { store.referenceMenu?.closePresentation != nil && NSApp.keyWindow !== bubble }
        try record("menu-open");store.referenceMenu?.closePresentation?()
        try await Task.sleep(for:.milliseconds(250));try record("menu-return")
        try require(focused(),"Closing a nonactivating source menu did not return keyboard focus to its editor")
        try key("c");try await wait("menu-return keyboard entry") { store.companionInput.text == "abc" }
        let actor=NSApp.windows.first{$0.identifier?.rawValue == "PlaudeDesktopClawd"}!
        let right=NSEvent.mouseEvent(with:.rightMouseDown,location:CGPoint(x:60,y:40),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:actor.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        actor.contentView!.rightMouseDown(with:right)
        try await wait("actual context menu") { desktop.surfaceModel.interaction == .menu }
        desktop.surfaceModel.actions.first{$0.id == "music"}!.perform()
        try await Task.sleep(for:.milliseconds(350));try record("detail")
        try require(bubble.firstResponder !== field,"The hidden composer retained input focus in a detail page")
        bubble.cancelOperation(nil)
        try await Task.sleep(for:.milliseconds(250));try record("detail-return")
        try require(focused(),"Returning from a detail page did not recover the original editor")
        try key("d");try await wait("detail-return keyboard entry") { store.companionInput.text == "abcd" }
        field.setSelectedRange(NSRange(location:1,length:2))
        field.setMarkedText("ni",selectedRange:NSRange(location:2,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
        desktop.showCompanion();try await Task.sleep(for:.milliseconds(120))
        try require(field.hasMarkedText() && focused(),"Explicit refocus discarded the active IME composition")
        field.unmarkText()
        other.makeKeyAndOrderFront(nil);other.makeFirstResponder(mainEditor)
        try await Task.sleep(for:.milliseconds(80));store.setInterfaceLocale("ja-JP")
        try await Task.sleep(for:.milliseconds(250));try record("background-update")
        try require(!bubble.isKeyWindow && NSApp.keyWindow !== bubble && other.firstResponder === mainEditor,"A background update stole the user's focus")
        try require(mainEditor.string == "主窗口" && store.draft == "主窗口草稿","Bubble typing modified another window's draft")
        try require(descendants(bubble.contentView!).compactMap{$0 as? ComposerTextView}.first === field,"Focus handoff remounted the native editor")
        try JSONSerialization.data(withJSONObject:["passed":true,"states":states,"actualWindowRoutedKeyboard":true,"mainDraftProtected":true,"nativeEditorRetained":true,"modelCalled":false,"OSCursorMoved":false],options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("verification.json"))
        print("PASS: actual companion key window, native editor, visible reopen, inactive source-menu return, detail return, IME and no background focus stealing")
    }
}

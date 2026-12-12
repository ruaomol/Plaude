import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Deterministic pointer events go only to this process's isolated actor.
/// No OS cursor movement, real model, microphone or user profile mutation.
@main struct CompanionPhysicsChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let suite="plaude.physics."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let out=URL(fileURLWithPath:"Artifacts/companion-physics-20261115")
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let index=out.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        var prompts=[[String:JSON]](),admissions=0,reject=false
        let transport=ClawdSessionTransport(request:{method,params,_ in
            if method == "_plaude/companion" { return .object([:]) }
            if method == "session/new" { admissions+=1;if reject { throw RPCError("Fixture admission rejected") };return .object(["sessionId":.string("physics-attachment-\(admissions)")]) }
            if method == "session/prompt" { prompts.append(params);return .object(["stopReason":.string("end_turn")]) }
            throw RPCError("Unexpected fixture request: "+method)
        },notify:{_,_ in},bridge:{operation,_,_ in operation == "call_tasks" ? .array([]):.object([:]) })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.mode = .code;store.sessionID="unrelated-main";store.draft="保留主窗口草稿"
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.desktopClawdEnabled=true;prefs.desktopClawdDetached=true;prefs.desktopClawdScale=1
        prefs.motion="system";prefs.clawdSounds=false;prefs.clawdVoice=false;prefs.clawdCallTopics=false;prefs.companionSelectionEnabled=false;prefs.companionWakeEnabled=false
        var pointer=CGPoint.zero
        let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,pointerLocation:{pointer},observeCompanionClicks:{_ in nil})
        defer { controller.stop();store.shutdown() }
        func wait(_ label:String,_ ready:()->Bool) async throws {
            for _ in 0..<250 { if ready() { return };try await Task.sleep(for:.milliseconds(20)) }
            throw RPCError("Timeout: "+label)
        }
        func require(_ ok:Bool,_ message:String) throws { if !ok { throw RPCError(message) } }
        func descendants(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(descendants) }
        func ax(_ object:Any)->[NSObject] {
            guard let node=object as? NSObject else { return [] }
            let children=(node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren") as? [Any]:nil) ?? node.accessibilityAttributeValue(.children) as? [Any] ?? []
            return [node]+children.flatMap(ax)
        }
        func identifier(_ node:NSObject)->String { node.responds(to:NSSelectorFromString("accessibilityIdentifier")) ? node.value(forKey:"accessibilityIdentifier") as? String ?? "":"" }
        func control(_ id:String,_ label:String)->NSObject? {
            ax(bubble).first { identifier($0) == id || ($0.responds(to:NSSelectorFromString("accessibilityLabel")) && $0.value(forKey:"accessibilityLabel") as? String == label) }
        }
        try await wait("actor panel") { NSApp.windows.contains{$0.identifier?.rawValue == "PlaudeDesktopClawd" && $0.isVisible} }
        let actorWindow=NSApp.windows.first{$0.identifier?.rawValue == "PlaudeDesktopClawd"}!,actor=actorWindow.contentView as! ClawdDesktopHitView
        let screen=NSScreen.main!.visibleFrame
        actorWindow.setFrameOrigin(CGPoint(x:screen.midX-160,y:screen.minY+100));pointer=CGPoint(x:screen.minX,y:screen.maxY)
        controller.showCompanion();controller.callController.typed="保留中文草稿 👩🏽‍💻"
        try await wait("companion panel") { NSApp.windows.contains{$0.identifier?.rawValue == "PlaudeClawdCall" && $0.isVisible} }
        let bubble=NSApp.windows.first{$0.identifier?.rawValue == "PlaudeClawdCall"}!
        try await wait("original editor and artwork") { descendants(bubble.contentView!).contains{$0 is ComposerTextView} && actor.artwork.animatedBodyRect != nil }
        try await Task.sleep(for:.milliseconds(750))
        let editor=descendants(bubble.contentView!).compactMap{$0 as? ComposerTextView}.first!
        func capture(_ name:String) throws {
            let view=bubble.contentView!,image=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:image)
            try image.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent(name+".png"))
        }
        try capture("input")
        editor.setSelectedRange(NSRange(location:2,length:2))
        let initialSelection=editor.selectedRange(),initialDraft=editor.string
        func body()->CGRect { actorWindow.convertToScreen(actor.convert(actor.artwork.animatedBodyRect!,from:actor.artwork).insetBy(dx:0,dy:-2)) }
        func attachmentError()->Double {
            let attached=ClawdSurfacePlacement.attached(to:body(),size:bubble.frame.size,in:screen)
            return hypot(bubble.frame.minX-attached.frame.minX,bubble.frame.minY-attached.frame.minY)
        }
        func event(_ type:CGEventType,_ point:CGPoint)->NSEvent {
            let quartz=CGPoint(x:point.x,y:NSScreen.screens.first!.frame.maxY-point.y)
            let cg=CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:quartz,mouseButton:.left)!
            return NSEvent(cgEvent:cg)!
        }
        do { try await wait("attachment control") { control("clawd.companion.attach","添加附件") != nil } }
        catch {
            let dump=ax(bubble).map { "\(type(of:$0)) \(identifier($0)) \($0.responds(to:NSSelectorFromString("accessibilityLabel")) ? $0.value(forKey:"accessibilityLabel") ?? "":"")" }.joined(separator:"\n")
            try dump.write(to:out.appendingPathComponent("input-ax.txt"),atomically:true,encoding:.utf8)
            throw error
        }
        let trigger=control("clawd.companion.attach","添加附件")!
        _=(trigger as AnyObject).accessibilityPerformPress?()
        try await wait("original attachment menu") { store.referenceMenu?.externalPresentation == true && store.nativeMenuDepth == 1 }
        // Catch the left-facing artwork, then let the actual drag state take
        // over its mirrored/rotated pose while the hand holds the same point.
        actor.artwork.pose(tilt:6);actor.artwork.setMirrored(true)
        let b=body(),start=CGPoint(x:b.midX-5,y:b.midY)
        pointer=start;actor.mouseDown(with:event(.leftMouseDown,start))
        var trace=[[String:Any]](),maxError=0.0,maxGripError=0.0
        for i in 1...16 {
            pointer=CGPoint(x:start.x+CGFloat(i)*5,y:start.y+CGFloat(i)*2)
            actor.mouseDragged(with:event(.leftMouseDragged,pointer))
            try await Task.sleep(for:.milliseconds(16))
            let error=attachmentError();maxError=max(maxError,error)
            if store.clawdHandDragging,let material=actor.gripPoint,let reference=actor.gripReference {
                let delta=actor.artwork.displacement(of:material,from:reference)
                let held=actorWindow.convertPoint(toScreen:actor.artwork.convert(CGPoint(x:reference.x+delta.x,y:reference.y+delta.y),to:nil))
                maxGripError=max(maxGripError,hypot(held.x-pointer.x,held.y-pointer.y))
            }
            trace.append(["phase":"drag","x":Double(actorWindow.frame.minX),"y":Double(actorWindow.frame.minY),"bubbleX":Double(bubble.frame.minX),"bubbleY":Double(bubble.frame.minY),"error":error])
        }
        try require(store.referenceMenu == nil && store.nativeMenuDepth == 0,"Dragging left an old child menu active")
        try require(bubble.isVisible && bubble.ignoresMouseEvents,"Dragging closed the bubble or left its controls interactive")
        try require(editor.string == initialDraft && editor.selectedRange() == initialSelection,"Dragging changed the original editor or selection")
        let release=actorWindow.frame.origin
        actor.mouseUp(with:event(.leftMouseUp,pointer))
        let releaseJump=hypot(actorWindow.frame.minX-release.x,actorWindow.frame.minY-release.y)
        for i in 0..<220 {
            try await Task.sleep(for:.milliseconds(16))
            let error=attachmentError();maxError=max(maxError,error)
            trace.append(["phase":"flight","x":Double(actorWindow.frame.minX),"y":Double(actorWindow.frame.minY),"bubbleX":Double(bubble.frame.minX),"bubbleY":Double(bubble.frame.minY),"error":error])
            if i>100 && trace.suffix(12).allSatisfy({abs(($0["x"] as! Double)-actorWindow.frame.minX)<0.1 && abs(($0["y"] as! Double)-actorWindow.frame.minY)<0.1}) { break }
        }
        try require(releaseJump<1,"Release jumped \(releaseJump) pt")
        try require(maxGripError<1.5,"The material point slipped under the hand by \(maxGripError) pt")
        try require(maxError<2.5,"The live bubble detached by \(maxError) pt")
        try require(editor === descendants(bubble.contentView!).compactMap{$0 as? ComposerTextView}.first && editor.string == initialDraft,"Flight rebuilt the editor")
        // A sizing spring must finish at the current moving anchor, never at
        // the position captured when a reading expansion began.
        controller.showCompanion()
        actor.rightMouseDown(with:event(.rightMouseDown,pointer))
        guard let music=controller.surfaceModel.actions.first(where:{$0.id == "music"}) else { throw RPCError("Missing actual music destination") }
        music.perform()
        let beforeExpansion=bubble.frame.height
        var expansionHeights=[CGFloat]()
        for i in 0..<36 {
            actorWindow.setFrameOrigin(CGPoint(x:screen.midX-160+CGFloat(i)*3,y:screen.minY+100))
            actor.artwork.pose(tilt:CGFloat(i%8)-4)
            try await Task.sleep(for:.milliseconds(16));maxError=max(maxError,attachmentError());expansionHeights.append(bubble.frame.height)
        }
        try await Task.sleep(for:.milliseconds(450))
        try require(attachmentError()<2.5,"Sizing finished at an obsolete actor position")
        try require(maxError<2.5,"Moving during expansion detached the bubble by \(maxError) pt")
        try require((expansionHeights.max() ?? 0)>beforeExpansion+40 && Set(expansionHeights.map{Int($0)}).count>3,"The actual destination skipped its sizing transition")
        try capture("music")
        controller.showQuickChat();controller.quickDraft="独立的工作草稿"
        controller.showCompanion();try await Task.sleep(for:.milliseconds(220))
        try require(bubble.isVisible && editor.string == initialDraft,"Rapid surface handoff lost the companion editor")
        controller.showQuickChat();try await Task.sleep(for:.milliseconds(220))
        try require(controller.quickDraft == "独立的工作草稿" && !bubble.isVisible,"Work and companion surfaces fought over visibility or drafts")
        controller.showCompanion();try await Task.sleep(for:.milliseconds(450))
        try require(store.draft == "保留主窗口草稿" && store.sessionID == "unrelated-main" && store.mode == .code,"Desktop interaction changed main-work ownership")
        let p=ClawdCompanionPresentation();p.show(pin:true);p.setMenu("attachments",open:true);p.setMenu("model",open:true);p.setMenu("attachments",open:false)
        try require(p.menuOpen,"An old menu-close callback released the replacement menu")
        p.navigate(.history);try require(!p.menuOpen && !p.composing && !p.reading,"Scene transition retained overlapping booleans or menu ownership")
        p.navigate(.reading);try require(p.reading && !p.composing,"Reading also became input")
        p.navigate(.conversation);p.submitted();try require(!p.composing && p.lens == .reply,"Submission did not hand the input to reply")
        p.setDragging(true);try await Task.sleep(for:.milliseconds(900));try require(p.visible,"An old expiry closed a dragged speech bubble");p.setDragging(false);p.collapse()
        try require(prompts.isEmpty,"Presentation sent an unintended prompt")
        let imageURL=out.appendingPathComponent("attachment.png")
        try Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG0sAAAAASUVORK5CYII=")!.write(to:imageURL)
        store.companionInput = .init();try store.addCompanionAttachments([imageURL])
        func sendAttachment() throws {
            guard let send=control("clawd.companion.send","发送") else { throw RPCError("Missing actual companion submit button") }
            try require((send as AnyObject).accessibilityPerformPress?() == true,"The actual attachment send action was disabled")
        }
        try await Task.sleep(for:.milliseconds(200));try sendAttachment()
        try await wait("attachment-only native admission") { prompts.count == 1 && !controller.callController.busy }
        try require(prompts[0]["prompt"]!.array.contains{$0["type"].string == "image"} && !controller.callController.voiceCall,"The attachment button opened voice or lost the image")
        controller.callController.newTextConversation()
        try await wait("new attachment draft") { controller.callController.phase == .connected && controller.callController.session == nil }
        controller.showCompanion();store.companionInput = .init();try store.addCompanionAttachments([imageURL]);reject=true
        try await Task.sleep(for:.milliseconds(200));try sendAttachment()
        try await wait("attachment admission failure restored original draft") { admissions == 2 && controller.callController.phase == .ended && store.companionInput.files.count == 1 }
        try require(prompts.count == 1,"Rejected admission sent a prompt anyway")
        try require(store.companionInput.text.isEmpty,"A generated filename caption replaced the user's empty draft after failure")
        try await Task.sleep(for:.milliseconds(500));try capture("admission-failure")
        let result:[String:Any]=["passed":true,"scope":"Isolated native desktop controller, synthetic AppKit events, actual original menu/editor and controlled RPC; no OS cursor movement/real model/microphone", "maximumAttachmentError":maxError,"maximumGripError":maxGripError,"releaseJump":releaseJump,"mirroredGrab":true,"expansionHeights":expansionHeights.map{Double($0)},"editorAndSelectionRetained":true,"sourceMenuClosedOnDrag":true,"singleSceneOwnership":true,"oldMenuCloseRejected":true,"separateDrafts":true,"attachmentOnlySend":true,"attachmentFailureRetainsOriginalDraft":true,"trace":trace]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("native-verification.json"))
        print("PASS: physical grip, continuous native release, bubble attachment, current-anchor sizing, actual menu handoff, retained editor/selection and independent drafts")
    }
}

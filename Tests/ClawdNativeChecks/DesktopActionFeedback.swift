import AppKit
import PiKit
@testable import Plaude

@MainActor private final class FeedbackMicrophone: DictationSession {
    var onPartial: ((String)->Void)?,onError: ((String)->Void)?,onStatus: ((String)->Void)?,onLevel: ((Float)->Void)?
    var onUtterance: ((String)->Void)?,onSpeechStart: (()->Void)?,onEndpoint: (()->Void)?
    func start() { onStatus?("正在听写…") }
    func cancel() {}
    func finish() async -> String { "" }
}

/// Actual native IPC -> production controller -> visible actor. No external
/// input, real microphone, model request or user's profile mutation.
@main struct DesktopActionFeedbackChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let out=URL(fileURLWithPath:"Artifacts/desktop-action-island-20261117")
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let suite="plaude.feedback."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=out.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let transport=ClawdSessionTransport(request:{method,_,_ in
            switch method {
            case "session/new":return .object(["sessionId":.string("feedback-session")])
            case "_plaude/companion":return .object([:])
            case "session/prompt":return .object(["stopReason":.string("end_turn")])
            default:throw RPCError("Unexpected fixture method: "+method)
            }
        },notify:{_,_ in},bridge:{operation,_,_ in operation == "call_tasks" ? .array([]):.object([:]) })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.draft="主窗口草稿";store.companionConfiguration = .object(["screenContext":.bool(false)])
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.desktopClawdEnabled=true;prefs.desktopClawdDetached=true
        prefs.motion="system";prefs.clawdSounds=false;prefs.clawdVoice=false;prefs.clawdCallTopics=false
        prefs.companionWakeEnabled=false;prefs.companionSelectionEnabled=false
        let voice=VoiceInput(requestMicrophone:{true},makeSession:{FeedbackMicrophone()})
        let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,callVoice:voice,pointerLocation:{.zero},observeCompanionClicks:{_ in nil})
        defer { controller.stop();store.shutdown() }
        func pause(_ ms:Int=40) async throws { try await Task.sleep(for:.milliseconds(ms)) }
        func wait(_ label:String,_ ready:()->Bool) async throws {
            for _ in 0..<300 { if ready() { return };try await pause(10) }
            throw RPCError("Timeout: "+label)
        }
        try await wait("desktop actor") { NSApp.windows.contains{$0.identifier?.rawValue == "PlaudeDesktopClawd" && $0.isVisible} }
        let actor=NSApp.windows.first{$0.identifier?.rawValue == "PlaudeDesktopClawd"}!
        let screen=ClawdCallIslandScreen.current[0]
        actor.setFrameOrigin(CGPoint(x:screen.visibleFrame.minX+80,y:screen.visibleFrame.minY+80))
        controller.showCompanion()
        let call=controller.callController
        call.typed="操作自己的测试窗口";controller.companionPresentation.submitted();call.submitCompanionInput()
        try await wait("text session") { call.session != nil && !call.busy && call.phase == .connected }
        controller.companionPresentation.collapse();try await pause(250)
        let origin=actor.frame.origin,session=call.session!,lifetime=call.lifetime
        let path=ClawdDesktopObservation.channelPath(token:store.companionControlToken)
        try FileManager.default.createDirectory(at:path.deletingLastPathComponent(),withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:path);try? FileManager.default.removeItem(at:path.deletingPathExtension().appendingPathExtension("ack")) }
        func receipt(at point:CGPoint,revision:Int?=nil,owner:String?=nil,age:Double=0)->JSON {
            .object(["token":.string(store.companionControlToken),"nonce":.string(UUID().uuidString),"active":.bool(false),"at":.number(Date.now.timeIntervalSince1970),
                "sessionID":.string(session),"lifetime":.string(owner ?? lifetime),"inputRevision":.number(Double(revision ?? Int(call.controlRevision))),
                "pointer":.object(["id":.string(UUID().uuidString),"action":.string("click"),"space":.string("quartz-points"),"x":.number(point.x),"y":.number(point.y),"at":.number(Date.now.timeIntervalSince1970-age)])])
        }
        func publish(_ value:JSON) throws { try JSONEncoder().encode(value).write(to:path,options:.atomic) }
        let point=CGPoint(x:screen.captureFrame.midX,y:screen.captureFrame.midY)
        try publish(receipt(at:point,owner:"old-lifetime"));try await pause(130)
        precondition(actor.frame.origin == origin,"Old lifetime moved the actor")
        try publish(receipt(at:point,revision:Int(call.controlRevision)+1));try await pause(130)
        precondition(actor.frame.origin == origin,"Wrong input moved the actor")
        try publish(receipt(at:point,age:5));try await pause(130)
        precondition(actor.frame.origin == origin,"Expired action moved the actor")
        // A voice call never moves or projects the actor, including its final
        // inactive dispatch receipt. Switching medium preserves the owner.
        call.typed="保留切换草稿";controller.showCall()
        try await wait("voice hides actor") { controller.inCall && !actor.isVisible }
        let phone=NSApp.windows.first{$0.identifier?.rawValue == "PlaudeClawdCall"}!
        try await pause(800);let phoneFrame=phone.frame
        try publish(receipt(at:point));try await pause(200)
        guard !actor.isVisible && actor.frame.origin == origin && phone.isVisible && phone.frame == phoneFrame else {
            throw RPCError("Voice feedback: actor=\(actor.isVisible), origin=\(actor.frame.origin)/\(origin), phone=\(phone.isVisible) \(phone.frame)/\(phoneFrame)")
        }
        call.useText();controller.companionPresentation.collapse();try await pause(300)
        precondition(call.session == session && call.lifetime == lifetime && call.typed == "保留切换草稿" && !voice.active)
        try await pause(150)
        precondition(actor.frame.origin == origin,"Returning to text replayed a voice action")
        let key=NSApp.keyWindow
        try publish(receipt(at:point))
        try await wait("new text action moves actor") { hypot(actor.frame.minX-origin.x,actor.frame.minY-origin.y)>10 }
        precondition(actor.ignoresMouseEvents && NSApp.keyWindow === key,"Following intercepted input or focus")
        var frames=[[String:Double]]()
        for index in 0..<50 {
            try await pause(16)
            frames.append(["frame":Double(index),"x":actor.frame.minX,"y":actor.frame.minY])
            if index == 10 { try publish(receipt(at:CGPoint(x:point.x+160,y:point.y-100))) }
        }
        let bitmap=actor.contentView!.bitmapImageRepForCachingDisplay(in:actor.contentView!.bounds)!
        actor.contentView!.cacheDisplay(in:actor.contentView!.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent("following-character.png"))
        try await wait("action restores origin") { actor.frame.origin == origin && (actor.contentView as? ClawdDesktopHitView)?.desktopActionsEnabled == true }
        precondition(call.session == session && call.lifetime == lifetime && store.draft == "主窗口草稿" && call.typed == "保留切换草稿")
        try JSONSerialization.data(withJSONObject:frames,options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("following-frames.json"))
        // Asymmetric, above/left display geometry, independent of NSScreen.main.
        let secondary=ClawdCallIslandScreen(id:99,frame:CGRect(x:-1440,y:300,width:1440,height:900),visibleFrame:CGRect(x:-1440,y:320,width:1440,height:850),captureFrame:CGRect(x:-1440,y:-300,width:1440,height:900))
        let mapped=ClawdDesktopAction(receipt(at:CGPoint(x:-720,y:150)),screens:[secondary])!
        precondition(mapped.point == CGPoint(x:-720,y:750))
        precondition(ClawdDesktopAction(receipt(at:CGPoint(x:99999,y:99999)),screens:[secondary]) == nil)
        print("PASS: real native channel; voice stays fixed, text handoff retains owner/draft, fresh clicks move passively, stale owners/frames rejected, retarget/restoration and secondary-display mapping")
    }
}

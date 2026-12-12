import AppKit
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class SharedFarewellMicrophone: DictationSession {
    var onPartial: ((String)->Void)?;var onError: ((String)->Void)?;var onStatus: ((String)->Void)?;var onLevel: ((Float)->Void)?
    var onUtterance: ((String)->Void)?;var onSpeechStart: (()->Void)?;var onEndpoint: (()->Void)?
    var cancellations=0
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() { cancellations += 1 }
}

@main struct SharedCallFarewellChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:"Artifacts/shared-call-farewell")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite="plaude.shared-farewell."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.desktopClawdEnabled=true;prefs.desktopClawdDetached=true;prefs.clawdCallTopics=false;prefs.clawdSounds=false;prefs.motion="reduced"
        var serial=0,pending:[String:CheckedContinuation<JSON,Error>]=[:]
        var prompts:[String]=[],begins:[JSON]=[],ordinals:[String:Int]=[:],endingOrdinal:Int?
        var revoked:[String]=[],cancels=0,terminalRead=false,endingReason="farewell"
        let transport=ClawdSessionTransport(request:{method,params,_ in
            if method == "session/new" { serial += 1;return .object(["sessionId":.string("shared-farewell-\(serial)")]) }
            if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) };precondition(method == "session/prompt")
            prompts.append(params["prompt"]!.array[0]["text"].string)
            return try await withCheckedThrowingContinuation { pending[params["sessionId"]!.string]=$0 }
        },notify:{_,params in
            cancels += 1
            pending.removeValue(forKey:params["sessionId"]!.string)?.resume(returning:.object(["stopReason":.string("cancelled")]))
        },bridge:{operation,id,fields in
            if operation == "begin" { begins.append(.object(fields));ordinals[id]=fields["ordinal"]!.integer! }
            if operation == "end",fields["ordinal"]?.integer == endingOrdinal,let ordinal=endingOrdinal {
                // The real bridge is asynchronous. Idle may only publish after
                // this owned outcome, even when it arrives after the last text.
                try await Task.sleep(for:.milliseconds(220));terminalRead=true
                return .object(["callEnding":.object(["ordinal":.number(Double(ordinal)),"reason":.string(endingReason)])])
            }
            if operation == "call_tasks",fields["action"]?.string == "end_call" { revoked.append(fields["taskID"]!.string) }
            return .null
        })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="main-work";store.mode = .code;store.isRunning=true;store.draft="保留正在工作的草稿"
        let mic=SharedFarewellMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let desktop=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,callVoice:voice,pointerLocation:{.zero})
        let call=desktop.callController,presentation=ClawdCallIslandPresentation()
        let surface=ClawdCallWindow(controller:call,presentation:presentation,frameAutosaveName:suite,observeGlobalClicks:{_ in nil})
        defer { surface.close();desktop.stop() }
        @MainActor func wait(_ name:String,_ check:()->Bool) async throws {
            for _ in 0..<600 { if check() { return };try await Task.sleep(for:.milliseconds(20)) }
            throw RPCError("Timeout: "+name)
        }
        @MainActor func capture(_ name:String) throws {
            let view=surface.window!.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
            let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
        }
        func reply(_ text:String) {
            let id=call.session!
            store.client.onUpdate?(id,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(text)])]))
            pending.removeValue(forKey:id)!.resume(returning:.object(["stopReason":.string("end_turn")]))
        }
        call.start();surface.show()
        try await wait("application greeting",{pending[call.session ?? ""] != nil})
        precondition(prompts[0].hasPrefix(CompanionDialogue.callPrefix))
        let session=call.session!,lifetime=begins[0]["callLifetime"].string,generation=call.screenShare.generation
        presentation.sharingChanged(true)
        try await wait("island",{surface.window!.frame.width==168})
        let top=surface.window!.frame.maxY,center=surface.window!.frame.midX
        prefs.motion="system"
        func descendants(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(descendants) }
        try await wait("live SVG loaded after switching motion preference",{
            descendants(surface.window!.contentView!).contains { view in
                guard let web=view as? WKWebView else { return false }
                return !web.isLoading && web.alphaValue>0.99
            }
        })
        mic.onSpeechStart?();mic.onPartial?("今天先聊到这")
        var motion:[[String:Double]]=[]
        for i in 0..<36 {
            try await Task.sleep(for:.milliseconds(16))
            let frame=surface.window!.frame
            motion.append(["width":frame.width,"height":frame.height,"center":frame.midX,"top":frame.maxY])
            if [0,3,6,10,16,24,35].contains(i) { try capture("caption-motion-\(i)") }
        }
        precondition(motion.contains { $0["width"]!>170 && $0["width"]!<282 },"Caption shell did not animate")
        precondition(motion.allSatisfy { abs($0["center"]!-center)<1 && abs($0["top"]!-top)<1 },"Caption moved the top anchor")
        try JSONSerialization.data(withJSONObject:motion,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("caption-motion.json"))
        prefs.motion="reduced"
        try await wait("live input below collapsed island",{presentation.caption?.text=="今天先聊到这" && abs(surface.window!.frame.height - (ClawdCallIslandLayout.barHeight + 2 * ClawdCallIslandLayout.margin + presentation.measuredCaptionHeight)) < 1})
        precondition(presentation.tray==nil && !presentation.expanded && presentation.caption?.input==true)
        precondition(surface.window!.frame.maxY==top && surface.window!.frame.midX==center)
        try capture("input-live")
        mic.onUtterance?("今天先聊到这，拜拜")
        try await wait("speech replaces narration",{prompts.count==2 && pending[session] != nil})
        precondition(prompts[1]=="今天先聊到这，拜拜" && cancels==1,"Application narration swallowed real speech")
        precondition(begins.last!["callLifetime"].string==lifetime && call.session==session)
        try await wait("confirmed caption",{presentation.caption?.text=="今天先聊到这，拜拜"})
        try capture("input-confirmed")
        endingOrdinal=ordinals[session];reply("好，回头聊。")
        try await wait("farewell caption",{presentation.caption?.text=="好，回头聊。"})
        precondition(call.active && terminalRead,"Farewell cut off text or bypassed the terminal snapshot")
        precondition(presentation.tray==nil && presentation.caption?.input==false)
        try capture("reply-farewell")
        try await wait("owned farewell disconnects",{call.phase == .ended && !surface.window!.isVisible && revoked.contains(lifetime)})
        precondition(call.endedByAssistant && !voice.active && !store.companionInCall && !desktop.inCall)
        precondition(!call.screenShare.callActive && !call.screenShare.sharing && call.screenShare.source==nil && call.screenShare.observation==nil && call.screenShare.generation != generation)
        precondition(store.isRunning && store.draft=="保留正在工作的草稿")
        precondition(NSApp.windows.first { $0.identifier?.rawValue=="PlaudeDesktopClawd" }?.isVisible==true)

        endingOrdinal=nil;call.start();surface.show()
        try await wait("next call greeting",{pending[call.session ?? ""] != nil})
        presentation.sharingChanged(true)
        let long="刚才那句只是引用别人的告别，不代表你要挂断。我们继续看，最后这一句也应该能在小横条里看见。"
        reply(long)
        try await wait("long streamed caption", {
            let height = ClawdCallIslandLayout.barHeight + 2 * ClawdCallIslandLayout.margin + presentation.measuredCaptionHeight
            return presentation.caption?.text == long && height > 88 && abs(surface.window!.frame.height - height) < 1
        })
        precondition(call.active && !call.assistantEnding && !presentation.expanded && presentation.tray==nil)
        try capture("reply-long-light")
        surface.window!.appearance=NSAppearance(named:.darkAqua)
        try await Task.sleep(for:.milliseconds(200));try capture("reply-long-dark")
        presentation.setHovered(true)
        try await wait("caption survives hover",{surface.window!.frame.width==356})
        try capture("reply-hover-dark")
        presentation.toggle(.actions)
        try await Task.sleep(for:.milliseconds(350));try capture("reply-actions-dark")
        precondition(presentation.caption?.text==long)
        presentation.dismiss();presentation.setHovered(false)
        try await wait("caption expires without reopening",{presentation.caption==nil && surface.window!.frame.width==168 && surface.window!.frame.height==60})
        try await Task.sleep(for:.seconds(1.2));precondition(presentation.caption==nil,"Expired caption reappeared on elapsed tick")
        try capture("idle-after-caption")
        call.end()

        endingOrdinal=nil;endingReason="boundary";terminalRead=false
        call.start();surface.show()
        try await wait("autonomous call greeting",{pending[call.session ?? ""] != nil})
        precondition(!presentation.sharing && presentation.mode == .conversation)
        presentation.showIsland()
        precondition(presentation.mode == .island,"Ordinary voice call could not use its compact status surface")
        presentation.showConversation()
        call.typed="我还想继续聊游戏。";call.sendTyped()
        try await wait("user wants to continue",{begins.last?["text"].string == "我还想继续聊游戏。" && pending[call.session ?? ""] != nil})
        let boundaryLifetime=begins.last!["callLifetime"].string
        endingOrdinal=ordinals[call.session!];reply("这话让我不舒服，就聊到这。")
        try await wait("own decision awaits its actual reply",{call.assistantEnding && terminalRead})
        precondition(call.active,"Autonomous hangup cut off its farewell")
        try await wait("owned boundary disconnects",{call.phase == .ended && revoked.contains(boundaryLifetime)})
        precondition(call.endedByAssistant && !voice.active && !store.companionInCall && store.isRunning && store.draft=="保留正在工作的草稿")
        let report:[String:Any]=["passed":true,"applicationSpeechBoundary":true,"sameSessionAndLifetime":true,"captionAutomaticWithoutControls":true,"inputAndReplyCaptions":true,"singleChrome":true,"lightDarkAndLongText":true,"nativeCaptionMotionFrames":motion.count,"captionTopAnchorStable":true,"captionExpires":true,"captionDoesNotResurrect":true,"farewellWaitsForFinalReceipt":true,"islandClosesOnHangup":true,"screenShareLeaseRevoked":true,"taskLifetimeRevoked":true,"petRestored":true,"mainWorkPreserved":true,"autonomousBoundaryHangup":true,"unsharedCallCanFold":true,"microphoneOpened":false,"screenCaptured":false,"realModelCalled":false]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("checks.json"))
        print("PASS: native event/speech isolation, live input/reply captions, reading hold, farewell receipt+hangup cleanup, island dismissal, task lifetime, pet and main work")
    }
}

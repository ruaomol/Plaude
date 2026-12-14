import AppKit
import PiKit
@testable import Plaude

// Archived standalone desktop-call probe. The current Chat, Code, Duet and Bot
// call recovery paths are exercised by WorkspaceCall and BotVoiceOwnership.
#if PLAUDE_LEGACY_DESKTOP_CALL
@MainActor private final class RecoveryMicrophone: DictationSession {
    var onPartial: ((String)->Void)?;var onError: ((String)->Void)?;var onStatus: ((String)->Void)?;var onLevel: ((Float)->Void)?
    var onUtterance: ((String)->Void)?;var onSpeechStart: (()->Void)?;var onEndpoint: (()->Void)?
    var cancellations=0
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() { cancellations += 1 }
}

@main struct CallRecoveryChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:"Artifacts/call-provider-regression")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite="plaude.call-recovery."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.desktopClawdEnabled=true;prefs.desktopClawdDetached=true;prefs.motion="reduced";prefs.clawdSounds=false;prefs.clawdCallTopics=true
        var pending:[String:CheckedContinuation<JSON,Error>]=[:],cancelled:[CheckedContinuation<JSON,Error>]=[]
        var serial=0,prompts:[String]=[],endCalls:[String]=[],lifetimes:[String]=[]
        let transport=ClawdSessionTransport(request:{method,params,_ in
            if method == "session/new" { serial += 1;return .object(["sessionId":.string("recovery-\(serial)")]) }
            if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) };precondition(method == "session/prompt")
            prompts.append(params["prompt"]!.array[0]["text"].string)
            return try await withCheckedThrowingContinuation { pending[params["sessionId"]!.string]=$0 }
        },notify:{_,params in
            if let task=pending.removeValue(forKey:params["sessionId"]!.string) { cancelled.append(task) }
        },bridge:{operation,_,fields in
            if operation == "begin",let id=fields["callLifetime"]?.string { lifetimes.append(id) }
            if operation == "call_tasks",fields["action"]?.string == "end_call" { endCalls.append(fields["taskID"]!.string) }
            return operation == "call_tasks" ? .array([]):.null
        })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="main-work";store.isRunning=true;store.mode = .code;store.draft="继续保留主窗口草稿"
        let mic=RecoveryMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let desktop=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,callVoice:voice,pointerLocation:{.zero})
        defer { desktop.stop();cancelled.forEach { $0.resume(returning:.object(["stopReason":.string("cancelled")])) } }
        let call=desktop.callController
        @MainActor func wait(_ name:String,_ check:()->Bool) async throws {
            for _ in 0..<500 { if check() { return };try await Task.sleep(for:.milliseconds(20)) }
            throw RPCError("Timeout: "+name)
        }
        func fail(_ code:String) {
            let id=call.session!
            store.client.onUpdate?(id,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string("")]),"_meta":.object(["plaude":.object(["turnFailure":.object(["code":.string(code),"retryable":.bool(code != "auth")]),"admissionID":.string("failure-\(prompts.count)")])])]))
            pending.removeValue(forKey:id)!.resume(throwing:RPCError("Internal error\n{\"details\":\"admitted_turn_failed\"}",data:.object(["details":.string("admitted_turn_failed")])))
        }
        func reply(_ text:String) {
            let id=call.session!
            store.client.onUpdate?(id,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(text)])]))
            pending.removeValue(forKey:id)!.resume(returning:.object(["stopReason":.string("end_turn")]))
        }
        prefs.startClawdCall?()
        try await wait("greeting request",{pending[call.session ?? ""] != nil})
        let session=call.session!,original=prompts[0],lifetime=lifetimes[0],cancelCount=mic.cancellations
        call.typed="未发送的通话草稿"
        fail("server_error")
        try await wait("recoverable error",{call.replyFailure != nil})
        try await Task.sleep(for:.seconds(1))
        precondition(call.phase == .connected && voice.active && mic.cancellations == cancelCount && desktop.inCall,"Provider error disconnected the call or microphone")
        precondition(endCalls.isEmpty && prompts.count == 1,"Provider failure revoked the call lease or auto-retried")
        precondition(call.typed == "未发送的通话草稿" && call.error == nil)
        let oldCaptureError = mic.onError
        mic.onError?("识别服务暂时断开")
        try await wait("microphone failure stays in the call", { call.microphoneMuted && call.error == "识别服务暂时断开" })
        precondition(call.phase == .connected && desktop.inCall && call.typed == "未发送的通话草稿" &&
                     endCalls.isEmpty && call.session == session)
        call.toggleMicrophone()
        try await wait("microphone reopens", { voice.phase == .listening && !call.microphoneMuted && call.error == nil })
        oldCaptureError?("过期的识别错误")
        try await Task.sleep(for:.milliseconds(60))
        precondition(call.phase == .connected && call.error == nil)
        let row=store.companionConversations().first { $0.id == session }!
        precondition(!row.reply.contains("Internal error") && !row.reply.contains("fallback"),"Provider diagnostics entered spoken text")
        let window=NSApp.windows.first { $0.identifier?.rawValue == "PlaudeClawdCall" }!
        func nodes(_ object:Any)->[NSObject] {
            guard let node=object as? NSObject else { return [] }
            let children=(node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren"):node.accessibilityAttributeValue(.children)) as? [Any]
            return [node]+(children ?? []).flatMap(nodes)
        }
        let retry=nodes(window).first { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == "clawd.call.retry" }!
        let view=window.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
        let image=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:image)
        try image.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("native-retry.png"))
        precondition((retry as AnyObject).accessibilityPerformPress?() == true)
        try await wait("manual retry",{pending[session] != nil && prompts.count == 2})
        precondition(prompts[1] == original && call.session == session && lifetimes.last == lifetime,"Retry changed source, session or call ownership")
        reply("听得到，继续说。")
        try await wait("retry reply",{call.subtitle.contains("继续说")})
        call.typed="新的问题";call.sendTyped()
        try await wait("next request",{pending[session] != nil && prompts.count == 3})
        fail("auth");try await wait("nonretryable error",{call.replyFailure?.code == "auth"})
        call.retryReply();try await Task.sleep(for:.milliseconds(100))
        precondition(prompts.count == 3 && call.active,"Nonretryable error repeated a request or ended the call")
        mic.onUtterance?("现在继续聊")
        try await wait("new speech recovers",{pending[session] != nil && prompts.count == 4})
        precondition(call.replyFailure == nil && call.phase == .connected)
        call.end();call.start(session:session)
        try await wait("new call begins",{prompts.count == 5})
        precondition(call.session != session && serial == 2 && lifetimes.last != lifetime,"Redial reused the old native phone conversation")
        let stale=cancelled.removeFirst()
        stale.resume(throwing:RPCError("admitted_turn_failed"))
        try await Task.sleep(for:.milliseconds(300))
        precondition(call.active && call.replyFailure == nil,"Old failure changed the new call")
        precondition(endCalls == [lifetime],"Only explicit hangup should revoke the owning call")
        precondition(store.isRunning && store.sessionID == "main-work" && store.draft == "继续保留主窗口草稿")
        reply("新电话也接通了。")
        let report:[String:Any]=["passed":true,"sameCallAndMicrophone":true,"sameLifetimeOnRetry":true,"manualRetryViaNativeButton":true,"noAutomaticRetry":true,"newSpeechRecovers":true,"oldFailureFenced":true,"mainWorkAndDraftPreserved":true,"realModelCalled":false,"microphoneOpened":false]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("native-recovery.json"))
        print("PASS: provider failure stays connected; typed notice, native Retry, fresh speech, same lease, stale failure fence and main work preserved; no real model/microphone")
    }
}

#else
@main enum CallRecoveryRetired {
    static func main() { print("SKIP: standalone desktop-call UI was retired; run WorkspaceCall and BotVoiceOwnership") }
}
#endif

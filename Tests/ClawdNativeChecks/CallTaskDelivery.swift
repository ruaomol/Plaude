import AppKit
import PiKit
@testable import Plaude

@MainActor private final class DeliveryMicrophone:DictationSession {
    var onPartial:((String)->Void)?,onError:((String)->Void)?,onStatus:((String)->Void)?
    var onLevel:((Float)->Void)?,onUtterance:((String)->Void)?,onSpeechStart:(()->Void)?,onEndpoint:(()->Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async->String { "" }
    func cancel() {}
}

@main struct CallTaskDeliveryChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let suite="plaude.call-task-delivery."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=false;prefs.clawdCallTopics=false
        var jobs:[JSON]=[],prompts:[String]=[],acks:[[String:JSON]]=[],lifetime=""
        var voiceSession: String?
        var pending:CheckedContinuation<JSON,Error>?
        let transport=ClawdSessionTransport(request:{method,params,_ in
            if method == "session/new" {
                let next = voiceSession == nil ? "voice" : "redial-voice"
                voiceSession = next
                return .object(["sessionId":.string(next)])
            }
            if method == "session/load" { return .null }
            if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) };precondition(method == "session/prompt")
            prompts.append(params["prompt"]!.array[0]["text"].string)
            return try await withCheckedThrowingContinuation { pending=$0 }
        },notify:{_,_ in
            let held=pending;pending=nil;held?.resume(returning:.object(["stopReason":.string("cancelled")]))
        },bridge:{operation,_,fields in
            if operation == "begin" { lifetime=fields["callLifetime"]?.string ?? "" }
            if operation == "call_tasks" {
                if fields["action"]?.string == "ack" { acks.append(fields) }
                return .array(jobs)
            }
            return .null
        })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="main-work";store.mode = .code;store.draft="保留主窗口草稿"
        let mic=DeliveryMicrophone(),call=ClawdCallController(store:store,preferences:prefs,voice:VoiceInput(requestMicrophone:{true},makeSession:{mic}))
        defer { call.stop() }
        @MainActor func wait(_ name:String,_ predicate:()->Bool) async throws {
            for _ in 0..<600 { if predicate() { return };try await Task.sleep(for:.milliseconds(20)) }
            throw RPCError("Timeout: \(name), prompts=\(prompts.count), acks=\(acks.count), phase=\(call.phase), error=\(call.error ?? "none")")
        }
        @MainActor func finish(_ text:String, stopReason:String="end_turn") {
            guard let voiceSession else { preconditionFailure("Reply arrived before the call acquired a session") }
            store.client.onUpdate?(voiceSession,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(text)])]))
            let held=pending;pending=nil;held?.resume(returning:.object(["stopReason":.string(stopReason)]))
        }
        func row(_ id:String,_ status:String,parent:String="voice",owner:String,input:String="input-1",admission:String="admission-1",revision:Int=1,result:String="",ended:Bool=false)->JSON {
            .object(["id":.string(id),"parentID":.string(parent),"callLifetime":.string(owner),"callEnded":.bool(ended),"sessionID":.string("worker-"+id),"inputID":.string(input),"admissionID":.string(admission),"title":.string("查最近的AI圈新闻"),"workspace":.string(PiRuntime.workspace.path),"status":.string(status),"result":.string(result),"revision":.number(Double(revision)),"createdAt":.number(Date.now.timeIntervalSince1970),"announced":.bool(false)])
        }
        @MainActor func assertQuiet(_ count:Int,_ name:String) async throws {
            for _ in 0..<250 {
                if prompts.count != count { throw RPCError(name+": a stale task receipt entered this call") }
                try await Task.sleep(for:.milliseconds(20))
            }
        }
        call.start();try await wait("greeting",{pending != nil && !lifetime.isEmpty});finish("喂。")
        try await wait("greeting done",{!call.replying && !call.subtitle.isEmpty})
        let firstLifetime=lifetime
        let foreign=row("old-cancelled","cancelled",parent:"previous-voice",owner:"previous-call")
        let oldLifetime=row("same-session-old-call","completed",owner:"previous-call",result:"OLD_CALL_RESULT")
        jobs=[foreign,oldLifetime,row("legacy-without-lifetime","completed",owner:""),row("revoked","cancelled",owner:lifetime,ended:true),row("current","running",owner:lifetime)]
        await call.tasks.refresh()
        try await assertQuiet(1,"Other calls and a redial with the same session")
        precondition(call.backgroundWorking && call.active)
        jobs=[foreign,oldLifetime,row("current","completed",owner:lifetime,revision:2,result:"CURRENT_RESULT_417")]
        await call.tasks.refresh();try await wait("current result",{pending != nil && prompts.last!.hasPrefix(CompanionDialogue.taskPrefix)})
        precondition(prompts.last!.contains("CURRENT_RESULT_417") && !prompts.last!.contains("OLD_CALL_RESULT"))
        finish("结果是四一七。")
        try await wait("current receipt acknowledged",{acks.count == 1})
        precondition(acks[0]["taskID"]?.string == "current" && acks[0]["inputID"]?.string == "input-1" && acks[0]["admissionID"]?.string == "admission-1")
        try await assertQuiet(2,"Single delivery")
        jobs=[row("current","running",owner:lifetime,input:"input-2",admission:"admission-2",revision:3)]
        await call.tasks.refresh()
        jobs=[row("current","completed",owner:lifetime,revision:2,result:"STALE_RESULT")]
        await call.tasks.refresh()
        try await assertQuiet(2,"Older snapshot of a corrected task")
        // Effects-only settings suppress spoken output but keep the caption.
        prefs.clawdSounds=true;prefs.clawdVoice=false
        call.toggleSpeaker();precondition(!call.speakerMuted)
        jobs=[row("current","completed",owner:lifetime,input:"input-2",admission:"admission-2",revision:4,result:"CORRECTED_RESULT_529")]
        await call.tasks.refresh();try await wait("corrected result",{pending != nil && prompts.count == 3})
        precondition(prompts.last!.contains("CORRECTED_RESULT_529") && !prompts.last!.contains("STALE_RESULT"))
        finish("尝试转达。", stopReason:"cancelled")
        try await wait("cancelled result eligible for redelivery",{pending != nil && prompts.count == 4})
        precondition(acks.count == 1 && prompts.last!.contains("CORRECTED_RESULT_529"))
        finish("改后的结果是五二九。")
        try await wait("effects-only caption acknowledged",{acks.count == 2})
        precondition(acks[1]["inputID"]?.string == "input-2" && acks[1]["admissionID"]?.string == "admission-2")
        try await assertQuiet(4,"Effects-only delivery acknowledged exactly once")
        prefs.clawdSounds=false;prefs.clawdVoice=true
        call.end();call.start(session:"voice")
        try await wait("redial",{pending != nil && prompts.count == 5 && lifetime != firstLifetime});finish("又见面了。")
        try await wait("redial greeting done",{!call.replying})
        jobs=[row("unannounced-before-redial","completed",parent:"redial-voice",owner:firstLifetime,result:"PREVIOUS_CALL_RESULT")]
        await call.tasks.refresh()
        try await assertQuiet(5,"Previous lifetime after redial")
        precondition(!call.backgroundWorking && call.active && acks.count == 2)
        precondition(store.sessionID == "main-work" && store.draft == "保留主窗口草稿")
        let folder=URL(fileURLWithPath:"Artifacts/call-task-relay-20261025")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let report:[String:Any]=["passed":true,"foreignCancelledNotAnnounced":true,"sameSessionOldLifetimeNotAnnounced":true,"currentReceiptDeliveredOnce":true,"correctedAdmissionAndStaleSnapshotFenced":true,"cancelledNarrationRetried":true,"effectsOnlyCaptionAcknowledged":true,"redialFenced":true,"mainDraftPreserved":true,"realModelCalled":false,"microphoneOpened":false]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("native-delivery.json"))
        print("PASS: exact task receipt ownership, cancelled narration retry, effects-only caption delivery, stale snapshots and redial fencing")
    }
}

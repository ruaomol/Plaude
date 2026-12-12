import AppKit
import PiKit
@testable import Plaude

@main struct TaskControlChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let suite="plaude.task-control."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        func row(_ status:String,input:String="input-1",admission:String="admission-1",revision:Int=1)->JSON {
            .object(["id":.string("owned-task"),"sessionID":.string("worker"),"parentID":.string("voice"),"inputID":.string(input),"admissionID":.string(admission),"title":.string("取消回归样例"),"workspace":.string(PiRuntime.workspace.path),"status":.string(status),"revision":.number(Double(revision))])
        }
        var jobs=[row("running")],controls:[[String:JSON]]=[],notifies=0,prompts=0,failControl=false,holdFollowup=false
        var held:CheckedContinuation<JSON,Error>?
        let transport=ClawdSessionTransport(request:{ method,_,_ in
            if method == "session/prompt" { prompts += 1 }
            return .null
        },notify:{_,_ in notifies += 1},bridge:{operation,_,fields in
            guard operation == "call_tasks" else { return .null }
            let action=fields["action"]?.string ?? "list"
            if action == "list" { return .array(jobs) }
            controls.append(fields)
            if failControl { throw RPCError("Isolated control transport outage") }
            if action == "followup",holdFollowup { return try await withCheckedThrowingContinuation { held=$0 } }
            let revision=(jobs.first?["revision"].integer ?? 0)+1
            if action == "cancel" { jobs=[row("cancelled",revision:revision)] }
            if action == "followup" { jobs=[row("running",input:"input-2",admission:"admission-2",revision:revision)] }
            return .array(jobs)
        })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="worker";store.mode = .code;store.isRunning=true
        store.callBackgroundTasks=jobs.map(ClawdBackgroundTask.init)
        func wait(_ condition:()->Bool) async throws {
            for _ in 0..<200 { if condition() { return };try await Task.sleep(for:.milliseconds(10)) }
            throw RPCError("Task control fixture timed out")
        }
        let oldGeneration=store.callTaskObservationGeneration
        store.queuedPrompts=[.init(text:"Must not restart after Stop",files:[])]
        store.cancel();precondition(store.isCancelling)
        try await wait { store.callTaskControlIDs.isEmpty }
        precondition(!store.isRunning && !store.isCancelling && store.queuedPrompts.isEmpty)
        precondition(controls.last?["admissionID"]?.string == "admission-1" && controls.last?["inputID"]?.string == "input-1")
        precondition(notifies==0,"Worker Stop used ACP's unrelated admission")
        try await store.applyCallTaskSnapshot(.array([row("running")]),generation:oldGeneration)
        precondition(!store.isRunning,"A stale list revived a stopped worker")

        // Completing a control after navigation affects only its worker.
        jobs=[row("running",revision:12)];store.callBackgroundTasks=jobs.map(ClawdBackgroundTask.init);store.isRunning=true
        store.draft="不用查了";store.queueCodePrompt(sendNow:true)
        try await wait { controls.last?["action"]?.string == "followup" && store.callTaskControlIDs.isEmpty }
        precondition(store.draft.isEmpty && store.queuedPrompts.isEmpty && store.isRunning)
        precondition(controls.last?["text"]?.string == "不用查了" && prompts==0,"Correction bypassed the durable worker control")

        // Failure keeps an editable draft and reuses its input idempotency key.
        failControl=true;store.draft="保留这次补充"
        await store.send()
        precondition(store.draft == "保留这次补充" && store.callTaskControlErrors["owned-task"] != nil)
        let retryID=controls.last?["requestID"]
        failControl=false;await store.send()
        precondition(controls.last?["requestID"] == retryID && store.draft.isEmpty)
        precondition(store.transcript.items.filter { $0.text == "保留这次补充" }.count == 1,"A retry duplicated the user bubble")
        store.draft="刚刚输入的新草稿"
        _ = await store.sendCallTaskInput(.init(text:"此前按回车的内容",files:[]),to:store.callBackgroundTasks[0],clearComposer:true)
        precondition(store.draft == "刚刚输入的新草稿","A delayed submit cleared newer typing")

        // A Stop supersedes an in-flight correction. Its late response cannot
        // restore running state or overwrite a different conversation's draft.
        jobs=[row("running",revision:20)];store.callBackgroundTasks=jobs.map(ClawdBackgroundTask.init);store.isRunning=true
        holdFollowup=true;store.draft="pending correction"
        let follow=Task { await store.send() }
        try await wait { held != nil }
        store.cancel()
        try await wait { controls.last?["action"]?.string == "cancel" && store.callTaskControlIDs.isEmpty }
        let stopped=store.callBackgroundTasks[0]
        precondition(stopped.status == "cancelled")
        held?.resume(returning:.array([row("running",input:"late",admission:"late",revision:30)]));held=nil
        await follow.value
        precondition(!store.isRunning && store.callBackgroundTasks[0].status == "cancelled")
        holdFollowup=false

        // The same control also works without a selected worker (call shelf /
        // companion), leaving the selected conversation, draft and activity alone.
        jobs=[row("running",revision:40)];store.callBackgroundTasks=jobs.map(ClawdBackgroundTask.init)
        store.sessionID="main";store.draft="主窗口草稿";store.isRunning=false
        precondition(store.cancelFromCompanion(session:"worker"))
        try await wait { store.callTaskControlIDs.isEmpty }
        precondition(store.sessionID == "main" && store.draft == "主窗口草稿" && !store.isRunning)
        precondition(notifies==0 && prompts==0)
        store.sessionID="ordinary";store.isRunning=true
        precondition(store.cancelFromCompanion(session:"ordinary"))
        precondition(notifies==1,"Ordinary companion ACP cancellation was disconnected from its owner")
        // The coworker menu must stop real native work, including delegation
        // after the sender's foreground reply has already ended.
        var botStops:[[String:JSON]]=[],failBotStop=false
        let botSnapshot=try JSONDecoder().decode(JSON.self,from:Data(#"{"bots":[{"id":"test-bot","name":"测试同事","role":"取消验收","instructions":"Fixture","sessionID":"bot-canonical","workspace":"/tmp","revision":"bot-rev"}],"rooms":[],"tasks":[],"activity":[],"links":[{"id":"delivery","sourceID":"test-bot","targetID":"other-bot","status":"claimed"}]}"#.utf8))
        store.botTransport={ fields in
            if fields["action"]?.string == "list" { return botSnapshot }
            botStops.append(fields)
            if failBotStop { throw RPCError("Isolated native Bot stop failure") }
            return .object(["status":.string("stopped")])
        }
        store.mode = .bot;store.isRunning=false
        await store.refreshBotTeam()
        let bot=store.botCoworkers[0]
        precondition(store.botMenuItems(bot.id).contains { $0.id == "stop" && $0.enabled },"Outgoing native delegation lost its Stop action")
        store.performBotMenu("stop",id:bot.id)
        try await wait { botStops.count == 1 && !store.botWorking }
        precondition(botStops[0]["bot_id"]?.string == bot.id && botStops[0]["revision"]?.string == "bot-rev" && botStops[0]["request_id"]?.string.isEmpty == false)
        failBotStop=true;store.draft="保留同事草稿"
        await store.stopBotWork(bot)
        precondition(store.botError != nil && store.draft == "保留同事草稿" && !store.botWorking)
        print("PASS: main-window Stop, exact input/admission fences, stale poll rejection, Code immediate correction, no ACP worker prompts, retry idempotency and draft recovery, Stop supersedes pending correction, background cancellation preserves selected draft; no model/network requests")
    }
}

import AppKit
import PiKit
@testable import Plaude

@main struct CallToolInterruptionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let cases:[(String,JSON,Bool)]=[
            ("clawd_control_music",.object(["action":.string("search")]),true),
            ("pi_music",.object(["action":.string("play"),"track_ids":.array([.string("fixture-id")])]),false),
            ("tool_call",.object(["calls":.array([.object(["name":.string("pi_music"),"arguments":.object(["action":.string("pause")])])])]),true),
            ("clawd_start_task",.object(["request":.string("Fixture task")]),false),
            ("desktop_action",.object(["kind":.string("click")]),true),
            ("ego_browser",.object(["action":.string("fill")]),true),
            ("clawd_control_computer",.object(["action":.string("click"),"element":.number(1)]),true),
            ("clawd_control_browser",.object(["script":.string("Synthetic receipt, not executed")]),true),
            ("tool_describe",.object(["names":.array([.string("pi_music")])]),false),
            ("",.null,true)
        ]
        var results:[[String:Any]]=[]
        for (number,entry) in cases.enumerated() {
            let (tool,input,interruptRunning)=entry
            let suite="plaude.call-tool-interruption."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
            defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
            var pending:CheckedContinuation<JSON,Error>?,cancelCount=0,endCount=0
            var terminalAt: TimeInterval?
            let transport=ClawdSessionTransport(request:{method,params,_ in
                if method == "session/new" { return .object(["sessionId":.string(suite)]) }
                if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) };precondition(method == "session/prompt")
                return try await withCheckedThrowingContinuation { pending=$0 }
            },notify:{method,_ in
                precondition(method == "session/cancel");cancelCount += 1
                let current=pending;pending=nil
                current?.resume(returning:.object(["stopReason":.string("cancelled")]))
            },bridge:{operation,_,_ in
                if operation == "end" { endCount += 1; terminalAt = ProcessInfo.processInfo.systemUptime }
                return .null
            })
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
            store.isConnected=true;store.sessionID="main-work";store.mode = .code
            store.isRunning=true;store.draft="保留主窗口草稿"
            @MainActor func wait(_ predicate:()->Bool) async throws {
                for _ in 0..<400 { if predicate() { return };try await Task.sleep(for:.milliseconds(10)) }
                throw RPCError("Timed out in tool interruption case \(number)")
            }
            let sid=try await store.submitFromCompanion("搜一首歌",session:ClawdConversation.newChatID,expectedMode:.chat,dialogueStyle:"call")
            try await wait { pending != nil }
            let turn=store.companionConversations().first { $0.id == sid }!.turnID
            if !tool.isEmpty {
                store.client.onUpdate?(sid,.object(["sessionUpdate":.string("tool_call"),"toolCallId":.string("music-receipt"),"title":.string(tool),"status":.string(interruptRunning ? "in_progress":"completed"),"rawInput":input,"content":.array([.object(["type":.string("content"),"content":.object(["type":.string("text"),"text":.string("Real fixture receipt")])])])]))
            }
            if !interruptRunning {
                let current=pending;pending=nil;current?.resume(returning:.object(["stopReason":.string("end_turn")]))
                try await wait { endCount == 1 }
            }
            try await store.settleCompanionCallReply(session:sid,turnID:turn)
            let terminalToFollowUpMS = interruptRunning ? terminalAt.map {
                (ProcessInfo.processInfo.systemUptime - $0) * 1_000
            } : nil
            precondition(cancelCount == (interruptRunning ? 1:0))
            precondition(store.companionTranscript(sid).contains { $0.id == turn }, "Pi history was discarded")
            precondition(store.sessionID == "main-work" && store.isRunning && store.draft == "保留主窗口草稿")
            await store.revealCompanionConversation(sid)
            precondition(store.transcript.items.contains { $0.id == "music-receipt" } == !tool.isEmpty,"Native tool history was lost")
            _ = try await store.submitFromCompanion("换个歌手",session:sid,expectedMode:.chat,dialogueStyle:"call")
            try await wait { pending != nil }
            let next=store.companionConversations().first { $0.id == sid }!.turnID
            do {
                try await store.settleCompanionCallReply(session:sid,turnID:turn)
                preconditionFailure("An obsolete interruption affected the next turn")
            } catch { precondition(cancelCount == (interruptRunning ? 1:0)) }
            let current=pending;pending=nil;current?.resume(returning:.object(["stopReason":.string("end_turn")]))
            try await wait { endCount == 2 }
            precondition(next != turn)
            var result: [String: Any] = ["tool":tool.isEmpty ? "tool-free":tool,"interruptedRunningReply":interruptRunning,"receiptPreserved":!tool.isEmpty,"nextTurnAccepted":true,"staleTurnRejected":true]
            if let terminalToFollowUpMS { result["terminalToFollowUpMS"] = terminalToFollowUpMS }
            results.append(result)
        }
        let report = try JSONSerialization.data(withJSONObject:["passed":true,"cases":results,"realModelCalled":false,"audioDeviceOpened":false],options:[.prettyPrinted,.sortedKeys])
        if let index = CommandLine.arguments.firstIndex(of: "--report"), index + 1 < CommandLine.arguments.count {
            try report.write(to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        } else {
            let folder = URL(fileURLWithPath: "Artifacts/call-music-interruption-20261025")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try report.write(to: folder.appendingPathComponent("native-interruption.json"))
        }
        print("PASS: running/completed music interruptions, wrapper/alias calls, retained tool receipts, tool-free interruption, next turn, stale turn fence and main draft isolation; no audio or model")
    }
}

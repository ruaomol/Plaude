import AppKit
import PiKit
@testable import Plaude

@MainActor private final class OwnershipMicrophone:DictationSession {
    var onPartial:((String)->Void)?;var onError:((String)->Void)?;var onStatus:((String)->Void)?;var onLevel:((Float)->Void)?
    var onUtterance:((String)->Void)?;var onSpeechStart:(()->Void)?;var onEndpoint:(()->Void)?
    func configureForCall() {};func start() { onStatus?("正在听写…") }
    func finish() async->String { "" };func cancel() {}
}

@main struct CallMessageOwnershipChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run();app.terminate(nil) } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let suite="plaude.message-ownership."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdVoice=false;prefs.clawdSounds=false;prefs.clawdCallTopics=false;prefs.motion="system"
        var held:CheckedContinuation<JSON,Error>?,cancelled:[CheckedContinuation<JSON,Error>]=[],prompts:[String]=[]
        let transport=ClawdSessionTransport(request:{method,params,_ in
            if method == "session/new" { return .object(["sessionId":.string("ownership-call")]) }
            if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) };precondition(method == "session/prompt")
            prompts.append(params["prompt"]!.array[0]["text"].string)
            return try await withCheckedThrowingContinuation { held=$0 }
        },notify:{_,_ in if let current=held { cancelled.append(current);held=nil } },bridge:{operation,_,_ in operation == "call_tasks" ? .array([]):.null })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="main";store.draft="保留主窗口草稿"
        let mic=OwnershipMicrophone(),call=ClawdCallController(store:store,preferences:prefs,voice:VoiceInput(requestMicrophone:{true},makeSession:{mic}))
        let presentation=ClawdCallIslandPresentation(),surface=ClawdCallWindow(controller:call,presentation:presentation,frameAutosaveName:suite,observeGlobalClicks:{_ in nil})
        defer {
            call.end();surface.close()
            let pending=held;held=nil;pending?.resume(returning:.object(["stopReason":.string("cancelled")]))
            let stale=cancelled;cancelled=[];stale.forEach{$0.resume(returning:.object(["stopReason":.string("cancelled")]))}
        }
        func wait(_ label:String,_ check:()->Bool) async throws {
            for _ in 0..<800 { if check() { return };try await Task.sleep(for:.milliseconds(10)) }
            throw RPCError("Timeout: "+label)
        }
        func delta(_ text:String) {
            store.client.onUpdate?("ownership-call",.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(text)])]))
        }
        call.start();surface.show()
        try await wait("greeting",{held != nil})
        delta("上一轮小 C 的回复")
        try await wait("first reply visible",{if case .reply = call.displayContent { return true };return false})
        let firstReply=call.displayMessageID
        presentation.sharingChanged(true)
        mic.onSpeechStart?();mic.onPartial?("新的用户消息")
        let firstInput=call.displayMessageID
        precondition(firstReply != firstInput && call.displayContent == .recognizing("新的用户消息"))
        delta("这是取消之前迟到的旧片段")
        for _ in 0..<30 {
            try await Task.sleep(for:.milliseconds(10))
            precondition(call.displayContent == .recognizing("新的用户消息"),"The old producer rewrote the user's current caption")
        }
        mic.onEndpoint?();mic.onUtterance?("新的用户消息")
        precondition(call.displayContent == .recognized("新的用户消息") && call.displayMessageID == firstInput)
        try await wait("old request cancellation",{!cancelled.isEmpty})
        let old=cancelled.removeFirst();old.resume(returning:.object(["stopReason":.string("cancelled")]))
        try await wait("next admission",{held != nil && prompts.count == 2})
        precondition(prompts.last == "新的用户消息")
        delta("本轮回复")
        try await wait("new reply visible",{call.displayContent == .reply("本轮回复")})
        let secondReply=call.displayMessageID
        precondition(secondReply != firstInput)
        try await wait("island new reply",{presentation.caption?.text == "本轮回复" && presentation.caption?.input == false && presentation.caption?.messageID == secondReply})
        mic.onSpeechStart?();mic.onPartial?("本轮回复")
        let secondInput=call.displayMessageID
        delta("又一条迟到片段")
        try await wait("same words, new user owner",{presentation.caption?.text == "本轮回复" && presentation.caption?.input == true && presentation.caption?.messageID == secondInput})
        precondition(secondInput != secondReply)
        for _ in 0..<25 {
            try await Task.sleep(for:.milliseconds(10))
            precondition(call.displayContent == .recognizing("本轮回复"))
        }
        precondition(store.sessionID == "main" && store.draft == "保留主窗口草稿")
        let folder=URL(fileURLWithPath:"Artifacts/call-message-motion-20261026")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try "PASS: delayed producer after barge-in cannot change user text; final transcription keeps its owner; fresh reply receives a new owner; identical user/assistant text stays distinct in the island; main draft retained; no microphone or provider call.\n".write(to:folder.appendingPathComponent("ownership.txt"),atomically:true,encoding:.utf8)
        print("PASS: call/island message ownership, late deltas, identical text and delayed cancellation")
    }
}

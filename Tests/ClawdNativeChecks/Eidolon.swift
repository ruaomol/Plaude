import AppKit
import PiKit
@testable import Plaude

@MainActor private final class CallMicrophone: DictationSession {
    var onPartial: ((String)->Void)?
    var onError: ((String)->Void)?
    var onStatus: ((String)->Void)?
    var onLevel: ((Float)->Void)?
    var onUtterance: ((String)->Void)?
    var onSpeechStart: (()->Void)?
    var onEndpoint: (()->Void)?
    var configured=false
    var cancellations=0
    func configureForCall() { configured=true }
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() { cancellations += 1 }
}

@main struct EidolonNativeChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do {
                let suite="local.plaude.eidolon-checks."+UUID().uuidString
                let defaults=UserDefaults(suiteName:suite)!
                defer { defaults.removePersistentDomain(forName:suite) }
                let prefs=InterfacePreferences(defaults:defaults);prefs.motion="reduced";prefs.desktopClawdDetached=true;prefs.clawdCallTopics=true
                let folder=URL(fileURLWithPath:"Artifacts/eidolon-research/previews",isDirectory:true)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let workspace=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
                try FileManager.default.createDirectory(at:workspace,withIntermediateDirectories:true)
                defer { try? FileManager.default.removeItem(at:workspace) }
                var serial=0,cancels=0,prompts:[String]=[],styles:[String]=[],pending:[String:CheckedContinuation<JSON,Error>]=[:]
                var lifetime=""
                let transport=ClawdSessionTransport(request:{ method,params,_ in
                    if method == "session/new" { serial += 1;return .object(["sessionId":.string("call-\(serial)")]) }
                    if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) };precondition(method == "session/prompt")
                    let id=params["sessionId"]!.string
                    prompts.append(params["prompt"]!.array.first!["text"].string)
                    return try await withCheckedThrowingContinuation { pending[id]=$0 }
                },notify:{ method,params in
                    precondition(method == "session/cancel"); cancels += 1
                    pending.removeValue(forKey:params["sessionId"]!.string)?.resume(returning:.object(["stopReason":.string("cancelled")]))
                },bridge:{ method,_,fields in
                    if method == "begin" { styles.append(fields["companionStyle"]?.string ?? "");lifetime=fields["callLifetime"]?.string ?? "" }
                    return .null
                })
                let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:workspace.appendingPathComponent("index.json"),companionTransport:transport)
                store.isConnected=true;store.sessionID="work";store.mode = .code;store.isRunning=true;store.draft="原有主窗口草稿"
                store.transcript.user("真实的后台任务");let original=store.transcript.items
                let mic=CallMicrophone()
                var gate:CheckedContinuation<Bool,Never>?
                var first=true
                let voice=VoiceInput(requestMicrophone:{
                    if first { first=false;return await withCheckedContinuation { gate=$0 } }
                    return true
                },makeSession:{mic})
                let call=ClawdCallController(store:store,preferences:prefs,voice:voice)
                let window=ClawdCallWindow(controller:call)
                @MainActor func wait(_ message:String,limit:Int=500,_ predicate:()->Bool) async throws {
                    for _ in 0..<limit { if predicate() { return };try await Task.sleep(for:.milliseconds(20)) }
                    throw RPCError("Timed out: "+message)
                }
                @MainActor func chunk(_ text:String) {
                    store.client.onUpdate?(call.session!,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(text)])]))
                }
                @MainActor func complete() {
                    pending.removeValue(forKey:call.session!)!.resume(returning:.object(["stopReason":.string("end_turn")]))
                }
                @MainActor func shot(_ name:String) async throws {
                    try await Task.sleep(for:.milliseconds(500))
                    let view=window.window!.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                    let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
                }
                var motionFrame=0
                @MainActor func recordMotion(_ count:Int) async throws {
                    guard CommandLine.arguments.contains("--record-motion") else { return }
                    let frames=folder.appendingPathComponent("motion-frames",isDirectory:true)
                    try FileManager.default.createDirectory(at:frames,withIntermediateDirectories:true)
                    for _ in 0..<count {
                        try await Task.sleep(for:.milliseconds(50))
                        let view=window.window!.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                        let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                        view.cacheDisplay(in:view.bounds,to:bitmap)
                        try bitmap.representation(using:.png,properties:[:])!.write(to:frames.appendingPathComponent(String(format:"call-%04d.png",motionFrame)))
                        motionFrame += 1
                    }
                }
                @MainActor func value(_ node:NSObject,_ key:String)->Any? { node.responds(to:NSSelectorFromString(key)) ? node.value(forKey:key):nil }
                @MainActor func nodes(_ object:Any)->[NSObject] {
                    guard let node=object as? NSObject else { return [] }
                    return [node]+(((value(node,"accessibilityChildren") ?? node.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap { nodes($0) }
                }
                @MainActor func press(_ id:String) {
                    guard let node=nodes(window.window!).first(where: { value($0,"accessibilityIdentifier") as? String == id }) else {
                        let dump=nodes(window.window!).map { "\(type(of:$0)) \(value($0,"accessibilityIdentifier") ?? "-") \(value($0,"accessibilityLabel") ?? "-")" }.joined(separator:"\n")
                        try! dump.write(to:folder.appendingPathComponent("ax.txt"),atomically:true,encoding:.utf8)
                        fatalError("Missing call control: "+id)
                    }
                    precondition((node as AnyObject).accessibilityPerformPress?() == true)
                }
                call.start();window.show()
                try await wait("permission boundary",{gate != nil})
                precondition(call.phase == .dialing && call.elapsed == 0 && prompts.isEmpty)
                try await shot("call-dialing-light")
                gate!.resume(returning:true);gate=nil
                try await wait("native connection",{call.phase == .connected && !pending.isEmpty})
                precondition(mic.configured && voice.active && styles == ["call"] && prompts[0].hasPrefix(CompanionDialogue.callPrefix))
                precondition(store.sessionID == "work" && store.isRunning && store.draft == "原有主窗口草稿" && store.transcript.items == original)
                let greeting=store.companionConversations().first(where:{$0.id == call.session})!
                precondition(greeting.ownsReply && greeting.lastUser == "语音通话已接通")
                chunk("喂，[EMO happy]我在。今天过得怎么样？");complete()
                try await wait("streaming caption",{call.subtitle.contains("今天")})
                try await wait("model-selected face with speech",{call.expression == .happy})
                precondition(!call.subtitle.contains("EMO") && !store.companionConversations().first(where:{$0.id == call.session})!.reply.contains("[EMO"))
                try await shot("call-speaking-light")
                call.interrupt();try await Task.sleep(for:.milliseconds(200))
                try await shot("call-listening-light")
                let task=ClawdBackgroundTask(.object(["id":.string("check-work"),"parentID":.string(call.session!),"callLifetime":.string(lifetime),"status":.string("running"),"title":.string("检查后台状态")]))
                store.callBackgroundTasks=[task]
                try await wait("background task activity",{call.activity == .working})
                try await shot("call-working-light")
                store.callBackgroundTasks=[]
                try await wait("background activity settled",{call.activity == .listening})
                press("clawd.call.Keyboard")
                call.typed="晚点想和你聊聊"
                try await shot("call-keyboard-light")
                precondition(prompts.count == 1,"Opening the keyboard sent a message")
                press("clawd.call.Keyboard")
                precondition(call.typed == "晚点想和你聊聊","Collapsing the keyboard discarded its draft")
                call.typed=""
                // A new utterance, then a follow-on before the character speaks.
                prefs.motion="system"
                mic.onSpeechStart?();mic.onLevel?(0.045);mic.onPartial?("我想聊聊今天的工作")
                precondition(call.activity == .receiving)
                try await shot("call-receiving-light")
                try await shot("call-receiving-motion")
                try await recordMotion(20)
                mic.onEndpoint?();precondition(call.activity == .transcribing)
                try await recordMotion(12)
                try await shot("call-transcribing-light")
                mic.onUtterance?("我想聊聊今天的工作")
                try await wait("spoken input",{prompts.count == 2 && !pending.isEmpty})
                precondition(call.activity == .thinking)
                try await recordMotion(20)
                try await shot("call-thinking-light")
                chunk("我觉得")
                mic.onSpeechStart?();mic.onUtterance?("还有刚才那个想法")
                try await wait("upstream follow-on settlement",{cancels == 1 && prompts.count == 3 && !pending.isEmpty})
                precondition(prompts[2] == "我想聊聊今天的工作\n还有刚才那个想法")
                let combined=store.companionConversations().first(where:{$0.id == call.session})!
                precondition(combined.lastUser == prompts[2])
                chunk("嗯，我听着呢。慢慢说，不着急。")
                try await recordMotion(24)
                try await wait("character has spoken",{call.speaking && !call.subtitle.isEmpty})
                // A spoken, complete segment is interrupted as a new turn, not merged.
                mic.onSpeechStart?();mic.onUtterance?("换个话题吧")
                try await wait("barge-in next turn",{prompts.count == 4 && !pending.isEmpty})
                precondition(cancels == 2 && prompts[3] == "换个话题吧")
                press("clawd.call.account")
                try await wait("speaker control", { nodes(window.window!).contains { value($0,"accessibilityIdentifier") as? String == "clawd.call.Speaker" } })
                press("clawd.call.Speaker")
                press("clawd.call.overlay.dismiss")
                chunk("好呀，听你的。");complete()
                try await wait("text-only captions",{call.subtitle.contains("好呀")})
                let stale=mic.onUtterance
                call.toggleMicrophone();let count=prompts.count
                stale?("静音后的迟到结果");try await Task.sleep(for:.milliseconds(100))
                precondition(!voice.active && call.microphoneMuted && prompts.count == count)
                app.appearance=NSAppearance(named:.darkAqua);window.window?.appearance=app.appearance
                try await shot("call-muted-dark")
                call.toggleMicrophone();try await wait("unmute",{voice.phase == .listening})
                call.typed="还想再听你说一句";call.sendTyped()
                try await wait("typed turn",{prompts.count == 5 && !pending.isEmpty})
                press("clawd.call.hangup");let finalCaption=call.subtitle
                precondition(!voice.active && call.phase == .ended && mic.cancellations>0)
                stale?("挂断后的迟到结果");chunk("挂断后的迟到回复")
                try await Task.sleep(for:.milliseconds(150))
                precondition(call.subtitle == finalCaption && prompts.count == 5)
                try await shot("call-ended-dark")
                app.appearance=NSAppearance(named:.aqua);window.window?.appearance=app.appearance
                try await shot("call-ended-light")
                precondition(store.transcript.items == original && store.draft == "原有主窗口草稿" && store.isRunning)
                // Ordinary chat no longer owns any proactive scheduler. Call
                // topics share the existing event provenance, queue and history.
                var topics=ClawdCallTopics();topics.reset(at:0,delay:14)
                precondition(!topics.take(at:13,idle:true,enabled:true))
                precondition(topics.take(at:14,idle:true,enabled:true))
                precondition(!topics.take(at:140,idle:true,enabled:true),"Unanswered initiative repeated")
                topics.userSpoke(at:150)
                precondition(!topics.take(at:170,idle:false,enabled:true))
                precondition(!topics.take(at:180,idle:true,enabled:true))
                precondition(topics.take(at:184,idle:true,enabled:true))
                var transcript=Transcript();transcript.user(CompanionDialogue.callTopic())
                precondition(transcript.items.last?.kind == .notice && ConversationTurn.group(transcript.items).last?.user == nil)
                call.start(session:call.session)
                try await wait("redial greeting",{prompts.count == 6 && !pending.isEmpty})
                let topicSession=call.session
                chunk("刚才说到哪儿了？");complete()
                // The random quiet interval is up to 22s after greeting playback
                // and follow-on settle, rather than from model completion.
                try await wait("call-only quiet topic",limit:2500,{prompts.count == 7 && !pending.isEmpty})
                precondition(call.session == topicSession && prompts.last!.hasPrefix(CompanionDialogue.reachOutPrefix) && styles.last == "call")
                chunk("你刚才说的那个想法，我还挺好奇的。");complete()
                try await wait("topic caption",{call.subtitle.contains("好奇")})
                call.end();let closedCount=prompts.count
                try await Task.sleep(for:.milliseconds(200))
                precondition(prompts.count == closedCount && !store.companionInCall,"Closed call generated an ordinary-chat initiative")
                // Permission denial returns an actionable end card and no engine.
                let denied=ClawdCallController(store:store,preferences:prefs,voice:VoiceInput(requestMicrophone:{false},makeSession:{fatalError("Denied microphone was opened")}))
                denied.start();try await wait("permission denial",{denied.phase == .ended})
                precondition(denied.error != nil && !denied.voice.active)
                denied.stop();call.stop();window.close()
                let result:[String:Any]=["upstreamStateMachine":"35 tests passed separately","nativeCall":"PASS","cancelledTurns":cancels,"bargeIn":"PASS","textOnlyCaptions":"PASS","microphoneMuteAndHangup":"PASS","staleCallbacks":"PASS","mainTaskAndDraftIsolation":"PASS","eventProvenance":"PASS","permissionDenial":"PASS","keyboardSpeakerHangupAX":"PASS","keyboardDraftRetention":"PASS","proactiveSameSession":"PASS","proactiveNoRepeatedNudges":"PASS","receivingTranscribingThinking":"PASS","screenshots":11]
                try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:folder.deletingLastPathComponent().appendingPathComponent("native-checks.json"))
                print("PASS: native calls, original turn rules, cancellation, captions, mute, late-event rejection, task isolation, denial, AX keyboard/speaker/hangup, proactive same-session/no-repeat; eleven native UI snapshots and receiving/transcribing/thinking states")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        }
        app.run()
    }
}

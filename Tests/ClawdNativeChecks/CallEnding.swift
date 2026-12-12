import AppKit
import PiKit
@testable import Plaude

@MainActor private final class EndingMicrophone:DictationSession {
    var onPartial:((String)->Void)?;var onError:((String)->Void)?;var onStatus:((String)->Void)?;var onLevel:((Float)->Void)?
    var onUtterance:((String)->Void)?;var onSpeechStart:(()->Void)?;var onEndpoint:(()->Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async->String { "" }
    func cancel() {}
}
@main struct CallEndingChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let suite="local.plaude.call-ending."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
                let prefs=InterfacePreferences(defaults:defaults);prefs.clawdCallTopics=false;prefs.motion="reduced"
                defer { defaults.removePersistentDomain(forName:suite) }
                var pending:[String:CheckedContinuation<JSON,Error>]=[:],ordinals:[String:Int]=[:],endings:[String:[Int:JSON]]=[:],serial=0,prompts=0,cancelled:[String]=[]
                var admissions: [String: [String: JSON]] = [:]
                let transport=ClawdSessionTransport(request:{method,params,_ in
                    if method == "session/new" { serial += 1;return .object(["sessionId":.string("ending-\(serial)")]) }
                    if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) }
                    guard method == "session/prompt" else { throw RPCError("Unexpected method "+method) }
                    prompts += 1
                    return try await withCheckedThrowingContinuation { pending[params["sessionId"]!.string]=$0 }
                },notify:{_,params in
                    let id=params["sessionId"]!.string;cancelled.append(id)
                    pending.removeValue(forKey:id)?.resume(returning:.object(["stopReason":.string("cancelled")]))
                },bridge:{method,id,fields in
                    if method == "begin" {
                        ordinals[id] = fields["ordinal"]!.integer!
                        admissions[id] = fields
                    }
                    if method == "end",let ordinal=fields["ordinal"]?.integer { return .object(["callEnding":endings[id]?[ordinal] ?? .null]) }
                    return .null
                })
                let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
                defer { try? FileManager.default.removeItem(at:index) }
                let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
                store.isConnected=true;store.sessionID="main-work";store.mode = .code;store.isRunning=true;store.draft="保留这个草稿"
                store.transcript.user("正在进行的工作")
                let mic=EndingMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
                let call=ClawdCallController(store:store,preferences:prefs,voice:voice)
                // The controller under test owns the visible native call window.
                let visible=ClawdCallWindow(controller:call);visible.show()
                @MainActor func wait(_ message:String,_ predicate:()->Bool) async throws {
                    for _ in 0..<600 { if predicate() { return };try await Task.sleep(for:.milliseconds(20)) }
                    throw RPCError("Timed out: "+message)
                }
                @MainActor func chunk(_ text: String, receipt: [String: JSON]? = nil) {
                    var update: [String: JSON] = [
                        "sessionUpdate": .string("agent_message_chunk"),
                        "content": .object(["type": .string("text"), "text": .string(text)])
                    ]
                    if let receipt { update["_meta"] = .object(["plaude": .object(["callEnding": .object(receipt)])]) }
                    store.client.onUpdate?(call.session!, .object(update))
                }
                @MainActor func receipt(for session: String, reason: String = "farewell") -> [String: JSON] {
                    let fields = admissions[session]!
                    return [
                        "turnToken": fields["companionTurnToken"] ?? .null,
                        "lifetime": fields["callLifetime"]!,
                        "inputRevision": fields["companionInputRevision"]!,
                        "ordinal": fields["ordinal"]!,
                        "reason": .string(reason)
                    ]
                }
                @MainActor func reply(_ text:String,end:Bool=false,reason:String="farewell") {
                    let id=call.session!,ordinal=ordinals[id]!
                    if end { endings[id,default:[:]][ordinal] = .object(["ordinal":.number(Double(ordinal)),"reason":.string(reason)]) }
                    chunk(text)
                    pending.removeValue(forKey:id)!.resume(returning:.object(["stopReason":.string("end_turn")]))
                }
                call.start();try await wait("greeting",{pending[call.session ?? ""] != nil});reply("你刚才提到挂断，是哪里有问题？")
                try await wait("ordinary spoken phrase",{!call.replying && !call.speaking && !call.subtitle.isEmpty})
                precondition(call.active && !call.endedByAssistant,"Plain words incorrectly ended the call")
                call.typed="先这样，拜拜";call.sendTyped()
                try await wait("farewell request",{pending[call.session ?? ""] != nil});reply("好，回头聊。",end:true)
                try await wait("farewell voice",{call.speaking || call.subtitle.contains("回头聊")})
                precondition(call.active,"AI cut the farewell audio off")
                try await wait("assistant finished call",{call.phase == .ended})
                precondition(call.endedByAssistant && !voice.active && !store.companionInCall)
                precondition(store.companionConversations().first(where:{$0.id == call.session})?.lastUser == "Clawd 已挂断")
                precondition(store.isRunning && store.draft == "保留这个草稿" && !cancelled.contains("main-work"))
                let folder=URL(fileURLWithPath:"Artifacts/clawd-call-ending")
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let view=visible.window!.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:bitmap)
                try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("assistant-ended.png"))
                call.start(session:call.session);try await wait("second greeting",{pending[call.session ?? ""] != nil});reply("又接上了。")
                try await wait("second ready",{!call.replying && !call.speaking && !call.subtitle.isEmpty})
                call.typed="那先挂了";call.sendTyped();try await wait("second ending request",{pending[call.session ?? ""] != nil})
                // Barge in before a successful turn/outcome is recorded. Its late
                // receipt must not end the new turn.
                let interrupted = receipt(for: call.session!)
                chunk("好，回头聊。")
                try await wait("interruptible farewell",{call.speaking})
                let beforeBargeIn=prompts
                mic.onSpeechStart?();mic.onUtterance?("等一下，还有一句")
                try await wait("barge in before hangup",{prompts>beforeBargeIn && pending[call.session ?? ""] != nil})
                chunk("", receipt: interrupted)
                reply("你说。")
                try await Task.sleep(for:.seconds(3))
                precondition(call.active && !call.endedByAssistant,"Interrupted ending receipt killed the next turn")
                call.typed="由你决定结束这段冒犯性的交流";call.sendTyped()
                try await wait("independent boundary request",{pending[call.session ?? ""] != nil});reply("这样的交流我不接受，先挂了。",end:true,reason:"boundary")
                try await wait("boundary committed without consent",{call.assistantEnding})
                let committedPrompts=prompts
                mic.onSpeechStart?();mic.onUtterance?("别挂，继续说")
                try await wait("independent boundary ending",{call.phase == .ended})
                precondition(prompts == committedPrompts,"Committed AI ending waited for user consent")
                precondition(call.endedByAssistant && !voice.active)

                call.start(session: call.session);try await wait("live receipt call greeting", { pending[call.session ?? ""] != nil })
                let priorTurn = receipt(for: call.session!)
                reply("视频里那个人刚才说‘拜拜’，我们继续聊。")
                try await wait("quoted farewell settles", { !call.replying && !call.speaking && call.subtitle.contains("继续聊") })
                precondition(call.active && !call.assistantEnding, "Quoted farewell ended without a receipt")
                call.typed = "今天聊到这儿，拜拜";call.sendTyped()
                try await wait("live farewell admission", { pending[call.session ?? ""] != nil })
                let current = receipt(for: call.session!)
                let liveID = call.session!
                let revision = call.controlRevision
                let beforeReceipt = prompts
                // Mismatched receipt ownership cannot latch even with the current
                // session supplied by the ACP envelope.
                let invalid: [(String, JSON)] = [
                    ("turnToken", priorTurn["turnToken"]!),
                    ("lifetime", .string(UUID().uuidString)),
                    ("inputRevision", .number(Double(revision) + 1)),
                    ("ordinal", .number(Double(ordinals[liveID]!) + 1))
                ]
                for (key, value) in invalid {
                    var stale = current
                    stale[key] = value
                    chunk("", receipt: stale)
                    precondition(!call.assistantEnding, "Mismatched \(key) committed a hangup")
                }
                try await Task.sleep(for: .milliseconds(100))
                precondition(!call.assistantEnding, "A stale signal committed a deferred hangup")
                // Acknowledged by the real tool before its farewell text or
                // session/prompt response. Input callbacks can race in the very
                // same main-actor turn and must not interrupt this reply.
                chunk("", receipt: current)
                mic.onSpeechStart?();mic.onEndpoint?();mic.onUtterance?("拜拜，听得见吗")
                call.typed = "挂断确认后的草稿";call.sendTyped()
                precondition(call.assistantEnding && call.controlRevision == revision && call.typed == "挂断确认后的草稿",
                             "Tool confirmation did not protect the pending farewell from repeated input")
                precondition(!current["turnToken", default: .null].string.isEmpty, "Farewell admission did not carry its own turn identity")
                precondition(pending[liveID] != nil && call.active && !call.speaking, "Ending cut off the still-pending reply")
                chunk("好，回头见。")
                try await wait("live receipt farewell actually plays", { call.speaking && call.subtitle.contains("回头") })
                precondition(call.active && pending[liveID] != nil, "Ending completed before the reply RPC settled")
                pending.removeValue(forKey: liveID)!.resume(returning: .object(["stopReason": .string("end_turn")]))
                try await wait("live receipt ends without a duplicate terminal receipt", { call.phase == .ended })
                precondition(call.endedByAssistant && !voice.active && prompts == beforeReceipt && !cancelled.contains(liveID))
                precondition(store.isRunning && store.draft == "保留这个草稿")

                call.start(session:call.session);try await wait("manual redial",{pending[call.session ?? ""] != nil})
                call.end();precondition(!call.endedByAssistant)
                visible.close()
                print("PASS: authoritative per-turn AI ending, quoted prose, farewell playback, pre-commit barge-in, live receipt blocks same-tick input, stale ownership rejection, terminal fallback, autonomous boundary, preserved main work/draft and redial reset (\(prompts) turns)")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
}

import AppKit
import PiKit
@testable import Plaude

@main struct CallConversationStyleChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let name="local.plaude.conversation-style."+UUID().uuidString
                let defaults=UserDefaults(suiteName:name)!
                defer { defaults.removePersistentDomain(forName:name) }
                let index=FileManager.default.temporaryDirectory.appendingPathComponent(name+".json")
                defer { try? FileManager.default.removeItem(at:index) }
                var ordinal=0,endCount=0,decision="listen",accepted=true,forcedOrdinal:Int?
                var feed:((String)->Void)?
                let transport=ClawdSessionTransport(request:{ method,_,_ in
                    if method == "session/new" { return .object(["sessionId":.string(name)]) }
                    guard method == "session/prompt" else { throw RPCError("Unexpected request") }
                    feed?(decision == "listen" ? "嗯，你先坐会儿。":"那接着聊。")
                    return .object(["stopReason":.string("end_turn")])
                },notify:{_,_ in},bridge:{method,_,fields in
                    if method == "begin" { ordinal=fields["ordinal"]!.integer! }
                    if method == "end" {
                        endCount += 1
                        return .object(["callDisposition":.object([
                            "ordinal":.number(Double(forcedOrdinal ?? ordinal)),
                            "state":.string(decision),"accepted":.bool(accepted)])])
                    }
                    return .null
                })
                let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
                store.isConnected=true;store.sessionID="main-work";store.mode = .code
                store.isRunning=true;store.draft="Keep my draft"
                feed={text in store.client.onUpdate?(name,.object([
                    "sessionUpdate":.string("agent_message_chunk"),
                    "content":.object(["type":.string("text"),"text":.string(text)])]))}
                @MainActor func wait(_ predicate:()->Bool) async throws {
                    for _ in 0..<300 { if predicate() { return };try await Task.sleep(for:.milliseconds(10)) }
                    throw RPCError("Timed out waiting for the native call receipt")
                }
                let sid=try await store.submitFromCompanion("我想安静坐会儿。",session:ClawdConversation.newChatID,expectedMode:.chat,dialogueStyle:"call")
                try await wait { endCount == 1 }
                let first=store.companionConversations().first(where:{$0.id == sid})!.turnID
                precondition(store.companionCallDisposition(session:sid,turnID:first) == "listen")
                precondition(store.companionCallEnding(session:sid,turnID:first) == nil)
                precondition(store.companionCallDisposition(session:"other-session",turnID:first) == nil)
                var topics=ClawdCallTopics();topics.reset(at:0,delay:16)
                topics.leaveSpace()
                precondition(!topics.take(at:10_000,idle:true,enabled:true),"A timer disturbed deliberate quiet")
                precondition(!topics.take(at:20_000,idle:false,enabled:true))
                precondition(!topics.take(at:30_000,idle:true,enabled:true))
                topics.userSpoke(at:40_000)
                precondition(!topics.take(at:40_015,idle:true,enabled:true))
                precondition(topics.take(at:40_016,idle:true,enabled:true),"Real input did not reopen initiative")
                precondition(!topics.take(at:50_000,idle:true,enabled:true),"Unanswered initiative repeated")
                topics.reset(at:0,delay:16)
                precondition(topics.take(at:16,idle:true,enabled:true),"Redial kept the old quiet state")
                decision="continue"
                _ = try await store.submitFromCompanion("现在想聊聊了。",session:sid,expectedMode:.chat,dialogueStyle:"call")
                try await wait { endCount == 2 }
                let second=store.companionConversations().first(where:{$0.id == sid})!.turnID
                precondition(first != second)
                precondition(store.companionCallDisposition(session:sid,turnID:first) == nil,"Old outcome affected a later turn")
                precondition(store.companionCallDisposition(session:sid,turnID:second) == "continue")
                decision="listen";forcedOrdinal=0
                _ = try await store.submitFromCompanion("新一轮。",session:sid,expectedMode:.chat,dialogueStyle:"call")
                try await wait { endCount == 3 }
                let third=store.companionConversations().first(where:{$0.id == sid})!.turnID
                precondition(store.companionCallDisposition(session:sid,turnID:third) == nil,"Stale ordinal was accepted")
                forcedOrdinal=nil;accepted=false
                _ = try await store.submitFromCompanion("再说一句。",session:sid,expectedMode:.chat,dialogueStyle:"call")
                try await wait { endCount == 4 }
                let fourth=store.companionConversations().first(where:{$0.id == sid})!.turnID
                precondition(store.companionCallDisposition(session:sid,turnID:fourth) == nil,"Rejected outcome was accepted")
                precondition(store.draft == "Keep my draft" && store.isRunning && store.sessionID == "main-work")
                print("PASS: native per-turn listen receipt, cross-session/stale/rejected outcome guards, quiet until real input, one initiative per answer, redial reset, work/draft preservation; no audio hardware opened")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        }
        app.run()
    }
}

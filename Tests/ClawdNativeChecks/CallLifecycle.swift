import AppKit
import PiKit
@testable import Plaude

@main struct CallLifecycleChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let suite="plaude.call-lifecycle."+UUID().uuidString
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let defaults=UserDefaults(suiteName:suite)!,index=folder.appendingPathComponent("index.json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder) }
        var serial=0,exists=Set<String>(),ended=Set<String>(),prompts:[String:[String]]=[:],lifetimes:[String:String]=[:]
        var delayed:CheckedContinuation<JSON,Error>?,cancelled:[String]=[]
        var emit:((String)->Void)?
        let transport=ClawdSessionTransport(request:{method,params,_ in
            if method == "session/new" {
                serial += 1;let id="phone-\(serial)";exists.insert(id)
                if serial == 3 { return try await withCheckedThrowingContinuation { delayed=$0 } }
                return .object(["sessionId":.string(id)])
            }
            if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) };precondition(method == "session/prompt")
            let id=params["sessionId"]!.string
            prompts[id,default:[]].append(params["prompt"]!.array[0]["text"].string)
            emit?(id)
            return .object(["stopReason":.string("end_turn")])
        },notify:{_,params in cancelled.append(params["sessionId"]!.string) },bridge:{operation,id,fields in
            if operation == "begin" {
                let lifetime=fields["callLifetime"]?.string ?? ""
                if ended.contains(lifetime) { throw RPCError("This call ended") }
                lifetimes[id]=lifetime
            }
            if operation == "call_tasks",fields["action"]?.string == "end_call" { ended.insert(fields["taskID"]!.string) }
            return operation == "call_tasks" ? .array([]):.null
        })
        let library=SessionLibraryTransport(delete:{exists.remove($0)},exists:{exists.contains($0)},list:{_ in
            // Intentionally late catalog snapshots include a deleted phone.
            .object(["sessions":.array(["phone-1","phone-2"].map { id in .object(["id":.string(id),"source":.string("local"),"message_count":.number(2),"cwd":.string(folder.path)]) })])
        })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport,sessionLibraryTransport:library)
        store.isConnected=true;store.sessionID="main";store.draft="保留主窗口草稿"
        emit={id in store.client.onUpdate?(id,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string("接通了")])]))}
        @MainActor func wait(_ name:String,_ check:()->Bool) async throws {
            for _ in 0..<500 { if check() { return };try await Task.sleep(for:.milliseconds(10)) }
            throw RPCError("Timeout: "+name)
        }
        let old=try await store.submitFromCompanion("OLD_CALL_PRIVATE_MARKER",session:ClawdConversation.newChatID,expectedMode:.chat,dialogueStyle:"call",callLifetime:"seed")
        try await wait("seed idle") { store.companionConversations().first{$0.id==old}?.running == false }
        precondition(store.sessionRecords[old]?.companionHistoryOrigin == .text && !store.isRealtimeCallSession(old))
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=false;prefs.clawdVoice=false;prefs.clawdCallTopics=false
        let mic=LifecycleMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let call=ClawdCallController(store:store,preferences:prefs,voice:voice)
        defer { call.stop();delayed?.resume(throwing:CancellationError()) }
        call.start(session:old)
        try await wait("fresh call") { call.session == "phone-2" && prompts["phone-2"] != nil }
        precondition(store.sessionRecords["phone-2"]?.companionHistoryOrigin == .voice && store.isRealtimeCallSession("phone-2"))
        call.useText()
        precondition(call.session == "phone-2" && store.isRealtimeCallSession("phone-2"),"Changing medium moved the original phone history")
        precondition(prompts["phone-2"]?.allSatisfy{!$0.contains("OLD_CALL_PRIVATE_MARKER")} == true,"Old call transcript entered the new phone")
        call.end();call.start(session:"phone-2")
        try await wait("delayed third creation") { delayed != nil }
        call.end();call.start(session:"phone-2")
        try await wait("fourth dial bypasses obsolete creation") { call.session == "phone-4" && ended.count == 2 }
        let pending=delayed;delayed=nil;pending?.resume(returning:.object(["sessionId":.string("phone-3")]))
        try await wait("late third creation settled") { store.companionConversations().first{$0.id=="phone-3"}?.running == false }
        precondition(call.session == "phone-4" && call.active && prompts["phone-3"] == nil && !cancelled.contains("phone-4"),"Late creation hijacked or cancelled a new phone")
        precondition(Set(lifetimes.values).count == lifetimes.count,"A fresh call reused a lifetime")
        try await wait("fourth idle") { store.companionConversations().first{$0.id=="phone-4"}?.running == false }
        let activeRemoved=await store.performSessionLibraryAction("delete",ids:["phone-4"])
        try await wait("delete quiet active phone closes call") { !call.active }
        precondition(activeRemoved == ["phone-4"] && call.error == nil,"Deleting the current idle phone did not cleanly end its lease")
        let staleMetadata=try JSONEncoder().encode(store.sessionRecords)
        let worker=ClawdBackgroundTask(.object(["id":.string("independent-job"),"sessionID":.string("independent-worker"),"parentID":.string("phone-2"),"status":.string("completed"),"workspace":.string(folder.path)]))
        try await store.adoptCallTask(worker)
        exists.insert("independent-worker")
        store.isConnected=false
        let removed=await store.performSessionLibraryAction("delete",ids:["phone-2"])
        precondition(removed == ["phone-2"] && !exists.contains("phone-2"))
        try await store.adoptCallTask(worker)
        precondition(store.sessionRecords["independent-worker"]?.callParentID == nil && exists.contains("independent-worker"),"Deleting a phone destroyed independent work or its late receipt restored the deleted parent group")
        precondition(store.sessionID == "main" && store.draft == "保留主窗口草稿")
        // A cold launch merges both defaults and disk. Neither old source may
        // restore an acknowledged deletion, even if a catalog/receipt is late.
        defaults.set(staleMetadata,forKey:"sessionMetadata");try staleMetadata.write(to:index)
        var legacy=store.sessionRecords
        legacy["legacy-deleted"] = .init(mode:.chat,cwd:folder.path,title:"曾删除的通话",realtimeCall:true)
        defaults.set(try JSONEncoder().encode(legacy),forKey:"sessionMetadata")
        let restarted=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport,sessionLibraryTransport:library)
        restarted.isConnected=true;await restarted.refreshSessions()
        precondition(restarted.sessionRecords["phone-2"] == nil && !restarted.sessions.contains{$0.id=="phone-2"},"Deleted phone reappeared after cold launch or late catalog")
        precondition(restarted.sessionRecords["legacy-deleted"] == nil && defaults.stringArray(forKey:"deletedSessions.default")?.contains("legacy-deleted") == true,"Legacy ghost was removed without durable backend proof")
        let count=serial
        do { _ = try await restarted.submitFromCompanion("旧通话不能复活",session:"phone-2",expectedMode:.chat,dialogueStyle:"call");preconditionFailure("Deleted phone accepted input") } catch {}
        precondition(serial == count,"Deleted phone was silently recreated")
        print("PASS: fresh session per dial; no previous call context; fast redial across delayed creation; old callbacks fenced; durable deletion across stale disk/defaults/catalog; main draft preserved")
    }
}

@MainActor private final class LifecycleMicrophone:DictationSession {
    var onPartial:((String)->Void)?;var onError:((String)->Void)?;var onStatus:((String)->Void)?;var onLevel:((Float)->Void)?
    var onSpeechStart:(()->Void)?;var onUtterance:((String)->Void)?;var onEndpoint:(()->Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async->String { "" }
    func cancel() {}
}

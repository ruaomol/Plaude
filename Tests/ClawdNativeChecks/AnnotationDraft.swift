import AppKit
import PiKit
@testable import Plaude

@main struct AnnotationDraftChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "Artifacts/point-taken-integration-20261118")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite="plaude.annotation.draft."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=folder.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        var prompts=[JSON]()
        let transport=ClawdSessionTransport(request:{ method,params,_ in
            if method=="session/new" { return .object(["sessionId":.string(suite)]) }
            if method=="_plaude/companion" { return .object([:]) }
            guard method=="session/prompt" else { throw RPCError("Unexpected "+method) }
            prompts.append(.object(params));return .object(["stopReason":.string("end_turn")])
        },notify:{_,_ in},bridge:{ operation,_,_ in operation=="call_tasks" ? .array([]):.null })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="main";store.draft="保留工作草稿"
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=false;prefs.clawdVoice=false;prefs.clawdCallTopics=false
        let call=ClawdCallController(store:store,preferences:prefs);defer { call.stop() }
        let aURL=folder.appendingPathComponent("draft-a.png"),bURL=folder.appendingPathComponent("draft-b.png"),cURL=folder.appendingPathComponent("draft-c.png")
        let image=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG0sAAAAASUVORK5CYII=")!
        for url in [aURL,bURL,cURL] { try image.write(to:url) }
        let a=try ClawdAttachmentReader.read(aURL),b=try ClawdAttachmentReader.read(bURL),c=try ClawdAttachmentReader.read(cURL)
        let resource=Attachment(url:folder.appendingPathComponent("notes.txt"),block:.object(["type":.string("resource"),"resource":.object(["uri":.string("fixture:text"),"text":.string("Reference")])]))
        let ghost=folder.appendingPathComponent("removed.png")
        var draft=ClawdCompanionInput(text:"总要求",selection:"原选文",files:[resource,a,b])
        let firstObservation:JSON = .object(["fixture":.string("first-page-scope")])
        let secondObservation:JSON = .object(["fixture":.string("second-page-scope")])
        let currentObservation:JSON = .object(["fixture":.string("current-page-scope")])
        draft.screenAnnotations=[.init(url:bURL,text:"第二页",observation:secondObservation),.init(url:aURL,text:"旧说明"),.init(url:aURL,text:"已修改说明",observation:firstObservation),.init(url:ghost,text:"已移除页"),.init(url:resource.url,text:"不是图片")]
        precondition(draft.validScreenAnnotations.map(\.id)==[a.id,b.id])
        let prompt=draft.prompt("总要求")
        precondition(prompt.hasPrefix("> 原选文\n\n总要求"))
        precondition(prompt.contains(InterfaceLanguage.format("附件 %d 的圈选说明：",2)+"\n已修改说明"))
        precondition(prompt.contains(InterfaceLanguage.format("附件 %d 的圈选说明：",3)+"\n第二页"))
        precondition(!prompt.contains(aURL.path) && !prompt.contains("旧说明") && !prompt.contains("已移除页") && !prompt.contains("不是图片"))
        precondition(!prompt.contains("first-page-scope") && !prompt.contains("second-page-scope"),"Per-page native identity must not enter the user's prompt")
        let ordinary=ClawdCompanionInput(text:"普通输入",selection:"普通选文",files:[a])
        precondition(ordinary.prompt("普通输入")=="> 普通选文\n\n普通输入")
        var imageOnly=ClawdCompanionInput(files:[a]);imageOnly.screenAnnotations=[.init(url:aURL,text:" \n")]
        precondition(imageOnly.hasPayload && imageOnly.prompt("").isEmpty)

        var failed=draft;failed.text="失败时的原草稿"
        var current=ClawdCompanionInput(text:"用户后来输入",files:[a,c])
        current.screenAnnotations=[.init(url:aURL,text:"",observation:currentObservation),.init(url:cURL,text:"新增页说明")]
        store.companionInput=current;store.restoreCompanionDraft(failed)
        let recovered=store.companionInput
        precondition(recovered.files.map(\.id)==[resource.id,a.id,b.id,c.id])
        precondition(recovered.screenAnnotations.filter{$0.id==a.id}.count==1)
        precondition(recovered.validScreenAnnotations.map(\.text)==["","第二页","新增页说明"],"A user's cleared current note must not be restored from the failed turn")
        precondition(recovered.validScreenAnnotations.map(\.observation)==[currentObservation,secondObservation,.null],"Recovery must freeze each image/note/native scope together and retain newer page edits")
        precondition(recovered.text=="失败时的原草稿\n用户后来输入" && recovered.selection=="原选文")
        precondition(recovered.prompt("总要求").contains(InterfaceLanguage.format("附件 %d 的圈选说明：",4)+"\n新增页说明"))

        func wait(_ name:String,_ condition:()->Bool) async throws {
            for _ in 0..<500 { if condition() { return };try await Task.sleep(for:.milliseconds(15)) }
            throw RPCError("Timeout: "+name)
        }
        call.startText();try await wait("connected") { call.phase == .connected }
        // Exercise production preparation/submission, not a separate formatter:
        // attachments and individually edited notes must share one user turn.
        store.companionInput=draft
        call.sendTyped();try await wait("one prompt") { prompts.count==1 && !call.busy }
        let blocks=prompts[0]["prompt"].array
        let text=blocks.filter{$0["type"].string=="text"}.map{$0["text"].string}.joined(separator:"\n")
        precondition(blocks.filter{$0["type"].string=="image"}.count==2)
        precondition(text.contains("已修改说明") && text.contains("第二页") && text.contains("总要求") && text.contains("> 原选文"))
        precondition(!text.contains("旧说明") && !text.contains("已移除页") && !text.contains(aURL.path))
        precondition(store.companionInput.files.isEmpty && store.companionInput.screenAnnotations.isEmpty,"Submitted per-page metadata must not leak into the next input")
        precondition(store.draft=="保留工作草稿")
        let report:[String:Any]=["attachmentOrder":true,"imageAssociationsOnly":true,"editedPageWins":true,"selectionAndInstructionPreserved":true,"imageOnlyPage":true,"restoreKeepsCurrentBlankEdit":true,"restoreRetainsFailedAssociations":true,"perPageObservationRetained":true,"internalMetadataAbsentFromPrompt":true,"singleProductionPrompt":true,"submittedAssociationsConsumed":true,"realModelUsed":false]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("annotation-draft.json"))
        print("PASS: per-image authored notes follow actual attachment order, preserve selection/instructions and blank edits during recovery; production controller submits one image+notes turn and clears associations")
    }
}

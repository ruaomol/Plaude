import AppKit
import PiKit
@testable import Plaude

@MainActor private final class AnnotationMicrophone: DictationSession {
    var onPartial: ((String)->Void)?, onError: ((String)->Void)?, onStatus: ((String)->Void)?
    var onLevel: ((Float)->Void)?, onUtterance: ((String)->Void)?, onSpeechStart: (()->Void)?, onEndpoint: (()->Void)?
    var final = ""
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { final }
    func cancel() {}
}

@main struct ScreenAnnotationChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let folder = URL(fileURLWithPath:"Artifacts/point-taken-integration-20261118")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite = "plaude.annotation." + UUID().uuidString, defaults = UserDefaults(suiteName:suite)!
        let index = folder.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        var prompts = [JSON](), fail = false
        var emitFailure: ((String)->Void)?
        let transport = ClawdSessionTransport(request:{ method,params,_ in
            if method == "session/new" { return .object(["sessionId":.string(suite)]) }
            if method == "_plaude/companion" { return .object([:]) }
            guard method == "session/prompt" else { throw RPCError("Unexpected "+method) }
            prompts.append(.object(params))
            if fail {
                emitFailure?(params["sessionId"]!.string)
                throw RPCError("Owned admitted failure",data:.object(["details":.string("admitted_turn_failed")]))
            }
            return .object(["stopReason":.string("end_turn")])
        },notify:{_,_ in},bridge:{ operation,_,_ in operation == "call_tasks" ? .array([]):.null })
        let store = AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        emitFailure = { session in
            store.client.onUpdate?(session,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string("")]),"_meta":.object(["plaude":.object(["turnFailure":.object(["code":.string("server_error"),"retryable":.bool(true)]),"admissionID":.string("annotation-failure")])])]))
        }
        store.isConnected = true; store.sessionID = "main";store.draft = "保护工作草稿"
        let prefs = InterfacePreferences(defaults:defaults);prefs.clawdSounds = false;prefs.clawdVoice = false;prefs.clawdCallTopics = false
        let mic = AnnotationMicrophone(),voice = VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let call = ClawdCallController(store:store,preferences:prefs,voice:voice)
        defer { call.stop() }
        func wait(_ name:String,_ check:()->Bool) async throws {
            for _ in 0..<500 { if check() { return };try await Task.sleep(for:.milliseconds(15)) }
            throw RPCError("Timeout: "+name)
        }
        var captures = 0, cancellations = 0
        call.startScreenAnnotation = { captures += 1 }
        call.cancelScreenAnnotationCapture = { cancellations += 1 }
        call.startText();try await wait("connected") { call.phase == .connected }
        call.enableVoice();try await wait("microphone") { voice.phase == .listening }
        store.companionInput.text = "保留原草稿"
        let lifetime = call.lifetime
        precondition(call.quoteScreenSelection("外部选文") && call.screenAnnotationReview && !voice.active)
        precondition(call.screenSelectionQuote == "外部选文" && call.typed == "保留原草稿" && prompts.isEmpty)
        call.keepScreenAnnotationDraft();precondition(!call.screenAnnotationReview && call.hasScreenAnnotationDraft)
        try await wait("quote draft resumes microphone") { voice.phase == .listening }
        call.reopenScreenAnnotationDraft();precondition(call.screenAnnotationReview && !voice.active)
        call.keepScreenAnnotationDraft()
        try await wait("microphone before stroke") { voice.phase == .listening }
        mic.onSpeechStart?();mic.onPartial?("这里")
        var externalCaptures = 0
        call.beginScreenAnnotation(startCapture: { externalCaptures += 1 })
        precondition(call.screenAnnotationRecording && externalCaptures == 1 && captures == 0)
        call.beginScreenAnnotation();precondition(captures == 0,"Duplicate page started")
        if let identity = call.screenAnnotationIdentity {
            call.setScreenAnnotationSaving(true,captureID:UUID());precondition(!call.screenAnnotationSaving)
            call.setScreenAnnotationSaving(true,captureID:identity);precondition(call.screenAnnotationSaving)
            call.setScreenAnnotationSaving(false,captureID:identity);precondition(!call.screenAnnotationSaving)
        }
        try await wait("external capture microphone") { voice.phase == .listening }
        mic.onEndpoint?();mic.onUtterance?("这里需要修改。")
        mic.onSpeechStart?();mic.onPartial?("底部按钮");mic.final = "底部按钮靠右。"
        await call.finishScreenAnnotationSpeech()
        precondition(prompts.isEmpty && !voice.active,"Annotation speech escaped before image confirmation")
        let image = Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG0sAAAAASUVORK5CYII=")!
        let page = folder.appendingPathComponent("annotation-page.png");try image.write(to:page)
        let metadata:JSON = .object(["fixture":.string("confirmed-image")])
        try call.acceptScreenAnnotation(page,metadata:metadata)
        precondition(call.screenAnnotationReview && !call.screenAnnotationRecording && prompts.isEmpty)
        precondition(call.medium == .voice && call.lifetime == lifetime && !call.screenShare.sharing)
        precondition(store.companionInput.text == "保留原草稿" && call.annotationText.contains("这里需要修改。") && call.annotationText.contains("底部按钮靠右。"))
        precondition(store.companionInput.files.count == 1 && store.companionInput.validObservation == metadata)
        call.annotationText = "第一处已编辑。"
        let firstEditing = call.annotationEditingID
        call.beginScreenAnnotation();try await wait("second page microphone") { voice.phase == .listening }
        mic.onSpeechStart?();mic.onUtterance?("这是第二页。")
        await call.finishScreenAnnotationSpeech()
        do { try call.acceptScreenAnnotation(folder.appendingPathComponent("missing.png"),metadata:metadata);preconditionFailure("Missing image accepted") }
        catch { precondition(call.screenAnnotationRecording && store.companionInput.files.count == 1,"Failed page lost retry state") }
        let second = folder.appendingPathComponent("annotation-page-2.png");try image.write(to:second)
        try call.acceptScreenAnnotation(second,metadata:metadata)
        precondition(store.companionInput.files.count == 2 && call.annotationText.contains("这是第二页。"))
        call.selectAnnotationPage(page.path);precondition(call.annotationText == "第一处已编辑。" && call.annotationEditingID != firstEditing)
        let secondEditing = call.annotationEditingID
        call.selectAnnotationPage(second.path);call.selectAnnotationPage(page.path)
        precondition(call.annotationEditingID != secondEditing && store.companionInput.text == "保留原草稿")
        call.beginScreenAnnotation();mic.onSpeechStart?();mic.onUtterance?("未确认这处应丢弃。")
        call.cancelScreenAnnotation()
        precondition(call.screenAnnotationReview && !voice.active && call.annotationPages.count == 2 && call.annotationText == "第一处已编辑。")
        precondition(!store.companionInput.prompt(store.companionInput.text).contains("未确认这处应丢弃。"))
        call.removeAnnotationPage(second.path)
        precondition(call.annotationPages.count == 1 && store.companionInput.files.count == 1 && call.annotationText == "第一处已编辑。")
        call.beginScreenAnnotation();try await wait("replacement microphone") { voice.phase == .listening }
        mic.final = "";mic.onSpeechStart?();mic.onUtterance?("这是第二页。")
        await call.finishScreenAnnotationSpeech();try call.acceptScreenAnnotation(second,metadata:metadata)
        call.sendScreenAnnotation();try await wait("one atomic prompt") { prompts.count == 1 && !call.busy }
        let blocks = prompts[0]["prompt"].array
        precondition(blocks.filter{$0["type"].string == "image"}.count == 2)
        precondition(blocks.contains{$0["text"].string.contains("第一处已编辑。") && $0["text"].string.contains("这是第二页。") && $0["text"].string.contains("外部选文")})
        precondition(store.companionInput.files.isEmpty && store.companionInput.screenAnnotations.isEmpty && store.draft == "保护工作草稿" && call.medium == .voice && call.lifetime == lifetime)
        try await wait("can annotate again") { call.canAnnotateScreen }
        call.beginScreenAnnotation();let old = call.screenAnnotationIdentity
        mic.onSpeechStart?();mic.onUtterance?("这页取消。")
        call.cancelScreenAnnotation()
        precondition(call.screenAnnotationIdentity == nil && cancellations>0 && prompts.count == 1 && store.companionInput.text.isEmpty)
        call.beginScreenAnnotation();precondition(old != call.screenAnnotationIdentity)
        await call.finishScreenAnnotationSpeech();try call.acceptScreenAnnotation(page,metadata:metadata)
        call.keepScreenAnnotationDraft();precondition(!call.screenAnnotationReview && store.companionInput.files.count == 1 && prompts.count == 1)
        try await wait("retained draft ready") { call.canAnnotateScreen }
        call.beginScreenAnnotation();await call.finishScreenAnnotationSpeech();try call.acceptScreenAnnotation(second,metadata:metadata)
        fail = true;call.sendScreenAnnotation();try await wait("failed prompt retains its request") { prompts.count == 2 && !call.busy && call.replyFailure != nil }
        precondition(call.replyFailure != nil && store.draft == "保护工作草稿")
        fail = false;call.retryReply();try await wait("retry") { prompts.count == 3 && !call.busy }
        precondition(prompts[2]["prompt"].array.filter{$0["type"].string == "image"}.count == 2)
        try await wait("late page") { call.canAnnotateScreen }
        call.beginScreenAnnotation();await call.finishScreenAnnotationSpeech();call.end()
        do { try call.acceptScreenAnnotation(page,metadata:metadata);preconditionFailure("Late image accepted after hangup") } catch {}
        precondition(store.companionScreenAnnotation == nil)
        let report:[String:Any] = ["heldSpeechUntilImage":true,"finalRecognitionIncluded":true,"multiPageSinglePrompt":true,"originalDraftPreserved":true,"failedCaptureRetry":true,"cancelDiscardsOnlyCurrentPage":true,"retainedDraft":true,"modelFailureRetainsImagesForRetry":true,"retryUsesSameImages":true,"lateHangupRejected":true,"realModelUsed":false,"physicalMicrophoneUsed":false]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("screen-annotation.json"))
        print("PASS: production call/AppStore hold, finalize, review and submit page images + speech together; retry/cancel/lifetime preserve owner and drafts (injected mic/transport)")
    }
}

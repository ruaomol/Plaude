import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@MainActor private final class AnnotationMicrophone:DictationSession {
    var onPartial:((String)->Void)?,onError:((String)->Void)?,onStatus:((String)->Void)?
    var onLevel:((Float)->Void)?,onUtterance:((String)->Void)?,onSpeechStart:(()->Void)?,onEndpoint:(()->Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async->String { "" }
    func cancel() {}
}

/// Native production island controls and editor, with controlled microphone,
/// capture and Pi transport. This never records the user's display/audio.
@main struct IslandAnnotationChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let output=URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "Artifacts/point-taken-integration-20261118")
        try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
        let suite="plaude.island-annotation."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.clawdSounds=false;prefs.clawdCallTopics=false;prefs.motion="reduced"
        var pending:CheckedContinuation<JSON,Error>?,prompts=[JSON](),captures=0
        let transport=ClawdSessionTransport(request:{method,params,_ in
            if method == "session/new" { return .object(["sessionId":.string(suite)]) }
            if method == "_plaude/companion" { return .null }
            guard method == "session/prompt" else { throw RPCError("Unexpected request "+method) }
            prompts.append(.object(params))
            return try await withCheckedThrowingContinuation { pending=$0 }
        },notify:{_,_ in pending?.resume(returning:.object(["stopReason":.string("cancelled")]));pending=nil },bridge:{_,_,_ in .null })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="work";store.draft="工作草稿保持原样"
        let mic=AnnotationMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let call=ClawdCallController(store:store,preferences:prefs,voice:voice),presentation=ClawdCallIslandPresentation()
        let shell=ClawdCallWindow(controller:call,presentation:presentation,frameAutosaveName:suite,observeGlobalClicks:{_ in nil})
        call.startScreenAnnotation={ captures += 1 }
        defer { shell.close() }
        func pause(_ milliseconds:Int=120) async throws { try await Task.sleep(for:.milliseconds(milliseconds)) }
        func wait(_ label:String,_ condition:()->Bool) async throws {
            for _ in 0..<600 { if condition() { return };try await pause(20) }
            throw RPCError("Timeout: "+label+"; phase=\(call.phase), busy=\(call.busy)")
        }
        func chunk(_ text:String) {
            store.client.onUpdate?(suite,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(text)])]))
        }
        func complete() { pending?.resume(returning:.object(["stopReason":.string("end_turn")]));pending=nil }
        func nodes(_ object:Any)->[NSObject] {
            guard let node=object as? NSObject else { return [] }
            let children=(node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren"):node.accessibilityAttributeValue(.children)) as? [Any]
            return [node]+(children ?? []).flatMap(nodes)
        }
        func node(_ id:String)->NSObject? {
            guard let window=shell.window else { return nil }
            return ([window]+(window.childWindows ?? [])).flatMap(nodes).first {
                $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == id
            }
        }
        func press(_ id:String) throws {
            guard let button=node(id),(button as AnyObject).accessibilityPerformPress?() == true else { throw RPCError("Missing/inactive \(id); captures=\(captures), canAnnotate=\(call.canAnnotateScreen), review=\(call.screenAnnotationReview), recording=\(call.screenAnnotationRecording), mode=\(presentation.mode), tray=\(String(describing:presentation.tray))") }
        }
        func flyout()->NSWindow? { shell.window?.childWindows?.first{$0.identifier?.rawValue == "PlaudeClawdSideFlyout" && $0.isVisible} }
        func editor(_ view:NSView)->ComposerTextView? {
            (view as? ComposerTextView) ?? view.subviews.lazy.compactMap(editor).first
        }
        func shot(_ name:String) throws {
            let panels=([shell.window!]+(shell.window!.childWindows ?? [])).filter{$0.isVisible}
            let bounds=panels.reduce(CGRect.null){$0.union($1.frame)},image=NSImage(size:bounds.size)
            image.lockFocus();NSColor.clear.setFill();CGRect(origin:.zero,size:bounds.size).fill()
            for window in panels {
                let view=window.contentView!;view.layoutSubtreeIfNeeded()
                let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:bitmap)
                NSImage(cgImage:bitmap.cgImage!,size:view.bounds.size).draw(in:CGRect(x:window.frame.minX-bounds.minX,y:window.frame.minY-bounds.minY,width:window.frame.width,height:window.frame.height),from:.zero,operation:.sourceOver,fraction:1)
            }
            image.unlockFocus()
            try NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
        }
        let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:280,pixelsHigh:120,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
        NSColor(calibratedRed:0.85,green:0.47,blue:0.34,alpha:1).setFill();CGRect(x:0,y:0,width:280,height:120).fill()
        NSGraphicsContext.restoreGraphicsState()
        let imageURL=output.appendingPathComponent("controlled-annotation.png")
        let imageData=bitmap.representation(using:.png,properties:[:])!
        let images=[imageURL]+(2...4).map{output.appendingPathComponent("controlled-annotation-\($0).png")}
        for url in images { try imageData.write(to:url) }
        let general="调整圈选区域里的布局，保留这个总说明。"
        call.start();shell.show();try await wait("greeting",{pending != nil});chunk("我在。");complete()
        try await wait("ready",{call.canAnnotateScreen && presentation.caption == nil})
        call.typed=general
        let lifetime=call.lifetime,session=call.session,generation=call.screenShare.generation
        presentation.showIsland();presentation.toggle(.sharing);try await wait("side annotation button",{node("clawd.share.annotate") != nil})
        let rail=shell.window!.frame.midY,baseline=prompts.count
        try press("clawd.share.annotate")
        try await wait("first capture status",{
            call.screenAnnotationRecording && node("clawd.annotation.recording") != nil
        })
        precondition(captures == 1 && call.screenAnnotationRecording && prompts.count == baseline)
        precondition(node("clawd.annotation.send") == nil,"Capture shows a submit control before a page is confirmed")
        try call.acceptScreenAnnotation(imageURL,metadata:.null)
        try await wait("side review",{node("clawd.annotation.send") != nil && call.selectedAnnotationID == imageURL.path})
        try await pause(300)
        guard let nativeEditor=flyout()?.contentView.flatMap(editor) else { throw RPCError("Missing native page editor") }
        func editNote(_ text:String) {
            nativeEditor.string=text
            nativeEditor.delegate?.textDidChange?(Notification(name:NSText.didChangeNotification,object:nativeEditor))
        }
        var first="第一处：调整标题的位置。",second="第二处：这张随后删除。"
        let third="第三处：保留原有间距。",fourth="第四处：缩小这处图标。"
        editNote(first)
        precondition(call.annotationText == first && call.typed == general,"Page input replaced the shared instruction")
        func markChinese(_ text:String) {
            nativeEditor.window?.makeFirstResponder(nativeEditor)
            nativeEditor.setSelectedRange(NSRange(location:(nativeEditor.string as NSString).length,length:0))
            nativeEditor.setMarkedText(text,selectedRange:NSRange(location:(text as NSString).length,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
            precondition(nativeEditor.hasMarkedText(),"The production editor did not establish real IME marked text")
        }
        markChinese("中文继续输入");first=nativeEditor.string
        precondition(shell.window!.frame.width == 64 && abs(shell.window!.frame.midY-rail)<0.1,"Review moved the rail")
        precondition(flyout()!.frame.height<=300 && node("clawd.annotation.input") != nil,"Review exceeded its bounded flyout")
        let sendFrame=(node("clawd.annotation.send")!.value(forKey:"accessibilityFrame") as! NSValue).rectValue
        precondition(flyout()!.frame.contains(sendFrame),"Native send button was clipped outside the flyout")
        try shot("island-annotation-side")
        let reviewWidth=flyout()!.frame.width
        try press("clawd.annotation.continue");try await pause()
        precondition(captures == 2 && call.screenAnnotationRecording && call.typed == general && call.annotationPages.count == 1)
        precondition(!nativeEditor.hasMarkedText() && call.annotationPages[0].text == first,"Continuing capture lost or carried the first page's marked Chinese text")
        precondition(presentation.tray == .sharing && flyout()?.contentView.flatMap(editor) === nativeEditor,"Continuing capture replaced the original tray/editor")
        precondition(node("clawd.annotation.recording") != nil && !nativeEditor.isEditable,"Recording retained an editable note or hid real progress")
        try shot("island-annotation-continuing")
        let captureID=call.screenAnnotationIdentity!
        let recordingFrame=flyout()!.frame
        call.setScreenAnnotationSaving(true,captureID:captureID)
        try await wait("saving the second area", { node("clawd.annotation.saving") != nil })
        try await pause()
        precondition(flyout()?.frame == recordingFrame && node("clawd.annotation.send") == nil,
                     "Capture progress moved the shared surface or exposed submit before confirmation")
        try shot("island-annotation-saving")
        try call.acceptScreenAnnotation(images[1],metadata:.null)
        try await wait("second page review",{call.selectedAnnotationID == images[1].path && nativeEditor.isEditable})
        precondition(flyout()?.contentView.flatMap(editor) === nativeEditor && flyout()?.frame.width == reviewWidth,
                     "Second capture rebuilt the native editor or shifted its width")
        editNote(second)
        try press("clawd.annotation.page.2")
        try await wait("selected page preview",{node("clawd.annotation.preview") != nil})
        precondition(call.annotationText == second && flyout()?.contentView.flatMap(editor) === nativeEditor)
        try shot("island-annotation-preview")
        markChinese("切页前的中文");second=nativeEditor.string
        try press("clawd.annotation.page.1");try await wait("first page selected",{call.annotationText == first && nativeEditor.string == first})
        precondition(!nativeEditor.hasMarkedText() && call.annotationPages[1].text == second,"Page switch moved IME composition into the wrong note")
        precondition(node("clawd.annotation.preview") == nil,"Preview followed the editor to another page")
        guard let coordinator=nativeEditor.delegate as? ClawdQuickEditor.Coordinator else { throw RPCError("Missing production editor coordinator") }
        let staleBinding=coordinator.owner.$text,staleSubmit=nativeEditor.submit,oldEditingID=call.annotationEditingID
        try press("clawd.annotation.page.2");try await wait("second note restored",{call.annotationText == second && nativeEditor.string == second})
        try press("clawd.annotation.page.1");try await wait("first note restored",{call.annotationText == first && nativeEditor.string == first && call.annotationEditingID != oldEditingID})
        staleBinding.wrappedValue="过期页面编辑不能覆盖重新选中的第一处";staleSubmit?()
        precondition(call.annotationText == first && call.typed == general && prompts.count == baseline,"A→B→A accepted a retired editing identity")
        precondition(flyout()?.contentView.flatMap(editor) === nativeEditor,"Page selection rebuilt the native editor")
        try press("clawd.annotation.general");try await wait("shared instruction",{call.annotationText == general && nativeEditor.string == general && call.selectedAnnotationID == nil})
        try press("clawd.annotation.page.2");try await wait("delete target selected",{call.selectedAnnotationID == images[1].path && nativeEditor.string == second})
        try press("clawd.annotation.remove");try await wait("page removed",{call.annotationPages.count == 1})
        precondition(call.annotationFiles.allSatisfy{$0.url != images[1]} && call.annotationPages[0].text == first && call.typed == general)
        try press("clawd.annotation.keep");try await pause()
        precondition(!call.screenAnnotationReview && call.typed == general && !call.annotationPages.isEmpty && prompts.count == baseline,"Keeping a draft sent or removed its payload")
        try await wait("kept draft thumbnail entry",{node("clawd.share.annotation-draft") != nil})
        try shot("island-annotation-kept")
        try press("clawd.share.annotation-draft")
        try await wait("review the saved images",{call.screenAnnotationReview && node("clawd.annotation.continue") != nil})
        precondition(captures == 2 && call.annotationText == first,"Reopening the draft started a capture or dropped its note")
        presentation.dismiss()
        try await wait("dismissed review resumes the call",{ !call.screenAnnotationReview && voice.active })
        precondition(call.annotationPages.count == 1 && call.typed == general && prompts.count == baseline)
        presentation.open(.sharing,requestingKey:false)
        try await wait("review entry after dismiss",{ node("clawd.share.annotation-draft") != nil })
        try press("clawd.share.annotation-draft")
        try await wait("review after dismiss",{call.screenAnnotationReview && node("clawd.annotation.continue") != nil})
        try press("clawd.annotation.continue")
        try call.acceptScreenAnnotation(images[2],metadata:.null)
        call.annotationText=third
        staleBinding.wrappedValue="过期捕获也不能覆盖新页面"
        staleSubmit?()
        precondition(call.annotationText == third && call.typed == general && call.screenAnnotationReview && prompts.count == baseline,"A retired capture wrote or sent the next review")
        try await wait("return action",{node("clawd.island.return") != nil})
        try press("clawd.island.return")
        try await wait("full call listening",{presentation.mode == .conversation && !call.screenAnnotationReview && voice.active})
        precondition(call.typed == general && call.annotationPages.count == 2 && prompts.count == baseline,"Returning to the full call lost or sent the review draft")
        presentation.showIsland();presentation.toggle(.sharing)
        try await wait("next capture action",{call.canAnnotateScreen && node("clawd.share.annotation-draft") != nil})
        try await pause(400)
        try press("clawd.share.annotation-draft")
        try await wait("reopened retained draft",{call.screenAnnotationReview && node("clawd.annotation.continue") != nil})
        try press("clawd.annotation.continue");try call.acceptScreenAnnotation(images[3],metadata:.null)
        call.annotationText=fourth
        let screen=ClawdCallIslandScreen.current.first!,point=CGPoint(x:screen.visibleFrame.midX,y:screen.visibleFrame.maxY-2)
        presentation.beginDrag?(CGPoint(x:shell.window!.frame.midX,y:shell.window!.frame.midY))
        presentation.updateDrag?(point);presentation.endDrag?(point)
        presentation.open(.sharing,requestingKey:true)
        try await wait("top review entry",{presentation.edge == .top && (node("clawd.annotation.send") != nil || node("clawd.share.annotation-draft") != nil)})
        if !call.screenAnnotationReview { try press("clawd.share.annotation-draft") }
        try await wait("top review",{node("clawd.annotation.send") != nil})
        try await pause(300);try shot("island-annotation-top")
        precondition(call.typed == general && call.annotationPages.map(\.text) == [first,third,fourth] && call.session == session && call.lifetime == lifetime && call.screenShare.generation == generation)
        try press("clawd.annotation.send");try await wait("actual one send",{pending != nil && prompts.count == baseline+1})
        let serialized=prompts.last!.pretty
        precondition(serialized.contains("image/png") && serialized.contains(general) && [first,third,fourth].allSatisfy({serialized.contains($0)}) && !serialized.contains(second),"Native send lost image notes, their order, or the independent shared instruction")
        chunk("好。");complete();try await wait("reply finished",{call.canAnnotateScreen})
        presentation.dismiss();presentation.setHovered(false);try await pause(300)
        try await wait("microphone ready for caption",{voice.active && !call.replying})
        mic.onSpeechStart?();mic.onLevel?(0.04)
        let long=String(repeating:"这里是一段实时口述，横向灵动岛应显示三行并保留最新尾部。",count:5)
        mic.onPartial?(long);try await wait("three-line top caption",{presentation.caption?.text == long && presentation.measuredCaptionHeight>28})
        try await pause(300)
        precondition(presentation.measuredCaptionHeight<=ClawdCallIslandLayout.maximumCaptionHeight)
        let target=ClawdCallIslandLayout.frame(screen:screen.visibleFrame,expanded:presentation.expanded,tray:nil,caption:true,captionHeight:presentation.measuredCaptionHeight)
        precondition(abs(shell.window!.frame.height-target.height)<0.1,"Caption measurement did not reach the native frame owner")
        try shot("island-caption-top-three-lines")
        call.end();shell.synchronizePresentation()
        precondition(flyout() == nil && !voice.active && store.sessionID == "work" && store.draft == "工作草稿保持原样")
        let report:[String:Any]=["passed":true,"sameDraftAcrossEdges":true,"railStable":true,"nativeEditor":true,"sameEditorAcrossPagesAndCaptures":true,"markedChineseCommittedBeforeContinueAndPageSwitch":true,"pageNotesIndependentOfGeneralInstruction":true,"pageDeletionPreservesOrder":true,"staleAtoBtoAEditingRejected":true,"staleEditorRejected":true,"fullCallReturnRestoresListening":true,"keepDoesNotSend":true,"oneSendWithImageAndText":true,"threeLineTopCaption":true,"captionHeight":presentation.measuredCaptionHeight,"captureAndSavingKeepSameGeometry":true,"previewRetainsEditorAndClosesOnSelection":true,"reopenDoesNotCapture":true,"dismissResumesListeningAndKeepsDraft":true,"physicalMicrophoneUsed":false,"userScreenCaptured":false,"realModelCalled":false]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("island-annotation-checks.json"))
        print("PASS: bounded side/top annotation review, native draft/editor, keep/continue/send, same lifetime and three-line live top caption")
    }
}

import AppKit
import PiKit
@testable import Plaude

/// Drive the actual controller and same mounted native editor through a whole
/// conversation. No model request or physical microphone is used.
@main struct ConversationUIChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.conversation-ui."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let folder=PiRuntime.workspace.appendingPathComponent(".clawd-conversation-fixture-"+UUID().uuidString)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            var pending:CheckedContinuation<JSON,Error>?,allocating:CheckedContinuation<JSON,Error>?,prompts=0,cancels=0,sessions=0
            let runtime=ClawdSessionTransport(request: { method,_,_ in
                if method == "session/new" { sessions += 1;return try await withCheckedThrowingContinuation { allocating=$0 } }
                prompts += 1;return try await withCheckedThrowingContinuation { pending=$0 }
            },notify:{ method,_ in precondition(method == "session/cancel");cancels += 1 },bridge:{ _,_,_ in .null })
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"),companionTransport:runtime)
            store.isConnected=true;store.draft="Main draft remains"
            let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdDetached=true;prefs.motion="reduced";prefs.clawdSounds=false
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults)
            try! await Task.sleep(for:.milliseconds(200))
            let pet=app.windows.first { $0.identifier?.rawValue == "PlaudeDesktopClawd" }!.contentView as! ClawdDesktopHitView
            pet.onClick?(true);try! await Task.sleep(for:.milliseconds(80))
            precondition(!controller.surfaceModel.interaction.isComposer,"Touching an idle pet opened input")
            pet.onDoubleClick?();try! await Task.sleep(for:.milliseconds(100))
            let bubble=app.windows.first { $0.identifier?.rawValue == "PlaudeClawdBubble" } as! ClawdBubbleWindow
            @MainActor func editor(_ root:NSView)->ComposerTextView? {
                if let result=root as? ComposerTextView { return result }
                return root.subviews.lazy.compactMap { editor($0) }.first
            }
            @MainActor func find<T:NSView>(_ type:T.Type,in root:NSView)->T? {
                if let result=root as? T { return result }
                return root.subviews.lazy.compactMap { find(type,in:$0) }.first
            }
            @MainActor func replyView(_ root:NSView,reading:Bool)->ClawdReplyTextView? {
                if let view=root as? ClawdReplyTextView,(view.navigation != nil) == reading { return view }
                return root.subviews.lazy.compactMap { replyView($0,reading:reading) }.first
            }
            @MainActor func doubleClick(_ view:NSView) {
                let event=NSEvent.mouseEvent(with:.leftMouseDown,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:bubble.windowNumber,context:nil,eventNumber:0,clickCount:2,pressure:1)!
                view.mouseDown(with:event)
            }
            let mountDeadline=ProcessInfo.processInfo.systemUptime+2
            while editor(bubble.contentView!) == nil,ProcessInfo.processInfo.systemUptime<mountDeadline { try! await Task.sleep(for:.milliseconds(20)) }
            guard let original=editor(bubble.contentView!) else {
                @MainActor func dump(_ view:NSView,_ indent:String="") {
                    FileHandle.standardError.write(Data((indent+NSStringFromClass(type(of:view))+" \(view.frame)\n").utf8))
                    view.subviews.forEach { dump($0,indent+"  ") }
                }
                FileHandle.standardError.write(Data("missing editor: composing=\(bubble.isComposing), visible=\(bubble.isVisible), reading=\(bubble.model.readingReply), frame=\(bubble.frame)\n".utf8))
                dump(bubble.contentView!);exit(1)
            }
            controller.quickDraft="First pet message";controller.submitQuickChat()
            while allocating == nil { await Task.yield() }
            try! await Task.sleep(for:.milliseconds(120))
            precondition(controller.quickDraft.isEmpty && editor(bubble.contentView!) === original && bubble.model.awaitingReply && !bubble.hasShadow && bubble.frame.size==bubble.model.metrics.thinkingSize,"Waiting: draft=\(controller.quickDraft), same=\(editor(bubble.contentView!) === original), awaiting=\(bubble.model.awaitingReply), shadow=\(bubble.hasShadow), size=\(bubble.frame.size), target=\(bubble.model.metrics.thinkingSize), reduced=\(bubble.model.reduced)")
            let waitingView=bubble.contentView!
            waitingView.layoutSubtreeIfNeeded();waitingView.displayIfNeeded()
            let waitingBitmap=waitingView.bitmapImageRepForCachingDisplay(in:waitingView.bounds)!
            waitingView.cacheDisplay(in:waitingView.bounds,to:waitingBitmap)
            try! waitingBitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/waiting-after-fix.png"))
            controller.quickDraft="Typed while session is allocating"
            allocating!.resume(returning:.object(["sessionId":.string("dialogue")]));allocating=nil
            while controller.quickSubmitting || pending == nil { await Task.yield() }
            try! await Task.sleep(for:.milliseconds(150))
            precondition(bubble.isComposing && bubble.acceptsDialogueReplies && controller.quickTarget == "dialogue" && controller.quickDraft == "Typed while session is allocating")
            precondition(editor(bubble.contentView!) === original,"Submitting remounted the input field")
            @MainActor func chunk(_ text:String) {
                store.client.onUpdate?("dialogue",.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(text)])]))
            }
            chunk("这是一段在同一个气泡内显示的回复。");try! await Task.sleep(for:.milliseconds(240))
            precondition(bubble.model.content?.kind == .reply && editor(bubble.contentView!) === original && controller.canStopQuickReply && !controller.canSubmit)
            let firstArrival=bubble.model.replyArrivalRevision
            precondition(firstArrival==1,"First real reply did not produce exactly one arrival")
            original.inputContext?.discardMarkedText();original.unmarkText()
            original.insertText("next draft",replacementRange:NSRange(location:0,length:(original.string as NSString).length))
            controller.showQuickChat();controller.showQuickChat();pet.onClick?(true);pet.onClick?(false)
            try! await Task.sleep(for:.milliseconds(120))
            precondition(bubble.isComposing && editor(bubble.contentView!) === original && controller.quickDraft == "next draft" && prompts == 1,"Repeated body/chat command toggled or replaced input")
            precondition(original.string == controller.quickDraft,"Native input and draft differ before reading: \(original.string)")
            original.setSelectedRange(NSRange(location:2,length:3))
            doubleClick(replyView(bubble.contentView!,reading:false)!)
            try! await Task.sleep(for:.milliseconds(120))
            let reader=replyView(bubble.contentView!,reading:true)!
            precondition(bubble.model.readingReply && !original.isEditable && editor(bubble.contentView!) === original && controller.quickDraft == "next draft","reading=\(bubble.model.readingReply), editable=\(original.isEditable), sameEditor=\(editor(bubble.contentView!) === original), draft=\(controller.quickDraft)")
            let before=reader.string
            let readBitmap=bubble.contentView!.bitmapImageRepForCachingDisplay(in:bubble.contentView!.bounds)!
            bubble.contentView!.cacheDisplay(in:bubble.contentView!.bounds,to:readBitmap)
            try! readBitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/conversation-reading.png"))
            chunk("阅读时可以继续接收回复。");try! await Task.sleep(for:.milliseconds(120))
            precondition(reader.string.hasPrefix(before) && bubble.model.readingReply)
            doubleClick(reader);try! await Task.sleep(for:.milliseconds(120))
            precondition(!bubble.model.readingReply && original.isEditable && original.selectedRange() == NSRange(location:2,length:3) && controller.quickDraft == "next draft","Reading return lost input draft or selection")
            original.setMarkedText("jixu",selectedRange:NSRange(location:4,length:0),replacementRange:NSRange(location:NSNotFound,length:0))
            controller.toggleReplyReading()
            precondition(!bubble.model.readingReply && original.hasMarkedText(),"Reading interrupted marked Chinese input")
            chunk("在你输入时仍可流式更新。");try! await Task.sleep(for:.milliseconds(180))
            precondition(bubble.model.replyArrivalRevision==firstArrival,"Streaming, reading or focus changes replayed reply arrival")
            precondition(editor(bubble.contentView!) === original && original.hasMarkedText(),"Reply updates destroyed Chinese IME: same=\(editor(bubble.contentView!) === original), marked=\(original.hasMarkedText()), editable=\(original.isEditable), reading=\(bubble.model.readingReply)")
            original.unmarkText()
            let composedDraft=controller.quickDraft
            controller.stopQuickReply();try! await Task.sleep(for:.milliseconds(100))
            precondition(cancels == 1 && bubble.isComposing && editor(bubble.contentView!) === original && bubble.model.content?.kind == .reply,"Stopping discarded the answer or remounted the editor")
            pending!.resume(returning:.object(["stopReason":.string("cancelled")]));pending=nil
            while store.companionConversations().first(where: { $0.id == "dialogue" })!.running { await Task.yield() }
            try! await Task.sleep(for:.milliseconds(120))
            precondition(controller.canSubmit && !controller.canStopQuickReply && controller.quickDraft == composedDraft)
            controller.toggleReplyReading();try! await Task.sleep(for:.milliseconds(100))
            let stoppedArrow=find(ClawdReplyArrowButton.self,in:bubble.contentView!)!
            precondition(stoppedArrow.allowsSingle && stoppedArrow.accessibilityLabel() == InterfaceLanguage.text("返回输入"),"Stopped final page did not offer the up-arrow return")
            stoppedArrow.activate();try! await Task.sleep(for:.milliseconds(100))
            precondition(!bubble.model.readingReply && original.isEditable && controller.quickDraft == composedDraft)
            controller.submitQuickChat();while controller.quickSubmitting || pending == nil { await Task.yield() }
            let artifact=folder.appendingPathComponent("reply.txt")
            try! "Delivered from the pet".write(to:artifact,atomically:true,encoding:.utf8)
            let secondArtifact=folder.appendingPathComponent("交付说明.md")
            try! "# Notes\nA real second file".write(to:secondArtifact,atomically:true,encoding:.utf8)
            let longReply="第二轮回答。[交付]("+artifact.path+") [说明]("+secondArtifact.absoluteString+")\n"+(0..<6000).map { "第\($0)行，完整保留回复内容和本来的顺序。\n" }.joined()
            chunk(longReply);pending!.resume(returning:.object(["stopReason":.string("end_turn")]));pending=nil
            while store.companionConversations().first(where: { $0.id == "dialogue" })!.running { await Task.yield() }
            try! await Task.sleep(for:.milliseconds(400))
            precondition(prompts == 2 && sessions == 1 && bubble.isComposing && editor(bubble.contentView!) === original)
            precondition(bubble.model.replyArrivalRevision==firstArrival+1,"A new turn did not get its own single arrival")
            precondition(store.sessionID == nil && store.draft == "Main draft remains" && bubble.frame.height <= bubble.model.metrics.composerMaxHeight)
            precondition(bubble.model.content?.deliverables.first?.url == artifact,"Inline conversation lost delivery preview")
            bubble.model.openDelivery?(bubble.model.content!.deliverables)
            try! await Task.sleep(for:.milliseconds(100))
            precondition(bubble.model.interaction == .artifact && bubble.model.artifacts.count == 2)
            bubble.model.artifactIndex=1;try! await Task.sleep(for:.milliseconds(60))
            precondition(bubble.model.artifacts[bubble.model.artifactIndex].url == secondArtifact)
            bubble.dismissInteraction();try! await Task.sleep(for:.milliseconds(100))
            print("PREVIEW RETURN composing=\(bubble.isComposing) interaction=\(bubble.model.interaction) target=\(controller.quickTarget) sameEditor=\(editor(bubble.contentView!) === original)");fflush(stdout)
            precondition(bubble.isComposing && controller.quickTarget == "dialogue" && editor(bubble.contentView!) === original,"Preview did not retain its conversation/editor")
            let continuedEditor=editor(bubble.contentView!)!
            let continuedReader=replyView(bubble.contentView!,reading:true)!
            controller.quickDraft="Draft retained while reading"
            controller.toggleReplyReading();try! await Task.sleep(for:.milliseconds(120))
            let delivered=bubble.model.content!.deliverables
            precondition(ClawdReplyText.display("路径 "+artifact.path,files:delivered)=="路径 reply.txt","Literal path: \(ClawdReplyText.display("路径 "+artifact.path,files:delivered)); files \(delivered.map(\.id))")
            let displayReply=ClawdReplyText.display(longReply,files:delivered)
            precondition(displayReply.hasPrefix(continuedReader.string) && !continuedReader.string.contains("/Users/") && !continuedReader.string.contains("](") && continuedReader.string.count<512 && bubble.model.readingReply && editor(bubble.contentView!) === continuedEditor && bubble.frame.height <= bubble.model.metrics.maxHeight,"Reading exposed a raw file path or lost lazy pagination")
            let pagedBitmap=bubble.contentView!.bitmapImageRepForCachingDisplay(in:bubble.contentView!.bounds)!
            bubble.contentView!.cacheDisplay(in:bubble.contentView!.bounds,to:pagedBitmap)
            try! pagedBitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/polish-paged-reply.png"))
            let arrow=find(ClawdReplyArrowButton.self,in:bubble.contentView!)!
            let firstPage=continuedReader.string
            arrow.single?();try! await Task.sleep(for:.milliseconds(100))
            let nextPage=continuedReader.string
            precondition(nextPage != firstPage && bubble.model.replyHasPages,"Next-page arrow did not advance")
            precondition(bubble.model.replyArrivalRevision==firstArrival+1,"Reading pagination replayed reply arrival")
            bubble.model.openDelivery?(bubble.model.content!.deliverables)
            try! await Task.sleep(for:.milliseconds(100))
            precondition(bubble.model.interaction == .artifact && bubble.model.artifacts.first?.url == artifact)
            bubble.dismissInteraction();try! await Task.sleep(for:.milliseconds(100))
            precondition(bubble.model.readingReply && continuedReader.string == nextPage && editor(bubble.contentView!) === original,"Opening a delivery reset the reader page or editor")
            bubble.cancelOperation(nil);try! await Task.sleep(for:.milliseconds(100))
            precondition(!bubble.model.readingReply && controller.quickDraft == "Draft retained while reading")
            controller.toggleReplyReading();try! await Task.sleep(for:.milliseconds(100))
            precondition(continuedReader.string == nextPage,"Reading layout lost its page position")
            doubleClick(arrow);try! await Task.sleep(for:.milliseconds(100))
            precondition(!bubble.model.readingReply && bubble.isComposing && continuedEditor.isEditable && controller.quickDraft == "Draft retained while reading","Double-clicking the page arrow did not return immediately to input")
            prefs.motion="system";try! await Task.sleep(for:.milliseconds(150))
            controller.toggleReplyReading();try! await Task.sleep(for:.milliseconds(60))
            controller.toggleReplyReading();try! await Task.sleep(for:.milliseconds(260))
            precondition(!bubble.model.readingReply && editor(bubble.contentView!) === continuedEditor && controller.quickDraft == "Draft retained while reading" && bubble.frame.height<=bubble.model.metrics.composerMaxHeight,"Rapid animated reading/input switch lost its editor or draft")
            let bitmap=bubble.contentView!.bitmapImageRepForCachingDisplay(in:bubble.contentView!.bounds)!
            bubble.contentView!.cacheDisplay(in:bubble.contentView!.bounds,to:bitmap)
            try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/unified-conversation.png"))
            controller.stop();defaults.removePersistentDomain(forName:suite);try! FileManager.default.removeItem(at:folder)
            print("PASS: single-click touch, double-click conversation (no main-window activation); compact first-response thought, native lazy page arrows and immediate return, 6000-line source retained, paths normalized into named file cards, scoped preview retains pages and editor, draft/selection/IME preserved; same mounted editor across send/stream/stop/follow-up; one session, one send/stop control, one bounded bubble")
            app.terminate(nil)
        }
        app.run()
    }
}
private extension ClawdSurfaceInteraction { var isComposer:Bool { self == .composer } }

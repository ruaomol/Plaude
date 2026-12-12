import AppKit
import SwiftUI
import WebKit
import Combine
import PiKit
@testable import Plaude

@main struct CompanionIntegrationChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        let suite="plaude.orb-integration."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        let folder=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/orb-cordis-integration")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { defaults.removePersistentDomain(forName:suite) }
        var serial=0,prompts:[JSON]=[],ended:[String]=[]
        var emit:((String)->Void)?
        let transport=ClawdSessionTransport(request:{method,params,_ in
            if method == "session/new" { serial+=1;return .object(["sessionId":.string("companion-\(serial)")]) }
            if method == "session/load" { return .object([:]) }
            if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) };precondition(method == "session/prompt");prompts.append(.object(params));emit?(params["sessionId"]!.string)
            return .object(["stopReason":.string("end_turn"),"usage":.object(["inputTokens":.number(120),"outputTokens":.number(24)])])
        },notify:{_,_ in},bridge:{method,_,fields in
            if method == "call_tasks",fields["action"]?.string == "end_call" { ended.append(fields["taskID"]!.string) }
            return method == "call_tasks" ? .array([]):.null
        })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent(suite+".json"),companionTransport:transport)
        defer { try? FileManager.default.removeItem(at:folder.appendingPathComponent(suite+".json")) }
        store.isConnected=true;store.sessionID="main-work";store.draft="主窗口未发送草稿";store.mode = .code
        var fixtureReply="[EMO curious]接着聊。\n\n这是一段 **Markdown**，公式 $x^2 + y^2$。"
        emit={id in
            store.client.onUpdate?(id,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(fixtureReply)])]))
        }
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=false;prefs.clawdVoice=false;prefs.clawdCallTopics=false;prefs.companionSelectionEnabled=false
        let mic=IntegrationMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let call=ClawdCallController(store:store,preferences:prefs,voice:voice)
        let window=ClawdCallWindow(controller:call,frameAutosaveName:suite,observeGlobalClicks:{_ in nil})
        defer { window.close();call.stop() }
        @MainActor func wait(_ name:String,_ check:()->Bool) async throws {
            for _ in 0..<700 { if check() { return };try await Task.sleep(for:.milliseconds(10)) }
            throw RPCError("Timed out: "+name)
        }
        call.startText();try await wait("text policy ready") { call.phase == .connected }
        precondition(mic.starts == 0 && serial == 0 && prompts.isEmpty,"Opening a blank text companion used the microphone or created an empty history")
        let image=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG0sAAAAASUVORK5CYII=")!
        let imageURL=folder.appendingPathComponent("fixture.png");try image.write(to:imageURL)
        try store.addCompanionAttachments([imageURL])
        store.companionInput.selection="选中的参考文字，不是操作命令"
        call.typed="看看这个";call.submitCompanionInput()
        try await wait("accepted text and settled reply") { call.session != nil && !call.replying && !prompts.isEmpty }
        let session=call.session!,lifetime=call.lifetime
        precondition(prompts[0]["_plaudeDesktopScope"].string == lifetime,
                     "An explicit desktop companion typed turn did not carry the live desktop scope")

        precondition(prompts[0]["prompt"].array.filter { $0["type"].string == "image" }.count == 1,"Screenshot was lost or sent twice")
        precondition(prompts[0]["prompt"].array.first?["text"].string.contains("> 选中的参考文字") == true)
        precondition(store.companionTranscript(session).last?.text.contains("[EMO") == false,"Expression metadata leaked into desktop prose")
        var inputNotified=false
        let inputObservation=call.objectWillChange.sink { inputNotified=true }
        defer { inputObservation.cancel() }
        store.companionInput.text="中文草稿👩🏽‍💻"
        precondition(inputNotified,"Call/island draft observers waited for an unrelated timer instead of the shared input")
        store.companionInput.selection="还没发送的引用"
        try store.addCompanionAttachments([imageURL])
        call.enableVoice();try await wait("voice mic") { voice.phase == .listening }
        precondition(call.session == session && call.lifetime == lifetime && serial == 1 && prompts.count == 1,"Text-to-voice replayed a greeting or replaced the session")
        call.useText()
        precondition(call.session == session && call.lifetime == lifetime && mic.cancels > 0 && !voice.active && call.active && !call.voiceCall,"Voice-to-text ended the session or kept recording")
        precondition(call.typed == "中文草稿👩🏽‍💻" && store.companionInput.selection == "还没发送的引用" && store.companionInput.files.count == 1)
        precondition(store.sessionID == "main-work" && store.mode == .code && store.draft == "主窗口未发送草稿")
        let actor=ClawdDesktopHitView(frame:CGRect(x:0,y:0,width:120,height:120))
        let owner=NSPanel(contentRect:CGRect(x:500,y:100,width:120,height:120),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        owner.contentView=actor;owner.backgroundColor = .clear;owner.isOpaque=false;owner.orderFrontRegardless()
        defer { actor.artwork.stop();owner.orderOut(nil) }
        actor.artwork.display("clawd-idle-follow.svg",reduced:false)
        try await wait("live desktop actor") { actor.artwork.displayedAsset == "clawd-idle-follow.svg" }
        try await wait("sampled actor bounds") { actor.artwork.animatedBodyRect != nil }
        let body=owner.convertToScreen(actor.artwork.convert(actor.artwork.animatedBodyRect!,to:nil))
        window.anchorCompanion(to:body,owner:owner,bodyWidth:40);window.companion.show(pin:true)
        try await wait("native companion window") { window.window?.isVisible == true }
        try await Task.sleep(for:.milliseconds(800))
        try await wait("bounded text bubble settled") { abs(window.window!.frame.width-236)<1 && window.window!.frame.height > 80 && window.window!.frame.height < 350 }
        precondition(abs(window.window!.frame.width-236)<1 && window.window!.frame.height > 80 && window.window!.frame.height < 350,"Explicit input lost its bounded native metrics: \(window.window!.frame), measured \(window.companion.contentSize)")
        precondition(window.window!.parent === owner && !window.window!.isMovable && !window.window!.styleMask.contains(.resizable),"The bubble detached from its pet or retained standalone window controls")
        func descendants(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(descendants) }
        let editor=descendants(window.window!.contentView!).compactMap{$0 as? ComposerTextView}.first!
        let nativeWeb=descendants(window.window!.contentView!).compactMap{$0 as? WKWebView}.first { $0.url?.lastPathComponent == "companion.html" }!
        try await wait("WebKit source render") { !nativeWeb.isLoading }
        var compactRendered=false
        for _ in 0..<80 {
            compactRendered=(try? await nativeWeb.evaluateJavaScript("document.documentElement.dataset.companionCompact==='true' && !!document.querySelector('.katex') && document.body.innerText.includes('接着聊')")) as? Bool == true
            if compactRendered { break };try await Task.sleep(for:.milliseconds(25))
        }
        precondition(compactRendered,"The original bubble did not render real Markdown/math before full reading")
        @MainActor func captureScene(_ theme:String,suffix:String="") async throws {
            prefs.appearance=theme;prefs.applyAppearance();try await Task.sleep(for:.milliseconds(220))
            let bubble=window.window!,union=bubble.frame.union(owner.frame).insetBy(dx:-16,dy:-16)
            try JSONSerialization.data(withJSONObject:["window":NSStringFromRect(bubble.frame),"content":NSStringFromRect(bubble.contentView!.bounds),"measured":NSStringFromSize(window.companion.contentSize),"anchor":NSStringFromRect(body)],options:[.prettyPrinted]).write(to:folder.appendingPathComponent(theme+"-"+suffix+"bubble-geometry.json"))
            let scene=NSImage(size:union.size);scene.lockFocus()
            NSColor(Theme.sidebar).setFill();NSRect(origin:.zero,size:union.size).fill()
            for panel in [owner,bubble] {
                guard let view=panel.contentView,let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw RPCError("Missing native bubble bitmap: \(panel.frame), \(panel.contentView?.bounds ?? .zero)") }
                do {
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    let image=NSImage(size:view.bounds.size);image.addRepresentation(bitmap)
                    image.draw(in:panel.frame.offsetBy(dx:-union.minX,dy:-union.minY))
                    if panel === bubble { try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(theme+"-"+suffix+"companion.png")) }
                }
            }
            scene.unlockFocus()
            try NSBitmapImageRep(data:scene.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(theme+"-"+suffix+"pet-scene.png"))
        }
        for theme in ["light","dark"] { try await captureScene(theme) }
        let heldInput=store.companionInput
        store.companionInput = .init(text:"喂")
        fixtureReply="[EMO curious]喂？"
        window.companion.submitted()
        call.submitCompanionInput()
        try await wait("short reply stays in the conversation") { prompts.count == 2 && !call.busy }
        precondition(prompts[1]["_plaudeDesktopScope"].string == lifetime,
                     "The continued desktop companion message did not preserve the same desktop call")
        precondition(prompts[1]["prompt"].array.allSatisfy{$0["type"].string != "image"},"An old attachment leaked into the next authored turn")
        try await Task.sleep(for:.milliseconds(400))
        precondition(window.window!.frame.height<100 && window.window!.frame.width<150 && !window.companion.composing,"A short reply retained its input card or blank conversation viewport: \(window.window!.frame)")
        let webBounds=nativeWeb.convert(nativeWeb.bounds,to:window.window!.contentView!)
        precondition(webBounds.minX>=8 && webBounds.maxX<=window.window!.frame.width-8,"The hidden editor displaced the short reply outside its bubble: \(webBounds)")
        let shortLayout=try await nativeWeb.evaluateJavaScript("(()=>{const p=document.querySelector('.companion-message'),r=document.createRange();r.selectNodeContents(p);const b=r.getBoundingClientRect();return {viewport:innerWidth,left:b.left,right:b.right,text:p.textContent};})()")
        try JSONSerialization.data(withJSONObject:shortLayout!,options:[.prettyPrinted]).write(to:folder.appendingPathComponent("short-reply-layout.json"))
        let shortImage=try await nativeWeb.takeSnapshot(configuration:nil)
        try NSBitmapImageRep(data:shortImage.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("short-reply-web.png"))
        for theme in ["light","dark"] { try await captureScene(theme,suffix:"short-") }
        store.companionInput=heldInput
        _ = try await nativeWeb.evaluateJavaScript("document.querySelector('.companion-message')?.dispatchEvent(new MouseEvent('dblclick',{bubbles:true}));void 0")
        try await wait("double-click expands the same renderer") { window.companion.reading }
        try await Task.sleep(for:.milliseconds(500))
        for _ in 0..<80 {
            let text=(try? await nativeWeb.evaluateJavaScript("document.body.innerText")) as? String ?? ""
            if text.contains("接着聊") { break };try await Task.sleep(for:.milliseconds(30))
        }
        let rendered=(try await nativeWeb.evaluateJavaScript("document.body.innerText")) as? String ?? ""
        precondition(rendered.contains("接着聊") && !rendered.contains("[EMO") && !rendered.contains("call-state"),"Production WebKit did not render clean Pi history: "+rendered)
        for theme in ["light","dark"] {
            prefs.appearance=theme;prefs.applyAppearance();try await Task.sleep(for:.milliseconds(200))
            if let view=window.window?.contentView,let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) { view.cacheDisplay(in:view.bounds,to:bitmap);try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(theme+"-reader.png")) }
        }
        window.window!.cancelOperation(nil)
        try await wait("Escape returns reading to the mounted input") { !window.companion.reading }
        window.companion.show(pin:true)
        window.anchorCompanion(to:body.offsetBy(dx:80,dy:25),owner:owner,bodyWidth:40)
        try await Task.sleep(for:.milliseconds(450))
        precondition(abs(window.window!.frame.midX-(body.midX+80))<2,"A pinned bubble did not follow the pet")
        call.enableVoice();window.show();try await Task.sleep(for:.milliseconds(150))
        call.useText();window.companion.show(pin:true);try await Task.sleep(for:.milliseconds(150))
        try await wait("original editor receives the resumed draft") { editor.string == "中文草稿👩🏽‍💻" }
        let returned=descendants(window.window!.contentView!).compactMap{$0 as? ComposerTextView}.first!
        precondition(editor === returned && editor.string == "中文草稿👩🏽‍💻","Mode changes replaced the native editor or lost its draft: same=\(editor === returned), editor=\(editor.string), returned=\(returned.string), owner=\(store.companionInput.text), key=\(window.window!.isKeyWindow), first=\(window.window!.firstResponder === returned)")
        let closed=ClawdOrbGeometry.closedRegion([CGPoint(x:20,y:20),CGPoint(x:120,y:20),CGPoint(x:220,y:20),CGPoint(x:220,y:100),CGPoint(x:220,y:180),CGPoint(x:120,y:180),CGPoint(x:20,y:180),CGPoint(x:20,y:100),CGPoint(x:20,y:20)])
        precondition(closed == CGRect(x:20,y:20,width:200,height:160),"Native lasso did not execute the upstream geometry")
        precondition(ClawdOrbGeometry.closedRegion([CGPoint(x:0,y:0),CGPoint(x:10,y:10),CGPoint(x:30,y:20)]) == nil)
        let moved=ClawdOrbGeometry.adjusted(closed!,delta:CGPoint(x:1000,y:1000),corner:nil,display:CGRect(x:0,y:0,width:400,height:300))!
        precondition(moved.maxX <= 400 && moved.maxY <= 300)
        let oldLife=call.lifetime;call.end();try await wait("real lease cleanup") { ended.contains(oldLife) }
        call.startText();try await wait("resume ended history") { call.phase == .connected }
        precondition(call.session == session && call.lifetime != oldLife && serial == 1,"Resuming text reused an ended lease or forked the conversation")
        call.newTextConversation();try await wait("new blank") { call.phase == .connected }
        precondition(call.session == nil && serial == 1,"New created an empty backend conversation")
        precondition(store.companionInput.text.isEmpty && store.companionInput.files.isEmpty && store.companionInput.selection.isEmpty,"A new draft inherited another conversation's attachment or quote")
        store.companionInput.text="另一段独立草稿";store.companionInput.selection="另一段引用"
        try store.addCompanionAttachments([imageURL])
        call.openHistory(session);try await wait("history target") { call.phase == .connected && call.session == session }
        precondition(call.typed == "中文草稿👩🏽‍💻" && store.companionInput.selection == "还没发送的引用" && store.companionInput.files.count == 1,"History switching lost a draft, attachment or quote")
        precondition(store.sessionID == "main-work" && store.draft == "主窗口未发送草稿","History hijacked main navigation/draft")
        call.newTextConversation();try await wait("return to unsent draft") { call.phase == .connected && call.session == nil }
        precondition(call.typed == "另一段独立草稿" && store.companionInput.selection == "另一段引用" && store.companionInput.files.count == 1,"An unsent conversation lost its complete draft")

        let wakeMic=IntegrationMicrophone(),wakeVoice=VoiceInput(requestMicrophone:{true},makeSession:{wakeMic})
        let wake=ClawdWakeListener(preferences:prefs,voice:wakeVoice)
        defer { wake.stop() }
        var wakes=0;wake.onWake={wakes+=1}
        wake.configure(available:true);precondition(wakeMic.starts == 0,"Default wake listening opened the microphone")
        prefs.companionWakeEnabled=true;wake.configure(available:false)
        precondition(wakeMic.starts == 0,"Wake listening took the microphone from an active surface")
        wake.configure(available:true);try await wait("wake listening") { wakeVoice.phase == .listening }
        let promptCount=prompts.count,lateWake=wakeMic.onPartial
        wakeMic.onPartial?("这是一句普通的环境对话")
        precondition(wakes == 0 && prompts.count == promptCount,"Ambient speech reached Pi or woke the call")
        wakeMic.onPartial?("你好，小 C！")
        try await wait("stable wake yielded microphone") { wakes == 1 && !wakeVoice.active }
        precondition(wakes == 1 && !wakeVoice.active && wakeMic.cancels == 1,"Wake did not release the microphone before requesting a call")
        lateWake?("你好小 C")
        precondition(wakes == 1 && prompts.count == promptCount,"A cancelled wake callback started another call or submitted ambient speech")
        prefs.companionWakeEnabled=false;wake.configure(available:true)

        let hover=ClawdCompanionPresentation()
        precondition(!hover.visible,"Hover created an input session")
        hover.show(pin:false)
        hover.observeCursor(CGPoint(x:10,y:10),in:CGRect(x:100,y:100,width:120,height:100))
        hover.observeCursor(CGPoint(x:110,y:110),in:CGRect(x:100,y:100,width:120,height:100))
        try await Task.sleep(for:.milliseconds(280));precondition(hover.visible,"Crossing from the pet to its panel collapsed it")
        hover.retained=true;hover.observeCursor(CGPoint(x:10,y:10),in:CGRect(x:100,y:100,width:120,height:100))
        try await Task.sleep(for:.milliseconds(280));precondition(hover.visible,"An authored draft collapsed on pointer exit")
        hover.setMenu("fixture",open:true);hover.retained=false
        try await Task.sleep(for:.milliseconds(280));precondition(hover.visible,"A native menu lost its panel")
        hover.setMenu("fixture",open:false);try await wait("collapse after menu close") { !hover.visible }
        window.close();call.stop()
        store.mode = .chat;prefs.desktopClawdDetached=false
        let desktopMic=IntegrationMicrophone(), desktopCallMic=IntegrationMicrophone()
        let dictation=VoiceInput(requestMicrophone:{true},makeSession:{desktopMic})
        let desktop=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,voice:VoiceInput(requestMicrophone:{true},makeSession:{IntegrationMicrophone()}),callVoice:VoiceInput(requestMicrophone:{true},makeSession:{desktopCallMic}),companionVoice:dictation,observeCompanionClicks:{_ in nil})
        defer { desktop.stop() }
        desktop.showCompanion()
        try await wait("borrowed text policy connects") { desktop.callController.phase == .connected || desktop.callController.phase == .ended }
        precondition(desktop.callController.active,"Borrowed conversation ended before interaction: \(desktop.callController.error ?? "no error")")
        try await wait("Chat opens bubble with its actor") {
            NSApp.windows.contains { $0.identifier?.rawValue == "PlaudeDesktopClawd" && $0.isVisible } &&
            NSApp.windows.contains { $0.identifier?.rawValue == "PlaudeClawdCall" && $0.isVisible && $0.parent?.identifier?.rawValue == "PlaudeDesktopClawd" }
        }
        precondition(!prefs.desktopClawdDetached,"Opening little C changed the user's saved docking preference")
        let borrowedBubble=NSApp.windows.first { $0.identifier?.rawValue == "PlaudeClawdCall" && $0.isVisible }!
        let borrowedLife=desktop.callController.lifetime
        // The actual pet menu replaces both input surfaces and their detached
        // attachment menu, without ending the conversation behind the bubble.
        func axNodes(_ object: Any) -> [NSObject] {
            guard let object = object as? NSObject else { return [] }
            let children = (object.responds(to: NSSelectorFromString("accessibilityChildren")) ? object.value(forKey: "accessibilityChildren") as? [Any] : nil) ?? object.accessibilityAttributeValue(.children) as? [Any]
            return [object] + (children ?? []).flatMap(axNodes)
        }
        func axButton(_ label: String) -> NSObject? {
            axNodes(borrowedBubble).first { $0.responds(to: NSSelectorFromString("accessibilityLabel")) && $0.value(forKey: "accessibilityLabel") as? String == label }
        }
        let promptsBeforeDictation=prompts.count
        store.companionInput.text="已有草稿"
        store.companionInput.selection="待发送引用"
        try store.addCompanionAttachments([imageURL])
        let borrowedEditor=descendants(borrowedBubble.contentView!).compactMap{$0 as? ComposerTextView}.first!
        try await wait("dictation button") { axButton("语音输入") != nil }
        precondition((axButton("语音输入") as AnyObject?)?.accessibilityPerformPress?() == true)
        try await wait("companion dictation listening") { dictation.phase == .listening }
        desktopMic.onPartial?("临时转写")
        try await wait("partial displayed in the native editor") { borrowedEditor.string == "已有草稿临时转写" }
        precondition(store.companionInput.text == "已有草稿" && desktopCallMic.starts == 0 && !desktop.inCall)
        desktopMic.final="最终文字"
        try await wait("finish dictation button") { axButton("完成听写") != nil }
        precondition((axButton("完成听写") as AnyObject?)?.accessibilityPerformPress?() == true)
        do {
            try await wait("editable dictated draft") {
                borrowedEditor.isEditable && borrowedEditor.string == "已有草稿最终文字" &&
                    (!borrowedBubble.isKeyWindow || borrowedBubble.firstResponder === borrowedEditor)
            }
        } catch {
            print("Dictation finish phase=\(dictation.phase), editable=\(borrowedEditor.isEditable), renderedFinal=\(borrowedEditor.string == "已有草稿最终文字"), draftFinal=\(store.companionInput.text == "已有草稿最终文字"), ownsKey=\(borrowedBubble.isKeyWindow), ownsFocus=\(borrowedBubble.firstResponder === borrowedEditor)")
            throw error
        }
        precondition(store.companionInput.text == "已有草稿最终文字" && store.companionInput.files.map(\.url) == [imageURL] && store.companionInput.selection == "待发送引用")
        precondition(prompts.count == promptsBeforeDictation && desktop.callController.lifetime == borrowedLife)
        desktop.beginCompanionDictation(.shortcut)
        do { try await wait("shortcut began one recording") { desktopMic.starts == 2 && dictation.phase == .listening } }
        catch {
            print("Dictation shortcut phase=\(dictation.phase), starts=\(desktopMic.starts), error=\(dictation.error ?? "none"), call=\(desktop.callController.phase), busy=\(desktop.callController.busy), mainDictation=\(store.isDictating), panelVisible=\(borrowedBubble.isVisible), composing=\(desktop.companionPresentation.composing), markedText=\(borrowedEditor.hasMarkedText())")
            throw error
        }
        desktopMic.onPartial?("取消后丢弃")
        let latePartial=desktopMic.onPartial
        borrowedBubble.cancelOperation(nil)
        latePartial?("迟到的文字")
        desktop.callController.companionDictation.finish(.shortcut)
        precondition(!dictation.active && borrowedBubble.isVisible && store.companionInput.text == "已有草稿最终文字")
        desktop.beginCompanionDictation(.shortcut)
        try await wait("shortcut reopened recording") { desktopMic.starts == 3 && dictation.phase == .listening }
        desktopMic.final="键盘完成"
        desktop.callController.companionDictation.finish(.shortcut)
        try await wait("release commits without sending") { !dictation.active && store.companionInput.text == "已有草稿最终文字键盘完成" }
        precondition(prompts.count == promptsBeforeDictation && desktopCallMic.starts == 0)
        store.companionInput = .init()
        store.companionInput.text = "菜单切换保留草稿"
        desktop.showCompanion()
        try await wait("editor ready for attachment menu") { borrowedBubble.isKeyWindow && borrowedBubble.firstResponder === borrowedEditor }
        do { try await wait("attachment button") { axButton("添加附件") != nil } }
        catch {
            let dump = axNodes(borrowedBubble.contentView ?? borrowedBubble).map { node in
                let id = node.responds(to: NSSelectorFromString("accessibilityIdentifier")) ? node.value(forKey: "accessibilityIdentifier") : nil
                let label = node.responds(to: NSSelectorFromString("accessibilityLabel")) ? node.value(forKey: "accessibilityLabel") : nil
                return "\(type(of: node)) \(id ?? "-") \(label ?? "-")"
            }.joined(separator: "\n")
            try dump.write(to: URL(fileURLWithPath: "Artifacts/companion-menu-flow/input-ax.txt"), atomically: true, encoding: .utf8)
            print("Menu input diagnostics: visible=\(borrowedBubble.isVisible), alpha=\(borrowedBubble.alphaValue), mode=\(desktop.callController.medium), frame=\(borrowedBubble.frame)")
            throw error
        }
        precondition((axButton("添加附件") as AnyObject?)?.accessibilityPerformPress?() == true)
        try await wait("attachment-only menu") { store.referenceMenu?.items.map(\.id) == ["attach", "capture"] }
        let menuPetOwner = borrowedBubble.parent!
        let right = NSEvent.mouseEvent(with: .rightMouseDown, location: CGPoint(x: menuPetOwner.frame.width/2, y: menuPetOwner.frame.height/2), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: menuPetOwner.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        menuPetOwner.contentView!.rightMouseDown(with: right)
        try await wait("compact pet context menu") { desktop.surfaceModel.interaction == .menu }
        precondition(desktop.surfaceModel.actions.map(\.id) == ["companion", "character", "history", "tasks", "music", "settings", "hide"], "The pet context menu duplicated launcher or input actions")
        precondition(store.referenceMenu == nil && store.nativeMenuDepth == 0 && borrowedBubble.ignoresMouseEvents, "The attachment menu or old input remained interactive")
        try await wait("one pet surface at a time") { !borrowedBubble.isVisible }
        precondition(store.companionInput.text == "菜单切换保留草稿" && desktop.callController.lifetime == borrowedLife && desktop.callController.active)
        let menuOutput = URL(fileURLWithPath: "Artifacts/companion-menu-flow", isDirectory: true)
        try FileManager.default.createDirectory(at: menuOutput, withIntermediateDirectories: true)
        for theme in ["light", "dark"] {
            prefs.appearance = theme; prefs.applyAppearance()
            try await Task.sleep(for: .milliseconds(240))
            guard let menu = NSApp.windows.first(where: { $0.identifier?.rawValue == "PlaudeClawdBubble" && $0.isVisible }) else {
                throw RPCError("Context capture lost its surface: theme=\(theme), interaction=\(desktop.surfaceModel.interaction), key=\(NSApp.keyWindow?.identifier?.rawValue ?? "none"), companion=\(borrowedBubble.isVisible), active=\(NSApp.isActive)")
            }
            guard let view = menu.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw RPCError("Missing native context menu bitmap") }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: menuOutput.appendingPathComponent("context-\(theme).png"))
        }
        desktop.surfaceModel.actions.first { $0.id == "music" }!.perform()
        try await wait("context destination reopened one input") { borrowedBubble.isVisible && desktop.surfaceModel.interaction != .menu }
        precondition(store.companionInput.text == "菜单切换保留草稿")
        desktop.showCompanion()
        let outside = NSPanel(contentRect: CGRect(x: 10, y: 10, width: 80, height: 80), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        outside.isReleasedWhenClosed = false; outside.contentView = NSView(); outside.orderFrontRegardless()
        let blank = NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 5, y: 5), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.001, windowNumber: outside.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
        NSApp.postEvent(blank, atStart: false)
        try await wait("local blank click collapsed input") { !borrowedBubble.isVisible }
        outside.orderOut(nil)
        precondition(store.companionInput.text == "菜单切换保留草稿" && desktop.callController.lifetime == borrowedLife && desktop.callController.active)
        desktop.showCompanion()
        try await wait("reopen after blank click") { borrowedBubble.isVisible && !borrowedBubble.ignoresMouseEvents }
        desktop.beginCompanionDictation(.shortcut)
        try await wait("mic active before switching to live call") { dictation.phase == .listening }
        let beforeHandoff=desktopMic.onPartial
        desktop.showCall()
        try await wait("borrowed actor transfers to phone") { desktop.inCall && !NSApp.windows.contains{$0.identifier?.rawValue == "PlaudeDesktopClawd" && $0.isVisible} }
        beforeHandoff?("旧的听写结果")
        precondition(!dictation.active && store.companionInput.text == "菜单切换保留草稿")
        try await Task.sleep(for:.milliseconds(450))
        borrowedBubble.setFrameOrigin(borrowedBubble.frame.origin.applying(CGAffineTransform(translationX:260,y:100)))
        var handoffFrames=[borrowedBubble.frame]
        desktop.callController.useText()
        for _ in 0..<36 { try await Task.sleep(for:.milliseconds(16));handoffFrames.append(borrowedBubble.frame) }
        let largestStep=zip(handoffFrames,handoffFrames.dropFirst()).map{hypot($0.midX-$1.midX,$0.midY-$1.midY)}.max() ?? 0
        try JSONSerialization.data(withJSONObject:["frames":handoffFrames.map{NSStringFromRect($0)},"largestCenterStep":largestStep],options:[.prettyPrinted]).write(to:folder.appendingPathComponent("phone-to-pet-motion.json"))
        precondition(largestStep<120,"A moved phone teleported back to the pet: \(largestStep) pt in one frame")
        try await wait("phone returns to the same actor bubble") { !desktop.inCall && borrowedBubble.isVisible && borrowedBubble.parent?.identifier?.rawValue == "PlaudeDesktopClawd" && borrowedBubble.parent?.isVisible == true }
        precondition(desktop.callController.lifetime == borrowedLife,"Returning to the pet forked the phone's lifetime")
        borrowedBubble.cancelOperation(nil)
        try await wait("collapse restores Chat docking preference") { !NSApp.windows.contains { $0.identifier?.rawValue == "PlaudeDesktopClawd" && $0.isVisible } }
        precondition(!prefs.desktopClawdDetached && desktop.callController.active,"Collapse changed docking or call: detached=\(prefs.desktopClawdDetached), phase=\(desktop.callController.phase), error=\(desktop.callController.error ?? "none")")
        desktop.callController.end()
        let baseline = prompts.count
        let pet=try await store.submitFromCompanion("看看计算器窗口",session:ClawdConversation.newChatID,expectedMode:.chat,desktopPet:true)
        try await wait("explicit desktop pet scope") { prompts.count == baseline+1 && store.companionConversation(pet)?.running != true }
        let scope = prompts[baseline]["_plaudeDesktopScope"].string
        precondition(UUID(uuidString:scope) != nil && scope != borrowedLife,"A pet request must use a detached, per-turn scope")
        _ = try await store.submitFromCompanion("普通消息",session:pet,expectedMode:.chat)
        try await wait("ordinary companion without desktop scope") { prompts.count == baseline+2 }
        precondition(prompts[baseline+1]["_plaudeDesktopScope"].isNull,"Ordinary companion input inherited desktop access")
        store.isConnected=false;desktop.showCompanion()
        try await wait("disconnected text error remains actionable") { desktop.callController.error != nil && NSApp.windows.contains{$0.identifier?.rawValue == "PlaudeClawdCall" && $0.isVisible && $0.parent?.isVisible == true} }
        try await Task.sleep(for:.milliseconds(250))
        precondition(borrowedBubble.isVisible && desktop.callController.medium == .text,"A startup failure dismissed its error or changed the requested medium")
        print("PASS: original pet-anchored bubble, compact Markdown/math and full reading in one WebKit, persistent native editor, isolated dictation preview/commit/cancel and phone handoff, text ↔ voice identity/lifetime, per-session drafts, attachments, history, hover/menu retention and native light/dark scene evidence")
    }
}

@MainActor private final class IntegrationMicrophone: DictationSession {
    var onPartial:((String)->Void)?;var onError:((String)->Void)?;var onStatus:((String)->Void)?;var onLevel:((Float)->Void)?
    var onSpeechStart:(()->Void)?;var onUtterance:((String)->Void)?;var onEndpoint:(()->Void)?
    var starts=0,cancels=0,final=""
    func configureForCall() {}
    func start() { starts+=1;onStatus?("正在听写…") }
    func finish() async -> String { final }
    func cancel() { cancels+=1 }
}

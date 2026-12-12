import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@MainActor private final class CaptionMicrophone:DictationSession {
    var onPartial:((String)->Void)?,onError:((String)->Void)?,onStatus:((String)->Void)?
    var onLevel:((Float)->Void)?,onUtterance:((String)->Void)?,onSpeechStart:(()->Void)?,onEndpoint:(()->Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async->String { "" }
    func cancel() {}
}

@main struct SideIslandCaptionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run();app.terminate(nil) } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        NSApp.activate(ignoringOtherApps:true)
        let out=URL(fileURLWithPath:"Artifacts/side-control-flyouts-20261117")
        try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let suite="plaude.side-caption."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=false;prefs.clawdCallTopics=false;prefs.motion="system"
        var pending:CheckedContinuation<JSON,Error>?,prompts=0,jobs=[JSON]()
        let transport=ClawdSessionTransport(request:{ method,_,_ in
            if method == "session/new" { return .object(["sessionId":.string(suite)]) }
            if method == "_plaude/companion" { return .object([:]) }
            guard method == "session/prompt" else { throw RPCError("Unexpected request "+method) }
            prompts += 1
            return try await withCheckedThrowingContinuation { pending=$0 }
        },notify:{_,_ in pending?.resume(returning:.object(["stopReason":.string("cancelled")]));pending=nil },bridge:{ operation,_,_ in operation == "call_tasks" ? .array(jobs):.null })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="main";store.draft="保留工作草稿"
        let mic=CaptionMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let call=ClawdCallController(store:store,preferences:prefs,voice:voice),presentation=ClawdCallIslandPresentation()
        let shell=ClawdCallWindow(controller:call,presentation:presentation,frameAutosaveName:suite,observeGlobalClicks:{_ in nil})
        defer { shell.close() }
        func pause(_ ms:Int=160) async throws { try await Task.sleep(for:.milliseconds(ms)) }
        func wait(_ name:String,_ check:()->Bool) async throws {
            for _ in 0..<450 { if check() { return };try await pause(20) }
            throw RPCError("Timeout: "+name+"; phase=\(call.phase), activity=\(call.activity), caption=\(String(describing:presentation.caption)), signal=\(presentation.inputSignal), prompt=\(prompts)")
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
        func strip()->NSWindow? { shell.window?.childWindows?.first{$0.identifier?.rawValue == "PlaudeClawdSideFlyout" && $0.isVisible} }
        func node(_ id:String)->NSObject? { guard let strip=strip() else { return nil };return nodes(strip).first{$0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == id} }
        func shot(_ name:String) throws {
            let panels=[shell.window!]+(shell.window!.childWindows ?? []).filter{$0.isVisible}
            let bounds=panels.reduce(CGRect.null){$0.union($1.frame)}
            let image=NSImage(size:bounds.size);image.lockFocus();NSColor.clear.setFill();CGRect(origin:.zero,size:bounds.size).fill()
            for panel in panels {
                let view=panel.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:bitmap)
                NSImage(cgImage:bitmap.cgImage!,size:view.bounds.size).draw(in:CGRect(x:panel.frame.minX-bounds.minX,y:panel.frame.minY-bounds.minY,width:panel.frame.width,height:panel.frame.height),from:.zero,operation:.sourceOver,fraction:panel.alphaValue)
            }
            image.unlockFocus()
            try NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent(name+".png"))
        }
        call.start();shell.show();try await wait("greeting",{pending != nil});chunk("我在。 ");complete()
        try await wait("greeting read",{!call.replying && presentation.caption == nil})
        presentation.showIsland();try await pause(850)
        let lifetime=call.lifetime,generation=call.screenShare.generation
        let editor=NSWindow(contentRect:CGRect(x:120,y:100,width:200,height:100),styleMask:[.titled],backing:.buffered,defer:false)
        editor.identifier=NSUserInterfaceItemIdentifier("OwnedSideCaptionFocusEditor")
        editor.isReleasedWhenClosed=false;editor.title="Caption focus check";editor.contentView=NSHostingView(rootView:Text("Owned focus fixture"))
        editor.orderFront(nil);defer { editor.orderOut(nil) }
        var focusTrace=[[String:Any]]()
        let traceURL=URL(fileURLWithPath:"Artifacts/point-taken-integration-20261118/side-caption-focus-trace.json")
        try FileManager.default.createDirectory(at:traceURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        func recordFocus(_ stage:String) {
            let owned=[editor]+(shell.window.map{[$0]+($0.childWindows ?? [])} ?? [])
            let key=NSApp.keyWindow
            let keyID=key.flatMap{window in owned.contains(where:{$0 === window}) ? (window.identifier?.rawValue ?? "owned-unidentified"):nil} ?? (key == nil ? "none":"not-owned")
            let keyTitle=key.flatMap{window in owned.contains(where:{$0 === window}) ? window.title:nil} ?? ""
            focusTrace.append(["stage":stage,"appActive":NSApp.isActive,"keyID":keyID,"keyTitle":keyTitle,
                "editorCanBecomeKey":editor.canBecomeKey,"editorVisible":editor.isVisible,"editorOccluded":!editor.occlusionState.contains(.visible),
                "editorKey":editor.isKeyWindow,"shellKey":shell.window?.isKeyWindow ?? false,"captionKey":strip()?.isKeyWindow ?? false,
                "captionVisible":strip()?.isVisible ?? false,"captionPassive":strip()?.ignoresMouseEvents ?? false])
        }
        func saveTrace() throws {
            try JSONSerialization.data(withJSONObject:["diagnosticOnly":true,"samples":focusTrace],options:[.prettyPrinted,.sortedKeys]).write(to:traceURL)
        }
        var latencies=[Double]()
        for (name,shared) in [("phone",false),("sharing",true)] {
            if shared {
                presentation.sharingChanged(true)
                let screen=ClawdCallIslandScreen.current[0].visibleFrame,point=CGPoint(x:screen.minX+1,y:screen.midY)
                presentation.beginDrag?(CGPoint(x:shell.window!.frame.midX,y:shell.window!.frame.midY))
                presentation.updateDrag?(point);presentation.endDrag?(point)
            }
            try await pause(850);try await wait("microphone ready",{voice.active && !call.replying})
            let rail=shell.window!.frame,baseline=prompts
            precondition(rail.width == 64 && rail.height == 80 && presentation.tray == nil)
            do {
                recordFocus(name+" before activation")
                NSApp.activate(ignoringOtherApps:true)
                try await wait(name+" app activation",{recordFocus(name+" activating");return NSApp.isActive})
                recordFocus(name+" active before key request")
                editor.makeKeyAndOrderFront(nil)
                try await wait(name+" owned editor key baseline",{recordFocus(name+" requesting key");return editor.isKeyWindow})
                for i in 0..<50 { recordFocus(name+" baseline \(i)");try await pause(20) }
                try saveTrace()
            } catch { try saveTrace();throw error }
            mic.onSpeechStart?();mic.onLevel?(0.045)
            try await wait("automatic PCM strip",{presentation.inputSignal && node("clawd.island.side.signal") != nil})
            recordFocus(name+" caption before passive assertion");try saveTrace()
            precondition(strip()!.ignoresMouseEvents && !strip()!.isKeyWindow && editor.isKeyWindow,"Automatic caption stole focus or mouse input: passive=\(strip()!.ignoresMouseEvents), captionKey=\(strip()!.isKeyWindow), editorKey=\(editor.isKeyWindow), appActive=\(NSApp.isActive)")
            let text="先看看这个页面，我还在继续说，请保留后面的这段实时识别文字。"
            let began=ProcessInfo.processInfo.systemUptime;mic.onPartial?(text)
            try await wait("live recognized words",{presentation.caption?.text == text && node("clawd.island.side.caption") != nil})
            latencies.append((ProcessInfo.processInfo.systemUptime-began)*1000)
            precondition(presentation.caption?.input == true && prompts == baseline && presentation.tray == nil,"Live caption submitted a partial utterance or opened controls")
            try await pause(800)
            precondition(shell.window!.frame == rail && strip()!.frame.width>strip()!.frame.height,"Vertical speech expanded the rail into a portrait page")
            precondition(editor.isKeyWindow && strip()!.ignoresMouseEvents,"Streaming words acquired the keyboard or mouse")
            try shot(name+"-input-live")
            mic.onEndpoint?();try await pause()
            precondition(presentation.caption?.input == true)
            mic.onUtterance?(text);try await wait("one actual utterance",{pending != nil && prompts == baseline+1})
            chunk("好，我在看。");try await wait("reply replaces input",{presentation.caption?.input == false && node("clawd.island.side.caption") != nil})
            chunk("你慢慢说，我听着。");try await pause(800)
            try shot(name+"-reply-live")
            presentation.toggle(.music);try await pause(850)
            precondition(node("clawd.island.side.caption") != nil && node("clawd.music.volume") != nil,"Opening a function hid the current reply")
            precondition(shell.window!.frame.width == 64 && (shell.window!.childWindows ?? []).filter{$0.isVisible}.count == 1,"Caption duplicated the role or created another function window")
            try shot(name+"-reply-with-music")
            if !shared {
                jobs=[.object(["id":.string("caption-task"),"parentID":.string(suite),"callLifetime":.string(lifetime),"sessionID":.string("caption-worker"),"inputID":.string("caption-input"),"admissionID":.string("caption-admission"),"workspace":.string(PiRuntime.workspace.path),"title":.string("检查当前页面并保留完整结果与原始控件"),"status":.string("waiting"),"result":.string(String(repeating:"这是需要滚动阅读的受控任务结果。\n",count:16))])]
                await call.tasks.refresh();presentation.toggle(.tasks);try await pause(850)
                guard let row=node("clawd.task.caption-task"),(row as AnyObject).accessibilityPerformPress?() == true else { throw RPCError("Caption task did not mount") }
                try await pause(850)
                precondition(strip()!.frame.height<=300 && node("clawd.island.side.caption") != nil,"Task detail and speech exceeded the shared compact height")
                if let open=node("clawd.task.open") {
                    let frame=(open.value(forKey:"accessibilityFrame") as! NSValue).rectValue
                    precondition(strip()!.frame.contains(frame),"Caption pushed the task's actual action outside its window")
                }
                try shot(name+"-reply-with-task")
                jobs=[];await call.tasks.refresh()
            }
            presentation.dismiss();presentation.setHovered(false);try await pause(850)
            precondition(presentation.tray == nil && node("clawd.island.side.caption") != nil && strip()!.ignoresMouseEvents,"Closing controls discarded or activated the passive caption")
            complete();try await wait("reading deadline",{presentation.caption == nil && !call.replying});try await pause(1000)
            precondition(strip() == nil && shell.window!.frame.size == CGSize(width:64,height:80),"Completed words left an empty window or enlarged the rail")
            try await pause(1100);precondition(presentation.caption == nil,"Expired words reappeared on the next clock tick")
            precondition(call.session == suite && call.lifetime == lifetime && call.screenShare.generation == generation)
        }
        mic.onSpeechStart?();mic.onLevel?(0.04);try await wait("last passive caption",{strip() != nil})
        call.end();shell.synchronizePresentation()
        precondition(strip() == nil && !voice.active,"Hangup retained a passive caption or microphone")
        precondition(store.sessionID == "main" && store.draft == "保留工作草稿")
        let report:[String:Any]=["passed":true,"modes":["phone","sharing"],"partialToNativeCaptionMs":latencies,"sameSessionAndLifetime":true,"passiveMouseAndKeyboard":true,"functionAndCaptionShareOneWindow":true,"inputReplyHandoff":true,"expiredTextDoesNotReturn":true,"microphoneOpened":false,"screenCaptured":false,"modelCalled":false]
        try JSONSerialization.data(withJSONObject:report,options:.prettyPrinted).write(to:out.appendingPathComponent("caption-checks.json"))
        print("PASS: ordinary/shared vertical live PCM, partial/final input and reply, no extra prompt, passive focus/mouse, one current caption with music, reading expiry, rail anchor, same call owner and hangup cleanup")
    }
}

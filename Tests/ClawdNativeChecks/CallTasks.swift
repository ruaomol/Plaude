import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@MainActor private final class TaskMicrophone:DictationSession {
    var onPartial:((String)->Void)?,onError:((String)->Void)?,onStatus:((String)->Void)?
    var onLevel:((Float)->Void)?,onUtterance:((String)->Void)?,onSpeechStart:(()->Void)?,onEndpoint:(()->Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async->String { "" }
    func cancel() {}
}

@main struct CallTaskChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do {
                let suite="plaude.call-task-check."+UUID().uuidString
                let defaults=UserDefaults(suiteName:suite)!
                defer { defaults.removePersistentDomain(forName:suite) }
                let prefs=InterfacePreferences(defaults:defaults);prefs.motion="system";prefs.clawdSounds=false
                var jobs:[JSON]=[],prompts:[String]=[],acks=0,stops=0,loads=0,lifetime=""
                var backendHasWorker=true,deletionFails=false
                var pending:CheckedContinuation<JSON,Error>?
                let transport=ClawdSessionTransport(request:{ method,params,_ in
                    if method == "session/new" { return .object(["sessionId":.string("voice")]) }
                    if method == "session/load" { loads += 1;return .null }
                    if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) };precondition(method == "session/prompt")
                    prompts.append(params["prompt"]!.array[0]["text"].string)
                    return try await withCheckedThrowingContinuation { pending=$0 }
                },notify:{ _,_ in pending?.resume(returning:.object(["stopReason":.string("cancelled")]));pending=nil },bridge:{ method,_,fields in
                    if method == "begin" { lifetime=fields["callLifetime"]?.string ?? "" }
                    if method == "call_tasks" {
                        if fields["action"]?.string == "ack" { acks += 1;return .null }
                        if fields["action"]?.string == "cancel" { stops += 1;return .array(jobs) }
                        return .array(jobs)
                    }
                    return .null
                })
                let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:FileManager.default.temporaryDirectory.appendingPathComponent(suite),companionTransport:transport,sessionLibraryTransport:SessionLibraryTransport(delete:{ _ in
                    if deletionFails { throw RPCError("Test deletion failed") }
                    backendHasWorker=false
                },exists:{ _ in backendHasWorker },list:{ _ in .object(["sessions":.array([])]) }))
                store.isConnected=true;store.sessionID="main";store.mode = .code;store.draft="主窗口草稿"
                store.transcript.user("主窗口已有内容")
                let mic=TaskMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
                let desktop=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,callVoice:voice,pointerLocation:{.zero})
                defer { desktop.stop() }
                let call=desktop.callController
                let window=ClawdCallWindow(controller:call,frameAutosaveName:suite);call.start();window.show()
                @MainActor func wait(_ name:String,_ condition:()->Bool) async throws {
                    for _ in 0..<400 { if condition() { return };try await Task.sleep(for:.milliseconds(20)) }
                    throw RPCError("Timed out: "+name+" session=\(store.sessionID ?? "nil") windows=\(NSApp.windows.map{[$0.title,String($0.isVisible),String($0.isKeyWindow)]})")
                }
                @MainActor func finish(_ text:String) {
                    store.client.onUpdate?("voice",.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(text)])]))
                    pending!.resume(returning:.object(["stopReason":.string("end_turn")]));pending=nil
                }
                @MainActor func job(_ state:String)->JSON {
                    .object(["id":.string("task-one"),"parentID":.string("voice"),"callLifetime":.string(lifetime),"inputID":.string("input-one"),"admissionID":.string("receipt-one"),"sessionID":.string("worker"),"title":.string("整理今天的工作笔记"),"workspace":.string(PiRuntime.workspace.path),"status":.string(state),"result":.string(state == "completed" ? "笔记整理好了，三个待办也放在一起了。":""),"announced":.bool(false)])
                }
                let folder=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Artifacts/eidolon-research/previews")
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                var frame=0
                @MainActor func recordMotion() async throws {
                    guard CommandLine.arguments.contains("--record-motion") else { return }
                    let frames=folder.appendingPathComponent("task-motion-frames")
                    try FileManager.default.createDirectory(at:frames,withIntermediateDirectories:true)
                    for _ in 0..<10 {
                        let view=window.window!.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                        let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                        view.cacheDisplay(in:view.bounds,to:bitmap)
                        try bitmap.representation(using:.png,properties:[:])!.write(to:frames.appendingPathComponent(String(format:"task-%04d.png",frame)))
                        frame += 1;try await Task.sleep(for:.milliseconds(50))
                    }
                }
                @MainActor func nodes(_ object:Any)->[NSObject] {
                    guard let node=object as? NSObject else { return [] }
                    let children=node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren") as? [Any]:node.accessibilityAttributeValue(.children) as? [Any]
                    return [node]+(children ?? []).flatMap { nodes($0) }
                }
                @MainActor func press(_ id:String) async throws {
                    var target:NSObject?
                    do {
                    try await wait("control "+id) {
                        target=nodes(window.window!).first { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == id }
                        return target != nil
                    }
                    } catch {
                        let ids = nodes(window.window!).compactMap { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) ? $0.value(forKey:"accessibilityIdentifier") as? String:nil }
                        throw RPCError("Missing " + id + " after " + String(loads) + " loads, visible " + ids.joined(separator:", "))
                    }
                    precondition((target as AnyObject?)?.accessibilityPerformPress?() == true,"Control did not activate: "+id)
                }
                @MainActor func shelf(_ name:String) async throws {
                    let view=window.window!.contentView!
                    try await Task.sleep(for:.milliseconds(560))
                    view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                    let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
                }
                try await wait("greeting",{ pending != nil });finish("我在。")
                try await wait("greeting done",{ !call.replying && !call.subtitle.isEmpty })
                precondition(window.window!.styleMask.contains(.resizable))
                precondition(CallPhoneIcon.images.count == 19)
                window.window!.setContentSize(NSSize(width:386,height:798))
                try await shelf("duet-connected")
                precondition(call.recentLines.isEmpty, "A spoken greeting was added to messages")
                call.taskText = "稍后再发的任务"
                call.typed = "能帮我整理一下今天的工作笔记吗？"
                call.sendTyped()
                try await wait("typed message", { pending != nil })
                finish("好，我把今天的笔记和待办整理在一起，完成后告诉你。")
                try await wait("typed reply", { !call.replying && call.recentLines.last?.text.hasSuffix("告诉你。") == true })
                precondition(call.recentLines.count == 2 && call.recentLines.first?.input == true && call.taskText == "稍后再发的任务")
                call.taskText = ""
                if Bundle.main.bundleIdentifier != "local.plaude.call-qa" {
                    for size in [NSSize(width:320,height:360),NSSize(width:320,height:620),NSSize(width:520,height:620),NSSize(width:640,height:380)] {
                        window.window!.setContentSize(size)
                        try await wait("resized call strip settled") {
                            guard let button=nodes(window.window!).first(where:{ $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == "clawd.call.hangup" }),
                                  let frame=button.value(forKey:"accessibilityFrame") as? NSValue else { return false }
                            return frame.rectValue.midX > window.window!.frame.midX && window.window!.frame.contains(frame.rectValue)
                        }
                        try await shelf("call-responsive-\(Int(size.width))x\(Int(size.height))")
                        let buttons=["clawd.call.Microphone","clawd.call.account","clawd.call.talk","clawd.call.Keyboard","clawd.call.tasks","clawd.call.island","clawd.call.hangup","clawd.call.duet"].map { id in
                            guard let button=nodes(window.window!).first(where:{ $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == id }) else {
                                let all=nodes(window.window!).compactMap { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) ? $0.value(forKey:"accessibilityIdentifier") as? String:nil }
                                preconditionFailure("Missing control \(id): \(all)")
                            }
                            return button
                        }
                        let rects=buttons.map { ($0.value(forKey:"accessibilityFrame") as! NSValue).rectValue }
                        precondition(rects.allSatisfy(window.window!.frame.contains))
                        precondition(rects[3].maxX <= rects[2].minX, "Input crossed Talk")
                        precondition(rects[0].minY > rects[2].maxY && rects[0].maxX <= rects[7].minX &&
                                     rects[7].maxX <= rects[5].minX && rects[5].maxX <= rects[6].minX &&
                                     rects[6].maxX <= rects[1].minX,
                                     "Top call strip overlaps the account or input controls")
                        precondition(rects[7].width >= (size.height < 510 ? 52 : 73) &&
                                     abs(rects[7].midX - window.window!.frame.midX) < 1.5,
                                     "The animated mark must remain large and centered between the controls")
                        precondition(rects[1].minY > rects[2].maxY && rects[4].maxY < rects[2].minY, "Header and tabs crossed the composer")
                    }
                    window.window!.setContentSize(NSSize(width:386,height:798))
                }
                if Bundle.main.bundleIdentifier == "local.plaude.call-qa" {
                    let original=window.window!.frame
                    var moves=0
                    var last=original
                    for _ in 0..<200 {
                        let current=window.window!.frame
                        if last != current { moves += 1;last=current }
                        let screen=window.window!.screen!.frame
                        let data:[String:Any]=["moves":moves,"before":[original.origin.x,original.origin.y],"after":[current.origin.x,current.origin.y],"size":[current.width,current.height],"screen":[screen.origin.x,screen.origin.y,screen.width,screen.height]]
                        try JSONSerialization.data(withJSONObject:data,options:.prettyPrinted).write(to:folder.appendingPathComponent("call-drag-result.json"))
                        try await Task.sleep(for:.milliseconds(250))
                    }
                }
                jobs=[job("running")];await call.tasks.refresh()
                precondition(call.tasks.running && loads == 1 && store.sessionID == "main" && store.draft == "主窗口草稿")
                try await shelf("duet-thread-running")
                for tab in ["menu", "account"] {
                    try await press("clawd.call." + tab)
                    try await shelf("duet-" + tab)
                    try await press("clawd.call.overlay.dismiss")
                    try await Task.sleep(for: .milliseconds(500))
                }
                try await press("clawd.call.task.show")
                try await wait("proposal opens task", {call.tasks.selectedID == "task-one"})
                try await press("clawd.task.back")
                try await wait("return to overview", {call.tasks.selectedID == nil})
                try await press("clawd.call.conversation")
                try await press("clawd.call.task.hide")
                precondition(stops == 0 && acks == 0 && call.tasks.running)
                try await press("clawd.call.tasks")
                try await wait("task overview", {call.tasks.selectedID == nil})
                try await recordMotion()
                try await shelf("tasks-running")
                try await press("clawd.task.task-one");try await recordMotion();try await shelf("tasks-running-detail")
                let mainWindow=NSWindow(contentRect:CGRect(x:80,y:80,width:680,height:460),styleMask:[.titled,.miniaturizable],backing:.buffered,defer:false)
                mainWindow.isReleasedWhenClosed=false;mainWindow.title="Plaude task-open check"
                mainWindow.contentView=NSHostingView(rootView:Text("主窗口"));mainWindow.orderFrontRegardless();mainWindow.orderOut(nil)
                try await press("clawd.task.open")
                try await Task.sleep(for:.milliseconds(300))
                try await wait("open activates main window",{store.sessionID == "worker" && mainWindow.isVisible && mainWindow.isKeyWindow})
                precondition(call.active && call.tasks.openingError == nil,"Opening a task interrupted the call or silently failed")
                await store.revealCompanionConversation("main")
                precondition(store.draft == "主窗口草稿","Opening the worker discarded the main draft")
                mainWindow.orderOut(nil);store.isSubmitting=true
                try await press("clawd.task.open")
                try await wait("open failure is visible",{call.tasks.openingError != nil})
                precondition(!mainWindow.isVisible && store.sessionID == "main")
                store.isSubmitting=false
                try await press("clawd.task.open");try await wait("open retry",{store.sessionID == "worker" && call.tasks.openingID == nil})
                precondition(call.tasks.openingError == nil)
                await store.revealCompanionConversation("main");mainWindow.orderOut(nil)
                try await press("clawd.task.stop");try await wait("native stop entry",{stops == 1})
                try await press("clawd.call.conversation")
                try await recordMotion()
                mic.onSpeechStart?();jobs=[job("completed")];await call.tasks.refresh()
                let count=prompts.count
                try await Task.sleep(for:.seconds(1.6))
                precondition(prompts.count == count,"Result interrupted receiving speech")
                mic.onEndpoint?();try await Task.sleep(for:.milliseconds(200))
                precondition(prompts.count == count,"Result interrupted transcription")
                mic.onUtterance?("我还在说，等我说完")
                try await wait("user turn",{ pending != nil && prompts.count == count+1 })
                precondition(!prompts.last!.hasPrefix(CompanionDialogue.taskPrefix))
                finish("好，我听着。")
                try await wait("completion gesture waits for the user",{call.activity == .taskCompleted})
                try await recordMotion();try await shelf("tasks-complete-gesture")
                try await wait("result waits its turn",{ pending != nil && prompts.last!.hasPrefix(CompanionDialogue.taskPrefix) })
                precondition(call.displayContent != .signal)
                finish("笔记整理好了，三个待办也放在一起了。")
                try await wait("acknowledged after reading",{acks == 1})
                try await Task.sleep(for:.seconds(3.5))
                precondition(acks == 1 && pending == nil,"Result announced more than once")
                try await shelf("duet-thread-result")
                precondition(call.recentLines.count == 2 && !call.recentLines.contains { $0.text.contains("等我说完") || $0.text.contains("整理好了") })
                try await press("clawd.call.make")
                try await press("clawd.call.pin.task-one")
                try await shelf("duet-results")
                precondition(call.recentLines.allSatisfy { CompanionDialogue.eventLabel($0.text) == nil })
                try await press("clawd.call.tasks")
                try await recordMotion()
                try await shelf("tasks-completed")
                jobs=[job("waiting")];await call.tasks.refresh();try await shelf("tasks-approval")
                precondition(call.tasks.unread && !call.tasks.running)
                call.end();precondition(call.tasks.items[0].active,"Hanging up destroyed the worker projection")
                if CommandLine.arguments.contains("--inspect") {
                    let original=window.window!.frame
                    var moves=0
                    let observer=NotificationCenter.default.addObserver(forName:NSWindow.didMoveNotification,object:window.window,queue:.main) { _ in
                        MainActor.assumeIsolated {
                            moves += 1
                            let current=window.window!.frame
                            let data:[String:Any]=["moves":moves,"before":[original.origin.x,original.origin.y],"after":[current.origin.x,current.origin.y],"size":[current.width,current.height]]
                            try! JSONSerialization.data(withJSONObject:data,options:.prettyPrinted).write(to:folder.appendingPathComponent("call-drag-result.json"))
                        }
                    }
                    try await Task.sleep(for:.seconds(50))
                    NotificationCenter.default.removeObserver(observer)
                }
                precondition(store.sessionID == "main" && store.draft == "主窗口草稿","Main state changed: session=\(store.sessionID ?? "nil") draft=\(store.draft)")
                // Native deletion removes both projections immediately; stale
                // task receipts must not resurrect a deleted worker on refresh.
                jobs=[job("completed")];await call.tasks.refresh()
                call.tasks.selectedID="task-one"
                let worker=SessionSummary(id:"worker",title:"整理今天的工作笔记",cwd:PiRuntime.workspace.path,updatedAt:"")
                deletionFails=true;store.requestSessionDeletion([worker])
                let failed=await store.confirmSessionDeletion()
                precondition(!failed && call.tasks.items.count == 1,"Failed deletion hid a real task")
                deletionFails=false
                let deleted=await store.confirmSessionDeletion()
                precondition(deleted && !backendHasWorker && call.tasks.items.isEmpty && store.callBackgroundTasks.isEmpty && call.tasks.selectedID == nil,"Deleted task remained in the call shelf or detail")
                await call.tasks.refresh()
                precondition(call.tasks.items.isEmpty && store.callBackgroundTasks.isEmpty && call.tasks.pending(session:"voice",lifetime:lifetime).isEmpty && !call.tasks.unread,"Stale receipt resurrected a deleted task")
                precondition(store.callTaskPresentationRows().isEmpty,"Deleted task retained a transcript widget")
                try await shelf("tasks-deleted-empty")
                window.close();desktop.stop();mainWindow.orderOut(nil);store.isConnected=false
                print("PASS: native task adoption, task shelf states, stop action, receipt queued during receiving/transcribing, user priority, result after idle, one delivery, main draft isolation, task record remains inspectable after hangup; verified deletion clears shelf/detail/widgets, failure preserves task, stale refresh cannot resurrect")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        }
        app.run()
    }
}

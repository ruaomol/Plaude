import AppKit
import WebKit
import PiKit
@testable import Plaude

@main struct ImageGenerationPetChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run();app.terminate(nil) } catch { fputs("FAIL: \(error)\n",stderr);exit(1) } };app.run()
    }
    @MainActor static func run() async throws {
        let fm=FileManager.default,folder=fm.temporaryDirectory.appendingPathComponent("pet-image-"+UUID().uuidString)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite="pet-image-"+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite);try? fm.removeItem(at:folder) }
        let output=URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("Artifacts/grok-image-20261116")
        let image=folder.appendingPathComponent("real-image.jpg");try fm.copyItem(at:output.appendingPathComponent("grok-crab-test.jpg"),to:image)
        let transport=ClawdSessionTransport(request:{method,_,_ in
            if method == "_plaude/companion" { return .object([:]) }
            if method == "session/new" { return .object(["sessionId":.string("pet-image-owned")]) }
            if method == "session/prompt" { return .object(["stopReason":.string("end_turn")]) }
            throw RPCError("Unexpected image fixture request: "+method)
        },notify:{_,_ in},bridge:{operation,_,_ in operation == "call_tasks" ? .array([]):.object([:])})
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("sessions.json"),companionTransport:transport)
        store.isConnected=true
        let preferences=InterfacePreferences(defaults:defaults)
        preferences.desktopClawdEnabled=true;preferences.desktopClawdDetached=true
        preferences.clawdSounds=false;preferences.clawdVoice=false;preferences.companionWakeEnabled=false;preferences.companionSelectionEnabled=false
        let controller=DesktopClawdController(store:store,preferences:preferences,defaults:defaults,pointerLocation:{NSScreen.main!.visibleFrame.origin},observeCompanionClicks:{_ in nil})
        defer { controller.stop();store.shutdown() }
        func wait(_ label:String,_ condition:() async throws->Bool) async throws {
            for _ in 0..<300 { if (try? await condition()) == true { return };try await Task.sleep(for:.milliseconds(30)) }
            throw RPCError("Timeout: "+label)
        }
        func web(_ view:NSView)->WKWebView? { (view as? WKWebView) ?? view.subviews.compactMap(web).first }
        controller.showCompanion();store.companionInput.text="画一只小螃蟹"
        // Match the real composer submit path: hand the bubble from input to
        // reply, then let the existing controller submit through fake Pi.
        controller.companionPresentation.submitted();controller.callController.submitCompanionInput()
        try await wait("native companion session") { controller.callController.session == "pet-image-owned" }
        try await wait("fixture admission completed") { controller.callController.currentConversation?.deliveryReady == true }
        let turn=controller.callController.currentConversation!.turnID
        let bubble=NSApp.windows.first{$0.identifier?.rawValue == "PlaudeClawdCall" && $0.isVisible}!
        store.sessionID="pet-image-owned";store.workspace=folder.path;store.isRunning=true
        store.transcript.items=[.init(id:turn,kind:.user,text:"画一只小螃蟹"),.init(id:"pet-image",kind:.tool,title:"image_generate",status:"in_progress")]
        try await wait("anchored bubble") { NSApp.windows.contains{$0.identifier?.rawValue == "PlaudeClawdCall" && $0.isVisible} }
        do { try await wait("companion renderer mounted") { web(bubble.contentView!) != nil } }
        catch {
            print("DIAGNOSTIC phase=\(controller.callController.phase) session=\(controller.callController.session ?? "nil") row=\(String(describing:controller.callController.currentConversation)) frame=\(bubble.frame) visible=\(bubble.isVisible)")
            func dump(_ v:NSView,_ depth:Int=0) { print(String(repeating:" ",count:depth)+String(describing:type(of:v))+" \(v.frame)");v.subviews.forEach{dump($0,depth+1)} };dump(bubble.contentView!)
            throw error
        }
        guard let view=web(bubble.contentView!) else { throw RPCError("No companion renderer in the actual bubble") }
        try await wait("visible inline generation") { (try await view.evaluateJavaScript("document.querySelector('.image-generation')?.dataset.state==='running'")) as? Bool == true }
        let runningHeight=bubble.frame.height
        store.transcript.items[1].status="completed";store.isRunning=false
        store.toolPresentations=["pet-image":.object(["type":.string("image_generation"),"status":.string("completed"),"path":.string(image.path)])]
        try await wait("image decoded in anchored bubble") { (try await view.evaluateJavaScript("document.querySelector('.image-generation')?.dataset.state==='completed'&&document.querySelector('.image-generation img')?.naturalWidth===1024")) as? Bool == true }
        try await wait("media settled inside the bubble") {
            let settled=(try await view.evaluateJavaScript("(()=>{const i=document.querySelector('.image-generation'),m=i?.querySelector('.image-generation-media'),b=i?.querySelector('button');return !!m&&Math.abs(m.getBoundingClientRect().height-Math.min(200,i.clientWidth))<.5&&Number(getComputedStyle(b).opacity)>.99&&innerHeight>=i.getBoundingClientRect().height-1})()")) as? Bool == true
            return settled && bubble.frame.height>=view.frame.height+30 && bubble.frame.height<NSScreen.main!.visibleFrame.height
        }
        let visible=try await view.evaluateJavaScript("(()=>{const i=document.querySelector('.image-generation'),r=i.getBoundingClientRect();return {height:r.height,width:r.width,viewport:innerHeight,card:!!i.querySelector('[data-sheet-kind]')}})()") as! [String:Any]
        guard visible["card"] as? Bool == false,(visible["width"] as? Double ?? 0)>100 else { throw RPCError("Companion image became a card or collapsed") }
        let root=bubble.contentView!,capture=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
        root.cacheDisplay(in:root.bounds,to:capture)
        try capture.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("pet-anchored-bubble.png"))
        let result:[String:Any]=["passed":true,"actualDesktopController":true,"actualAnchoredBubble":true,"actualCompanionSession":true,"imageDecoded":true,"runningHeight":runningHeight,"completedHeight":bubble.frame.height,"media":visible,"modelRequests":0]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("pet-bubble-checks.json"))
        print("PASS: real desktop controller and anchored companion bubble render running/completed inline images and retain a bounded measured size")
    }
}

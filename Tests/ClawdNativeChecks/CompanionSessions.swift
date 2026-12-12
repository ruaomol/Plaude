import AppKit
import PiKit
@testable import Plaude

@main struct CompanionSessionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.companion-sessions."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            var serial=0,requests:[String]=[],cancelled:[String]=[],pending:[String:CheckedContinuation<JSON,Error>]=[:]
            let transport=ClawdSessionTransport(request: { method,params,_ in
                requests.append(method)
                if method == "session/new" { serial += 1;return .object(["sessionId":.string("pet-\(serial)")]) }
                if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) };precondition(method == "session/prompt")
                let id=params["sessionId"]!.string
                return try await withCheckedThrowingContinuation { pending[id]=$0 }
            },notify: { method,params in precondition(method == "session/cancel");cancelled.append(params["sessionId"]!.string) },bridge: { _,_,_ in .null })
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"),companionTransport:transport)
            store.isConnected=true;store.sessionID="main";store.sessionTitle="Main task";store.mode = .code;store.page = .artifacts
            store.transcript.user("main question");store.transcript.items.append(.init(kind:.assistant,text:"Historical answer must never be narrated"));store.isRunning=true;store.draft="untouched main draft"
            let original=store.transcript.items
            let id=try! await store.submitFromCompanion("你好",session:ClawdConversation.newChatID,expectedMode:.chat)
            precondition(id == "pet-1" && store.sessionID == "main" && store.mode == .code && store.page == .artifacts && store.isRunning && store.draft == "untouched main draft" && store.transcript.items == original,"New pet chat changed the main UI")
            await Task.yield()
            while pending[id] == nil { await Task.yield() }
            var pet=store.companionConversations().first { $0.id == id }!
            precondition(pet.mode == .chat && pet.running && pet.ownsReply && !store.companionConversations().first!.ownsReply)
            @MainActor func chunk(_ text:String) { store.client.onUpdate?(id,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string(text)])])) }
            chunk("你好，可以接着聊。");pending.removeValue(forKey:id)!.resume(returning:.object(["stopReason":.string("end_turn")]))
            while store.companionConversations().first(where: { $0.id == id })!.running { await Task.yield() }
            pet=store.companionConversations().first { $0.id == id }!
            let firstTurn=pet.turnID
            precondition(pet.reply == "你好，可以接着聊。" && pet.ownsReply)
            _ = try! await store.submitFromCompanion("继续",session:id,expectedMode:.chat)
            while pending[id] == nil { await Task.yield() }
            pet=store.companionConversations().first { $0.id == id }!
            precondition(pet.turnID != firstTurn && pet.ownsReply && serial == 1,"Follow-up created another backend session")
            let owner=ClawdDesktopPanel(contentRect:CGRect(x:420,y:280,width:120,height:120),styleMask:[.borderless],backing:.buffered,defer:false)
            owner.isReleasedWhenClosed=false;owner.orderFrontRegardless()
            let preferences=InterfacePreferences(defaults:defaults);preferences.clawdSounds=false
            let director=ClawdPerformanceDirector(store:store,preferences:preferences,dryRun:true),screen=NSScreen.main!.visibleFrame,torso=CGRect(x:450,y:295,width:40,height:27)
            director.beginDialogue(session:id)
            @MainActor func update() {
                let rows=store.companionConversations(),r=rows.first { $0.id == id }!
                director.update(rows:rows,dominant:r.activity,phase:r.activity.phase,frame:torso,screen:screen,owner:owner,visible:true,dragging:false,menu:false,entry:false,typing:false,reduced:false,bodyWidth:40)
            }
            update();chunk("这是正在输出的内容，还可以停止。");update();try! await Task.sleep(for:.milliseconds(150))
            precondition(director.bubble.model.content?.primaryAction == .stop && director.bubble.model.content?.canReply == true)
            director.bubble.model.stopGeneration?(id)
            precondition(cancelled == [id] && store.isRunning && store.sessionID == "main","Stop cancelled the wrong session")
            precondition(!director.isSpeaking,"Stop left the typewriter running")
            chunk("取消后的尾包不可再播");update();precondition(!director.isSpeaking)
            pending.removeValue(forKey:id)!.resume(returning:.object(["stopReason":.string("cancelled")]))
            while store.companionConversations().first(where: { $0.id == id })!.running { await Task.yield() }
            update();precondition(director.bubble.model.content?.primaryAction == .message)
            _ = try! await store.submitFromCompanion("停止后仍可发消息",session:id,expectedMode:.chat)
            while pending[id] == nil { await Task.yield() }
            chunk("新的回答");pending.removeValue(forKey:id)!.resume(returning:.object(["stopReason":.string("end_turn")]))
            while store.companionConversations().first(where: { $0.id == id })!.running { await Task.yield() }
            precondition(store.transcript.items == original && store.isRunning && store.draft == "untouched main draft")
            director.endDialogue()
            // Hydrating/changing the main selection is observational, even if
            // the loaded history is marked running and its reply ID changes.
            store.sessionID="history";store.isRunning=true
            store.transcript=Transcript();store.transcript.user("old");store.transcript.items.append(.init(kind:.assistant,text:"This restored text is not a pet message"))
            update();precondition(!director.isSpeaking)
            director.beginDialogue(session:id);update();precondition(!director.isSpeaking,"Opening the picker replayed a previous pet turn")
            // Every passive work state uses the thought surface, no status text
            // layout and no scroll view that can clip or create scroll artifacts.
            for kind in [ClawdWorkKind.read,.search,.write,.execute,.delegate,.context,.workspace,.done,.error] {
                let content=ClawdBubbleContent(id:"work-\(kind.rawValue)",kind:.status,text:"Accessible activity description",icon:kind)
                director.bubble.present(content,revealed:content.text,near:torso,screen:screen,owner:owner,reduced:true,bodyWidth:40)
                precondition(director.bubble.frame.width == 44 && director.bubble.frame.height == 48 && !director.bubble.hasShadow)
                let view=director.bubble.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/status-\(kind.rawValue).png"))
            }
            director.stop();owner.orderOut(nil)
            try! FileManager.default.removeItem(at:folder)
            defaults.removePersistentDomain(forName:suite)
            print("PASS: independent new chat, continuous follow-up, exact-session backend stop, cancelled suffix suppression, no main/history narration, compact translucent icon-only work states")
            app.terminate(nil)
        }
        app.run()
    }
}

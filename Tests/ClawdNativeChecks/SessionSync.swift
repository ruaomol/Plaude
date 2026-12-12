import AppKit
import PiKit
@testable import Plaude

@main struct SessionSyncChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.session-sync."+UUID().uuidString,folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let defaults=UserDefaults(suiteName:suite)!
            var backend=Set(["main","pet"]),calls:[String]=[],refusesDelete=false
            let library=SessionLibraryTransport(delete: { id in calls.append("delete:"+id);if !refusesDelete { backend.remove(id) } },exists: { id in calls.append("exists:"+id);return backend.contains(id) })
            let runtime=ClawdSessionTransport(request: { method,_,_ in
                if method == "session/new" { return .object(["sessionId":.string("pet")]) }
                return .object(["stopReason":.string("end_turn")])
            },notify:{ _,_ in },bridge:{ _,_,_ in .null })
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"),companionTransport:runtime,sessionLibraryTransport:library)
            store.isConnected=true;store.sessionID="main";store.sessionTitle="Should really disappear"
            store.transcript.user("delete me");store.transcript.items.append(.init(kind:.assistant,text:"stale answer"))
            let pet=try! await store.submitFromCompanion("independent",session:ClawdConversation.newChatID,expectedMode:.chat)
            while store.companionConversations().first(where: { $0.id == pet })!.running { await Task.yield() }
            store.isConnected=false // Catalog refresh has no access to the real user's library.
            let prefs=InterfacePreferences(defaults:defaults);prefs.motion="reduced";prefs.desktopClawdDetached=true;prefs.clawdSounds=false
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults)
            try! await Task.sleep(for:.milliseconds(250));controller.showQuickChat()
            controller.selectConversation(store.companionConversations().first { $0.id == "main" }!)
            controller.quickDraft="deleted-session draft";controller.showConversationMenu()
            try! await Task.sleep(for:.milliseconds(100))
            let bubble=app.windows.first { $0.identifier?.rawValue == "PlaudeClawdBubble" } as! ClawdBubbleWindow
            precondition(bubble.model.actions.contains { $0.id == "main" })
            let deleted=await store.performSessionLibraryAction("delete",ids:["main"])
            precondition(deleted == ["main"] && !backend.contains("main") && calls == ["delete:main","exists:main"])
            precondition(store.sessionID == nil && !store.companionConversations().contains { $0.id == "main" },"Navigation parked deleted content back into live sessions")
            try! await Task.sleep(for:.milliseconds(250))
            precondition(controller.selectedConversation?.id == ClawdConversation.newChatID && controller.quickDraft.isEmpty)
            precondition(!controller.conversations.contains { $0.id == "main" } && !bubble.model.actions.contains { $0.id == "main" },"Open pet picker retained the deleted session")
            store.client.onUpdate?("main",.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string("late packet")])]))
            store.client.onPermission?(.number(8),.object(["sessionId":.string("main")]))
            store.newConversation(.code)
            precondition(store.permissions.isEmpty && !store.companionConversations().contains { $0.id == "main" })
            refusesDelete=true
            let denied=await store.performSessionLibraryAction("delete",ids:[pet])
            precondition(denied.isEmpty && backend.contains(pet) && store.companionConversations().contains { $0.id == pet },"Unverified deletion was presented as success")
            refusesDelete=false
            let removed=await store.performSessionLibraryAction("delete",ids:[pet])
            precondition(removed == [pet] && !backend.contains(pet) && !store.sessions.contains { $0.id == pet } && !store.companionConversations().contains { $0.id == pet })
            try! await Task.sleep(for:.milliseconds(250))
            precondition(!bubble.model.actions.contains { $0.id == pet })
            let before=calls.count;store.isConnected=true
            do { _ = try await store.submitFromCompanion("must not recreate",session:pet,expectedMode:.chat);preconditionFailure("Deleted target accepted a prompt") } catch { }
            precondition(calls.count == before && store.sessionID == nil)
            let bitmap=bubble.contentView!.bitmapImageRepForCachingDisplay(in:bubble.contentView!.bounds)!
            bubble.contentView!.cacheDisplay(in:bubble.contentView!.bounds,to:bitmap)
            try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/deletion-synced-picker.png"))
            controller.stop();defaults.removePersistentDomain(forName:suite);try! FileManager.default.removeItem(at:folder)
            print("PASS: backend deletion verified before eviction, no current-session resurrection, live open-menu sync, deleted draft/selection cleanup, failed deletion retained, late-packet rejection")
            app.terminate(nil)
        }
        app.run()
    }
}

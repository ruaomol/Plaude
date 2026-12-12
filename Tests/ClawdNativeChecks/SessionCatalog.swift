import AppKit
import PiKit
@testable import Plaude

@main struct SessionCatalogChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.catalog-race."+UUID().uuidString
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let defaults=UserDefaults(suiteName:suite)!
            var rows:[JSON]=[],deletes=0
            var delayNextList = false
            var failNextList = false
            var delayedList: CheckedContinuation<JSON, Error>?
            let transport=SessionLibraryTransport(delete:{_ in deletes += 1},exists:{_ in false},list:{_ in .object(["sessions":.array(rows),"nextOffset":.null])})
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"),sessionLibraryTransport:transport)
            store.isConnected=true;store.sessionID="fresh";store.isRunning=true;store.transcript.user("new pending conversation")
            store.client.onUpdate?("fresh",.object(["sessionUpdate":.string("session_info_update"),"title":.string("Fresh title")]))
            precondition(store.sessions.map(\.id) == ["fresh"])
            for _ in 0..<5 { await store.refreshSessions();precondition(store.sessions.map(\.id) == ["fresh"],"A stale catalog hid the running conversation") }
            store.isRunning=false
            await store.refreshSessions()
            precondition(store.sessions.map(\.id) == ["fresh"],"Persistence delay hid the just-completed conversation")
            rows=[.object(["id":.string("fresh"),"title":.string("Fresh title"),"source":.string("local"),"message_count":.number(2),"last_active":.number(Date().timeIntervalSince1970),"hidden":.number(0),"archived":.number(0)])]
            await store.refreshSessions();precondition(store.sessions.map(\.id) == ["fresh"])
            rows=[];await store.refreshSessions()
            precondition(store.sessions.isEmpty,"Acknowledged idle conversations ignored authoritative deletion")
            store.transcript=Transcript();store.transcript.user("second pending");store.sessionID="delete-pending"
            store.client.onUpdate?("delete-pending",.object(["sessionUpdate":.string("session_info_update"),"title":.string("Delete pending")]))
            store.requestSessionDeletion(store.sessions)
            let removed=await store.confirmSessionDeletion()
            precondition(removed && deletes==1 && store.sessions.isEmpty,"Deleted pending row resurrected during refresh")
            let retryTransport = SessionLibraryTransport(delete: { _ in }, exists: { _ in false }, list: { _ in
                if delayNextList {
                    delayNextList = false
                    return try await withCheckedThrowingContinuation { delayedList = $0 }
                }
                if failNextList {
                    failNextList = false
                    throw RPCError("Catalog unavailable")
                }
                return .object(["sessions": .array([]), "nextOffset": .null])
            })
            let retryStore = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("retry-index.json"), sessionLibraryTransport: retryTransport)
            retryStore.isConnected = true
            retryStore.draft = "Ready to send during history refresh"
            delayNextList = true
            let stale = Task { await retryStore.refreshSessions() }
            for _ in 0..<100 where delayedList == nil { await Task.yield() }
            guard let delayedList else { preconditionFailure("History request never entered its transport") }
            precondition(retryStore.isLoadingSessionCatalog && retryStore.canSend, "A background catalog refresh blocked the composer")
            await retryStore.refreshSessions()
            delayedList.resume(throwing: RPCError("Superseded history request"))
            await stale.value
            precondition(!retryStore.isLoadingSessionCatalog && retryStore.sessionCatalogError == nil, "An older history failure overwrote the successful refresh")
            failNextList = true
            await retryStore.refreshSessions()
            precondition(retryStore.sessionCatalogError == "Catalog unavailable" && retryStore.error == nil && retryStore.canSend,
                         "Current history failure escaped its own surface or blocked send")
            await retryStore.refreshSessions()
            precondition(retryStore.sessionCatalogError == nil, "A successful retry left the history error visible")
            print("PASS: catalog retains active rows, honors deletion, leaves send ready, and ignores superseded errors")
            defaults.removePersistentDomain(forName:suite);try! FileManager.default.removeItem(at:folder)
            app.terminate(nil)
        };app.run()
    }
}

import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct SessionDeletionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.bulk-delete."+UUID().uuidString
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let defaults=UserDefaults(suiteName:suite)!
            var backend=Set(["a","b","c","d","e"]),calls:[String]=[],failed=Set<String>()
            var waiting:CheckedContinuation<Void,Never>?
            var pause=false
            let transport=SessionLibraryTransport(delete:{ id in
                calls.append(id)
                if pause { await withCheckedContinuation { waiting=$0 } }
                if failed.contains(id) { throw RPCError("测试删除失败") }
                backend.remove(id)
            },exists:{ backend.contains($0) })
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"),sessionLibraryTransport:transport)
            func row(_ id:String)->SessionSummary { .init(id:id,title:id,cwd:"",updatedAt:"") }
            store.requestSessionDeletion([row("a"),row("b"),row("a")])
            precondition(store.sessionDeletion.count == 2)
            pause=true
            let first=Task { await store.confirmSessionDeletion() }
            while waiting == nil { await Task.yield() }
            precondition(store.sessionDeletionPending)
            let duplicate=await store.confirmSessionDeletion()
            store.requestSessionDeletion([row("c")])
            precondition(!duplicate && store.sessionDeletion.map(\.id) == ["a","b"] && calls == ["a"],"Pending confirmation accepted another operation")
            pause=false;waiting?.resume();waiting=nil
            let completed=await first.value
            precondition(completed && store.sessionDeletion.isEmpty && !store.sessionDeletionPending && calls == ["a","b"],"Successful bulk deletion retained the native modal")
            let repeated=await store.confirmSessionDeletion()
            precondition(!repeated && calls == ["a","b"],"Closed confirmation deleted the same IDs again")
            store.requestSessionDeletion([row("a")])
            precondition(store.sessionDeletion.isEmpty,"Stale rows can request an already deleted ID")
            failed=["d"];store.requestSessionDeletion([row("c"),row("d"),row("e")])
            let partial=await store.confirmSessionDeletion()
            precondition(!partial && store.sessionDeletion.map(\.id) == ["d"] && backend == ["d"] && !store.sessionDeletionPending,"Partial success retained already deleted IDs")
            failed=[]
            let retry=await store.confirmSessionDeletion()
            precondition(retry && backend.isEmpty && store.sessionDeletion.isEmpty && calls == ["a","b","c","d","e","d"],"Retry did not exclusively target failed rows")
            // Exercise the installed CDS adapter with an isolated backend.
            backend=["ui-a","ui-b"]
            store.requestSessionDeletion([row("ui-a"),row("ui-b")])
            let host=NSHostingView(rootView:DeletionHost().environmentObject(store))
            let window=NSWindow(contentRect:CGRect(x:40,y:40,width:840,height:680),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=host
            @MainActor func webViews(_ view:NSView)->[WKWebView] { (view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webViews) }
            var web:WKWebView?
            for _ in 0..<120 {
                web=webViews(host).first
                if let web,(try? await web.evaluateJavaScript("!!document.querySelector('[role=alertdialog]')")) as? Bool == true { break }
                try! await Task.sleep(for:.milliseconds(40))
            }
            precondition(web != nil,"Original CDS dialog did not mount")
            _=try! await web!.evaluateJavaScript("document.querySelector('[role=alertdialog] button:last-child').click();void 0")
            for _ in 0..<120 {
                if store.sessionDeletion.isEmpty && !store.sessionDeletionPending,
                   (try? await web!.evaluateJavaScript("!!document.querySelector('[role=alertdialog][data-open]')")) as? Bool == false { break }
                try! await Task.sleep(for:.milliseconds(40))
            }
            precondition(backend.isEmpty && store.sessionDeletion.isEmpty && !store.sessionDeletionPending,"Completed deletion was not committed")
            let remains=try! await web!.evaluateJavaScript("!!document.querySelector('[role=alertdialog][data-open]')") as! Bool
            precondition(!remains,"Original exit transition retained its dialog")
            // Deleting the currently active conversation via the native deletion
            // dialog must clear sessionID & transcript across Chat, Code, and Duet
            // even though hasBlockingDialog is still true while confirmSessionDeletion runs.
            for activeMode in [WorkspaceMode.chat, .code, .duet] {
                let activeID = "active-\(activeMode.rawValue)"
                backend.insert(activeID)
                store.mode = activeMode
                store.page = .conversation
                store.sessionID = activeID
                store.sessionTitle = "Active \(activeMode.rawValue)"
                store.transcript = Transcript()
                store.transcript.user("hello \(activeMode.rawValue)")
                store.transcript.items.append(.init(kind: .assistant, text: "world \(activeMode.rawValue)"))
                store.sessions = [row(activeID)]
                store.requestSessionDeletion([row(activeID)])
                precondition(store.hasBlockingDialog, "Deletion confirmation should be active before confirm")
                let ok = await store.confirmSessionDeletion()
                precondition(ok, "Active session deletion failed in \(activeMode.rawValue)")
                precondition(store.sessionID == nil, "Deleted active sessionID remained set in \(activeMode.rawValue)")
                precondition(store.transcript.items.isEmpty, "Deleted active transcript remained visible in \(activeMode.rawValue)")
                precondition(store.showsConversationHome, "Deleted active session did not return to home in \(activeMode.rawValue)")
                precondition(store.isSessionDeleted(activeID), "Deleted active session was not marked deleted in \(activeMode.rawValue)")
            }
            window.orderOut(nil)
            defaults.removePersistentDomain(forName:suite);try! FileManager.default.removeItem(at:folder)
            print("PASS: native bulk dismissal, pending duplicate rejection, stale row rejection, partial failure keeps only failed IDs, retry closes, original CDS bridge closes after exit transition")
            app.terminate(nil)
        };app.run()
    }
}

private struct DeletionHost:View {
    @EnvironmentObject var store:AppStore
    var body:some View {
        Theme.canvas.appConfirmationHost()
    }
}

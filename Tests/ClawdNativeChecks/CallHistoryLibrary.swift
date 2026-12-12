import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct CallHistoryLibraryChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do {
                let suite="plaude.call-history-library."+UUID().uuidString
                let folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let defaults=UserDefaults(suiteName:suite)!
                defaults.set(true,forKey:"independentRuntimeV1");defaults.set(true,forKey:"piArchiveSyncV2.default")
                defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder) }
                let records:[String:SessionMetadata]=[
                    "daily":.init(mode:.chat,cwd:folder.path,title:"日常问候"),
                    "phone":.init(mode:.chat,cwd:folder.path,title:"今天的电话",realtimeCall:true,callTasksVersion:2),
                    "worker":.init(mode:.code,cwd:folder.path,title:"整理笔记"),
                    "code":.init(mode:.code,cwd:folder.path,title:"独立 Code 对话")]
                defaults.set(try JSONEncoder().encode(records),forKey:"sessionMetadata")
                var existing=Set(records.keys),deleted:[String]=[]
                let transport=SessionLibraryTransport(delete:{ id in deleted.append(id);existing.remove(id) },exists:{existing.contains($0)},list:{ fields in
                    let term=fields["query"]?.string ?? ""
                    return .object(["sessions":.array(records.keys.sorted().filter { existing.contains($0) && (term.isEmpty || records[$0]!.title!.contains(term)) }.map { id in
                        .object(["id":.string(id),"title":.string(records[id]!.title!),"cwd":.string(folder.path),"source":.string("local"),"message_count":.number(2),"last_active":.number(1_792_700_000),"started_at":.number(1_792_700_000)])
                    })])
                })
                let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"),sessionLibraryTransport:transport)
                let receipt=ClawdBackgroundTask(.object(["id":.string("job"),"sessionID":.string("worker"),"parentID":.string("phone"),"status":.string("completed"),"workspace":.string(folder.path)]))
                try await store.adoptCallTask(receipt)
                store.isConnected=true;await store.refreshSessions()
                store.mode = .code
                let codeRows=try await store.fetchSessionLibrary(query:"",scope:"active")
                precondition(codeRows.rows.map(\.id)==["code"],"Call worker leaked into Code library")
                store.mode = .chat
                let searched=try await store.fetchSessionLibrary(query:"笔记",scope:"active")
                let searchBranches=store.sessionHistoryBranches(searched.rows)
                precondition(searchBranches.count==1 && searchBranches[0].id=="phone" && searchBranches[0].children.map(\.id)==["worker"],"Search lost the call context outside the current result page")
                let host=NSHostingView(rootView:SessionLibraryView().background(Theme.canvas).environmentObject(store).environment(\.plaudeReduceMotion,true))
                let window=NSWindow(contentRect:CGRect(x:150,y:120,width:820,height:540),styleMask:[.titled],backing:.buffered,defer:false)
                window.isReleasedWhenClosed=false;window.contentView=host;window.makeKeyAndOrderFront(nil)
                @MainActor func value(_ node:NSObject,_ key:String)->Any? { node.responds(to:NSSelectorFromString(key)) ? node.value(forKey:key):nil }
                @MainActor func nodes(_ object:Any)->[NSObject] {
                    guard let node=object as? NSObject else { return [] }
                    return [node]+(((value(node,"accessibilityChildren") ?? node.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap(nodes)
                }
                @MainActor func byID(_ id:String)->NSObject? { nodes(window).first { value($0,"accessibilityIdentifier") as? String == id } }
                @MainActor func labelled(_ label:String)->NSObject? { nodes(window).first { value($0,"accessibilityLabel") as? String == label && value($0,"accessibilityRole") as? String == "AXButton" } }
                @MainActor func wait(_ name:String,_ condition:()->Bool) async throws {
                    for _ in 0..<150 { if condition() { return };try await Task.sleep(for:.milliseconds(40)) }
                    throw RPCError("Timed out: "+name)
                }
                @MainActor func press(_ node:NSObject?) { precondition((node as AnyObject?)?.accessibilityPerformPress?() == true) }
                try await wait("call child visible in chat library") { byID("session.library.open.worker") != nil && byID("session.library.open.phone") != nil && byID("session.library.open.code") == nil }
                let parentFrame=(value(byID("session.library.open.phone")!,"accessibilityFrame") as! NSValue).rectValue
                let childFrame=(value(byID("session.library.open.worker")!,"accessibilityFrame") as! NSValue).rectValue
                precondition(childFrame.minX>parentFrame.minX && childFrame.maxY<parentFrame.maxY,"Library did not render the task under its call")
                let output=URL(fileURLWithPath:"Artifacts/clawd-call-history/library.png")
                try FileManager.default.createDirectory(at:output.deletingLastPathComponent(),withIntermediateDirectories:true)
                host.layoutSubtreeIfNeeded();let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!;host.cacheDisplay(in:host.bounds,to:bitmap)
                try bitmap.representation(using:.png,properties:[:])!.write(to:output)
                press(byID("session.library.disclosure.phone"))
                try await wait("call collapses its task") { byID("session.library.open.worker") == nil }
                press(byID("session.library.disclosure.phone"))
                try await wait("call expands its task") { byID("session.library.open.worker") != nil }
                press(labelled("选择"))
                try await wait("worker selectable") { labelled("选择“整理笔记”") != nil }
                press(labelled("选择“整理笔记”"));press(labelled("删除"))
                try await wait("exact child deletion requested") { store.sessionDeletion.map(\.id)==["worker"] }
                store.callBackgroundTasks=[receipt]
                let confirmed=await store.confirmSessionDeletion()
                precondition(confirmed && deleted==["worker"] && existing.contains("phone"),"Task deletion touched its parent or failed acknowledgement")
                try await wait("deleted child removed from history") { byID("session.library.open.worker") == nil && byID("session.library.open.phone") != nil }
                precondition(store.callBackgroundTasks.isEmpty && store.sessionRecords["worker"] == nil)
                try await store.adoptCallTask(receipt)
                precondition(store.sessionRecords["worker"] == nil,"Stale receipt resurrected deleted history")
                window.orderOut(nil);store.isConnected=false
                print("PASS: native library call-owned task visibility; Code isolation; search parent context; nested layout/disclosure; child selection; acknowledged deletion; parent preservation; shelf cleanup; stale receipt rejection")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
}

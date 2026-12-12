import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct CallHistoryChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let suite="plaude.call-history-check."+UUID().uuidString
                let folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let defaults=UserDefaults(suiteName:suite)!
                defaults.set(true,forKey:"independentRuntimeV1")
                defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder) }
                var records:[String:SessionMetadata]=[
                    "daily":.init(mode:.chat,cwd:PiRuntime.workspace.path,title:"讨论语音通话设计"),
                    "call-old":.init(mode:.chat,cwd:PiRuntime.workspace.path,title:"昨天的电话",realtimeCall:true,callTasksVersion:2),
                    "call-new":.init(mode:.chat,cwd:PiRuntime.workspace.path,title:"今天的电话",realtimeCall:true,callTasksVersion:3),
                    "pet":.init(mode:.chat,cwd:PiRuntime.workspace.path,title:"文字聊过电话",realtimeCall:true,callTasksVersion:3),
                    "pet-worker":.init(mode:.code,cwd:folder.path,title:"桌宠交办"),
                    "worker":.init(mode:.code,cwd:folder.path,title:"整理笔记"),
                    "worker-2":.init(mode:.code,cwd:PiRuntime.workspace.path,title:"查询天气"),
                    "code-loose":.init(mode:.code,cwd:PiRuntime.workspace.path,title:"独立 Code 对话"),
                    "code-project":.init(mode:.code,cwd:folder.path,title:"项目 Code 对话")
                ]
                records["archived-call"] = .init(mode:.chat,cwd:PiRuntime.workspace.path,title:"归档电话",archived:true,realtimeCall:true,callTasksVersion:1)
                defaults.set(try JSONEncoder().encode(records),forKey:"sessionMetadata")
                defaults.set(true,forKey:"piArchiveSyncV2.default")
                let index=folder.appendingPathComponent("index.json")
                let migrating=AppStore(starting:false,defaults:defaults,sessionIndexURL:index)
                for (id,parent) in [("worker","call-old"),("worker-2","call-new"),("pet-worker","pet")] {
                    try await migrating.adoptCallTask(.init(.object(["id":.string(id),"sessionID":.string(id),"parentID":.string(parent),"status":.string("completed"),"workspace":.string(folder.path)])))
                    precondition(migrating.sessionRecords[id]?.callParentID == parent,"Terminal receipt did not persist its call owner")
                }
                let library=SessionLibraryTransport(delete:{_ in},exists:{records[$0] != nil},list:{_ in
                    .object(["sessions":.array(records.map { id,record in
                        .object(["id":.string(id),"title":.string(record.title!),"cwd":.string(record.cwd),"source":.string("local"),
                                 "message_count":.number(2),"archived":.bool(record.archived == true),"last_active":.number(1_795_000_000),
                                 "companionHistoryOrigin":id == "pet" ? .string("text"):.null])
                    })])
                })
                let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,sessionLibraryTransport:library)
                precondition(store.isRealtimeCallSession("call-old") && store.isRealtimeCallSession("call-new"),"Historical phone transcripts lost their call projection")
                precondition(store.callBackgroundTasks.isEmpty && store.sessionRecords["worker"]?.callParentID == "call-old" && store.sessionRecords["worker"]?.mode == .code,"Ownership depended on live receipts or changed Code authority")
                store.isConnected=true;store.mode = .chat;store.workspace=folder.path
                await store.refreshSessions()
                precondition(store.isCompanionSession("pet") && !store.isRealtimeCallSession("pet") && store.companionHistory.contains { $0.id == "pet" })
                let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdEnabled=false
                let host=NSHostingView(rootView:SidebarWebSurface().environmentObject(store).environment(\.plaudeReduceMotion,true))
                let window=NSWindow(contentRect:CGRect(x:80,y:80,width:260,height:640),styleMask:[.titled],backing:.buffered,defer:false)
                window.isReleasedWhenClosed=false;window.contentView=host;window.makeKeyAndOrderFront(nil)
                @MainActor func webs(_ view:NSView)->[WKWebView] { (view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webs) }
                @MainActor func wait(_ name:String,_ check:() async throws->Bool) async throws {
                    for _ in 0..<150 { if try await check() { return };try await Task.sleep(for:.milliseconds(40)) }
                    throw RPCError("Timed out: "+name)
                }
                try await wait("sidebar mounted") { guard let web=webs(host).first else { return false };return (try? await web.evaluateJavaScript("document.querySelectorAll('.sidebar-project-group').length>=2")) as? Bool == true }
                let web=webs(host).first!
                let groups=try await web.evaluateJavaScript("[...document.querySelectorAll('.sidebar-project-group')].map(g=>({title:g.querySelector('.sidebar-project-heading').textContent.trim(),ids:[...g.querySelectorAll('[data-session-id]')].map(r=>r.dataset.sessionId),glyph:g.querySelector('[data-cds=Icon]')?.textContent||''}))") as! [[String:Any]]
                let daily=groups.first { ($0["title"] as? String)?.contains("日常") == true }!
                let calls=groups.first { ($0["title"] as? String)?.contains("通话") == true }!
                let pet=groups.first { ($0["title"] as? String)?.contains("桌宠") == true }!
                precondition(daily["ids"] as? [String] == ["daily"],"Calls leaked into everyday chats")
                precondition(Set(calls["ids"] as! [String]) == ["call-old","call-new","worker","worker-2"],"Legacy calls and their tasks were not categorized")
                precondition(pet["ids"] as? [String] == ["pet","pet-worker"],"Pet history or its worker leaked into phone calls")
                let code=groups.first { ($0["title"] as? String)?.contains("Code") == true }!
                precondition(Set(code["ids"] as! [String]) == ["code-loose","code-project"],"Code leaked into daily history")
                let correctParents=try await web.evaluateJavaScript("document.querySelector('[data-session-id=worker]').closest('[data-call-id]').dataset.callId==='call-old' && document.querySelector('[data-session-id=worker-2]').closest('[data-call-id]').dataset.callId==='call-new'")
                precondition(correctParents as? Bool == true,"Wrong parent call")
                precondition((calls["glyph"] as! String).unicodeScalars.contains(where:{$0.value==57532}),"Call category did not use the official Phone glyph")
                _ = try await web.evaluateJavaScript("[...document.querySelectorAll('.sidebar-project-heading')].find(h=>h.textContent.includes('日常')).querySelector('button').click();void 0")
                try await wait("daily independently collapsed") { (try await web.evaluateJavaScript("!document.querySelector('[data-session-id=daily]') && !!document.querySelector('[data-session-id=call-old]')")) as? Bool == true }
                _ = try await web.evaluateJavaScript("document.querySelector('[data-call-id=call-old] .sidebar-call-disclosure').click();void 0")
                try await wait("call branch independently collapsed") { (try await web.evaluateJavaScript("!document.querySelector('[data-session-id=worker]') && !!document.querySelector('[data-session-id=worker-2]')")) as? Bool == true }
                _ = try await web.evaluateJavaScript("document.querySelector('[data-call-id=call-old] .sidebar-call-disclosure').click();void 0")
                try await wait("call branch expanded") { (try await web.evaluateJavaScript("!!document.querySelector('[data-session-id=worker]')")) as? Bool == true }
                store.sessions.removeAll { $0.id == "call-old" }
                try await wait("pagination preserves parent context") { (try await web.evaluateJavaScript("document.querySelector('[data-session-id=worker]').closest('[data-call-id]').dataset.callId==='call-old'")) as? Bool == true }
                let image=try await web.takeSnapshot(configuration:nil)
                let output=URL(fileURLWithPath:"Artifacts/clawd-call-history")
                try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
                try NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("chat-sidebar.png"))
                store.mode = .code
                try await wait("current Code sidebar has separate pet and phone branches") { (try await web.evaluateJavaScript("!!document.querySelector('.desktop-code-history-group[data-sidebar-category=companion] [data-session-id=pet-worker]') && !!document.querySelector('.desktop-code-history-group[data-sidebar-category=calls] [data-session-id=worker]') && !document.querySelector('.desktop-code-history-group[data-sidebar-category=calls] [data-session-id=pet]')")) as? Bool == true }
                store.mode = .chat
                try await wait("chat mode has distinct category headings") { (try await web.evaluateJavaScript("!!document.querySelector('.sidebar-project-heading[data-sidebar-category=daily]') && !!document.querySelector('.sidebar-project-heading[data-sidebar-category=calls]') && !!document.querySelector('.sidebar-project-heading[data-sidebar-category=companion]') && !!document.querySelector('.sidebar-project-heading[data-sidebar-category=code-history]')")) as? Bool == true }
                store.setSidebarSetting("type",value:"call")
                try await wait("call filter") { (try await web.evaluateJavaScript("document.querySelectorAll('[data-session-id]').length===4 && !!document.querySelector('[data-session-id=worker]') && !document.querySelector('[data-session-id=code-loose]')")) as? Bool == true }
                store.setSidebarSetting("type",value:"companion")
                try await wait("pet filter includes only its own conversation and worker") { (try await web.evaluateJavaScript("document.querySelectorAll('[data-session-id]').length===2 && !!document.querySelector('[data-session-id=pet]') && !!document.querySelector('[data-session-id=pet-worker]')")) as? Bool == true }
                store.setSidebarSetting("type",value:"code")
                try await wait("Code filter excludes call workers") { (try await web.evaluateJavaScript("document.querySelectorAll('[data-session-id]').length===2 && !!document.querySelector('[data-session-id=code-loose]') && !document.querySelector('[data-session-id=worker]')")) as? Bool == true }
                store.setSidebarSetting("type",value:"call")
                store.setSidebarSetting("status",value:"archived")
                try await wait("archive scope") { (try await web.evaluateJavaScript("document.querySelectorAll('[data-session-id]').length===1 && !!document.querySelector('[data-session-id=archived-call]')")) as? Bool == true }
                store.setSidebarSetting("reset",value:"reset")
                store.sessions=[]
                try await wait("empty chat hides all history categories and placeholders") { (try await web.evaluateJavaScript("document.querySelectorAll('.sidebar-session-group,.sidebar-project-empty,.sidebar-empty,.sidebar-project-add').length===0")) as? Bool == true }
                store.mode = .code
                try await wait("empty Code keeps New and section controls") { (try await web.evaluateJavaScript("document.querySelectorAll('.desktop-code-history-group').length===0 && !!document.querySelector('.desktop-code-sidebar [data-navigation-action=new]') && [...document.querySelectorAll('.desktop-code-sidebar button')].some(b=>b.textContent.includes('新建分区')||b.textContent.includes('New section'))")) as? Bool == true }
                store.setSidebarSetting("group",value:"none")
                try await wait("New action survives history grouping changes") { (try await web.evaluateJavaScript("document.querySelectorAll('.desktop-code-history-group').length===0 && !!document.querySelector('.desktop-code-sidebar [data-navigation-action=new]')")) as? Bool == true }
                store.setSidebarSetting("reset",value:"reset")
                store.sessions=[.init(id:"call-new",title:"今天的电话",cwd:PiRuntime.workspace.path,updatedAt:ISO8601DateFormatter().string(from:.now))]
                try await wait("only the populated call category returns") { (try await web.evaluateJavaScript("document.querySelectorAll('.desktop-code-history-group').length===1 && !!document.querySelector('.desktop-code-history-group[data-sidebar-category=calls] [data-session-id=call-new]')")) as? Bool == true }
                store.sessions=[]
                try await wait("last history deletion removes its category") { (try await web.evaluateJavaScript("document.querySelectorAll('.desktop-code-history-group').length===0 && !!document.querySelector('.desktop-code-sidebar [data-navigation-action=new]')")) as? Bool == true }
                window.orderOut(nil);store.isConnected=false
                print("PASS: real WebKit pet and phone history separation in Chat and Code; durable parent branches; collapse/filter/archive; empty categories hidden in both modes")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
}

import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct BotRoomInspectorChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in do { try await run();app.terminate(nil) } catch { fputs("FAIL: \(error)\n",stderr);exit(1) } };app.run()
    }
    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "Artifacts/bot-room-inspector-20261118")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite="bot-room-inspector-"+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=folder.appendingPathComponent(suite+".json"),store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index)
        defer { store.shutdown();defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let rid="clx-"+String(repeating:"a",count:32),other="clx-"+String(repeating:"b",count:32)
        var revision="1",generation=1,taskStatus="running",currentTaskID="current-task",working=true,stops=[JSON](),retries=[JSON](),duplicateNames=false
        let cancelled:JSON = .object(["event_id":.string("cancelled-old"),"kind":.string("turn.cancelled"),"payload":.object(["member_id":.string("member-a"),"task_id":.string("cancelled-task"),"execution_generation":.number(1),"reason":.string("member turn cancelled")])])
        let failed:JSON = .object(["event_id":.string("failed-old"),"kind":.string("turn.failed"),"payload":.object(["member_id":.string("member-a"),"task_id":.string("failed-task"),"execution_generation":.number(1),"error":.string("fixture raw diagnostic")])])
        let deferred:JSON = .object(["event_id":.string("retry-event"),"kind":.string("turn.deferred"),"payload":.object(["member_id":.string("member-a"),"task_id":.string("retry-task"),"execution_generation":.number(1),"reason":.string("fixture unavailable")])])
        func snapshot()->JSON {
            let bots:[JSON] = ["a","b"].map { id in .object(["id":.string("member-"+id),"name":.string("同事 "+(duplicateNames ? "a" : id)),"role":.string("真实职责 "+id),"instructions":.string("工作约定 "+id),"sessionID":.string("session-"+id),"workspace":.string(folder.path),"revision":.string("bot-"+id)]) }
            let room:[JSON] = [(rid,"测试群"),(other,"另一个群")].map { id,name in .object(["id":.string(id),"name":.string(name),"revision":.string(revision),"memberIDs":.array([.string("member-a"),.string("member-b")]),"leadID":.string("member-a")]) }
            let pending:[JSON] = taskStatus=="deferred" ? [.object(["kind":.string("retry"),"member_id":.string("member-a"),"task_id":.string(currentTaskID),"execution_generation":.number(Double(generation))])]:[]
            let pastTasks: [JSON] = (0..<14).map { index in
                .object(["id": .string("past-\(index)"), "roomID": .string(rid),
                         "targetID": .string(index.isMultiple(of: 2) ? "member-a" : "member-b"),
                         "status": .string("settled"), "executionGeneration": .number(1), "updatedAt": .number(Double(index + 1))])
            }
            let current: JSON = .object(["id": .string(currentTaskID), "roomID": .string(rid), "targetID": .string("member-a"),
                                         "status": .string(taskStatus), "executionGeneration": .number(Double(generation)), "updatedAt": .number(20)])
            return .object(["bots":.array(bots),"rooms":.array(room),"tasks":.array(pastTasks + [current]),"activity":.array([]),"links":.array([]),
                "roomStates":.object([rid:.object(["driver_status":.object(["working":.bool(working),"pending_actions":.array(pending)])])]),
                "roomLogs":.object([rid:.object(["events":.array([cancelled,failed,deferred])])])])
        }
        store.botTransport={ fields in
            switch fields["action"]?.string {
            case "room_snapshot":return .object([:])
            case "list":return snapshot()
            case "memory":return .object(["memory":.object(["text":.string("同事记忆"),"revision":.string("memory-1")])])
            case "operation_snapshot":return .object([:])
            case "stop":stops.append(.object(fields));taskStatus="cancelled";working=false;return .object(["stopping":.bool(true)])
            case "room_retry":retries.append(.object(fields));taskStatus="queued";generation += 1;working=true;return .object(["retried":.bool(true)])
            default:throw RPCError("Unexpected mutation "+(fields["action"]?.string ?? "nil"))
            }
        }
        store.isConnected=true;store.mode = .chat;store.sessionID="main-work";store.sessionTitle="Existing work"
        store.transcript.user("Existing authorized fixture work");store.draft="保护普通工作草稿";store.isRunning=true
        await store.refreshBotTeam()
        store.openBotRoom(rid);store.draft="保留当前群草稿"
        let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdEnabled=false;prefs.motion="system"
        let host=NSHostingView(rootView:RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window=NSWindow(contentRect:.init(x:30,y:70,width:1120,height:780),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        window.contentView=host;window.isReleasedWhenClosed=false
        let foreground=NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps:true);window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil);if NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier { foreground?.activate(options:[]) } }
        func require(_ value:Bool,_ message:String) throws { if !value { throw RPCError(message) } }
        func wait(_ name:String,_ body:() async throws->Bool) async throws {
            for _ in 0..<250 { if (try? await body())==true { return };try await Task.sleep(for:.milliseconds(20)) }
            let state:[String:Any]=["name":name,"visible":store.botInspectorVisible,"mode":String(describing:store.mode),"page":String(describing:store.page),"profile":store.profile,"room":store.botRoomID ?? "nil","selection":String(describing:store.botInspectorRoomSelection),"target":store.botInspectorRoomTarget?.id ?? "nil","nonce":store.botInspectorPresentationID.uuidString,"error":store.botError ?? "nil"]
            try JSONSerialization.data(withJSONObject:state,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("diagnostic.json"))
            let dump=nodes(host).map{"\(type(of:$0)) \(value($0,"accessibilityIdentifier") ?? "-") \(value($0,"accessibilityLabel") ?? "-")"}.joined(separator:"\n")
            try dump.write(to:folder.appendingPathComponent("diagnostic-ax.txt"),atomically:true,encoding:.utf8)
            if let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) { host.cacheDisplay(in:host.bounds,to:bitmap);try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("diagnostic.png")) }
            throw RPCError("Timeout: "+name)
        }
        func value(_ node:NSObject,_ key:String)->Any? { node.responds(to:NSSelectorFromString(key)) ? node.value(forKey:key):nil }
        func nodes(_ object:Any)->[NSObject] {
            guard let node=object as? NSObject else { return [] }
            return [node]+(((value(node,"accessibilityChildren") ?? node.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap(nodes)
        }
        func button(_ id:String)->NSObject? { nodes(host).first{value($0,"accessibilityIdentifier") as? String==id} }
        func press(_ id:String) async throws {
            try await wait(id) { button(id) != nil }
            try require((button(id) as AnyObject?)?.accessibilityPerformPress?()==true,"Button did not press "+id)
        }
        func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
        try await press("bot.conversation.inspector")
        try await wait("room inspector") { store.botInspectorVisible && button("bot.room.inspector.close") != nil }
        func memberStatus(_ id: String) -> String? {
            button("bot.room.member." + id).flatMap { value($0, "accessibilityValue") as? String }
        }
        try await wait("collaboration status inside its fixed member row") {
            memberStatus("member-a") == InterfaceLanguage.text("正在处理") &&
                memberStatus("member-b") == InterfaceLanguage.text("已完成")
        }
        try require(nodes(host).filter { (value($0, "accessibilityIdentifier") as? String)?.hasPrefix("bot.room.member.") == true }.count == 2,
                    "Task history inserted extra rows into the member list")
        try require(!nodes(host).contains { value($0, "accessibilityValue") as? String == InterfaceLanguage.text("群聊协作") },
                    "The separate collaboration history is still visible in the room inspector")
        try require(store.botInspectorRoomTarget?.id==rid && store.botInspectedCoworker==nil && stops.isEmpty,"Group title did not open real room details independently of Stop")
        try require(store.draft=="保留当前群草稿" && store.botRoomID==rid && store.botPeekID==nil,"Inspector changed room/draft or opened the old popover")
        try await press("bot.room.mention.member-b")
        try require(store.draft=="保留当前群草稿 @同事 b ","Mention lost the draft or the unique display name")
        duplicateNames=true;await store.refreshBotTeam()
        try await press("bot.room.mention.member-b")
        try require(store.draft=="保留当前群草稿 @同事 b @member-b ","Duplicate names did not insert the selected member's exact handle")
        duplicateNames=false;await store.refreshBotTeam()
        store.draft="保留当前群草稿"
        store.botPeekError="stale error"
        store.showBotConversationPreview("member-b")
        try require(store.botConversationPreview?.sessionID=="session-b" && store.botPeekError==nil && store.draft=="保留当前群草稿","Coworker preview reused another error or switched the group draft")
        store.dismissBotConversationPreview()
        let presentation=store.botInspectorPresentationID,room=store.activeBotRoom!,oldWork=store.botRoomWorkIdentity(room)
        try await press("bot.room.member.member-a")
        try await wait("actual member details") { store.botInspectedCoworker?.id=="member-a" && store.botInspectorEditing.owns(store.profile,"member-a") }
        try require(store.botRoomID==rid && store.draft=="保留当前群草稿" && store.sessionID==nil,"Member drill-in selected the member conversation")
        let memberID=store.botInspectorPresentationID
        window.setContentSize(.init(width:680,height:680));try await Task.sleep(for:.milliseconds(160))
        try require(store.botInspectorVisible && store.botInspectorPresentationID==memberID && store.botInspectedCoworker?.id=="member-a","Narrow layout lost the retained selection")
        try await press("bot.room.inspector.back")
        try await press("bot.room.inspector.close")
        try require(!store.botInspectorVisible && !store.botInspectorEditing.owns(store.profile,"member-a"),"Closing left editor authority live")
        store.showBotRoomInspector(room,memberID:"member-b",presentation:presentation)
        try require(!store.botInspectorVisible,"An old presentation callback reopened closed details")
        store.openBotRoom(other);store.draft="另一个群草稿";store.openBotRoom(rid)
        try require(store.draft=="保留当前群草稿","A-B-A navigation lost original group draft")
        store.toggleBotConversationInspector(presentation:presentation)
        try require(!store.botInspectorVisible,"A-B-A replay reused an old title callback")
        store.showBotRoomInspector(room);revision="2";generation=2;await store.refreshBotTeam()
        store.showBotRoomInspector(room,memberID:"member-b")
        try require(store.botInspectedCoworker==nil,"Old room revision opened a new member target")
        await store.stopBotRoom(rid,revision:store.activeBotRoom!.revision,expectedWork:oldWork)
        try require(stops.isEmpty,"An old Stop callback cancelled later work")
        let sameRevisionWork=store.botRoomWorkIdentity(store.activeBotRoom!)
        generation=3;await store.refreshBotTeam()
        await store.stopBotRoom(rid,revision:store.activeBotRoom!.revision,expectedWork:sameRevisionWork)
        try require(stops.isEmpty,"Unchanged room metadata let an old Stop callback cancel a newer native generation")
        let current=store.activeBotRoom!
        try require(store.canStopBotRoom(current),"Current native work has no meaningful Stop")
        await store.stopBotRoom(rid,revision:current.revision,expectedWork:store.botRoomWorkIdentity(current))
        try require(stops.count==1 && !store.canStopBotRoom(store.activeBotRoom!) && store.draft=="保留当前群草稿","Stop did not settle from the native projection or touched the draft")
        try await wait("native status updates in the same member row") {
            memberStatus("member-a") == InterfaceLanguage.text("已取消") && memberStatus("member-b") == InterfaceLanguage.text("已完成")
        }
        try require(store.companionConversation("main-work")?.running==true,"Stopping a room cancelled unrelated main work")
        var roomWeb:WKWebView?
        try await wait("production room WebKit") {
            for web in all(host).compactMap({$0 as? WKWebView}) where web.url?.absoluteString.contains("bot-room.html")==true {
                if (try? await web.evaluateJavaScript("typeof window.plaudeSidebarUpdate==='function'")) as? Bool==true { roomWeb=web;return true }
            };return false
        }
        let web=roomWeb!
        _ = try await web.evaluateJavaScript("window.qaOriginalRoomUpdate=window.plaudeSidebarUpdate;window.plaudeSidebarUpdate=s=>{window.qaRoomSource=s;window.qaOriginalRoomUpdate(s)};true")
        taskStatus="deferred";currentTaskID="retry-task";generation=1;await store.refreshBotTeam()
        let roomAfter=store.activeBotRoom!,projected=store.botRoomSurfaceSnapshot()["items"] as! [[String:Any]]
        try require(projected.first{$0["id"] as? String=="cancelled-old"}?["nativeEventKind"] as? String=="turn.cancelled","Cancellation kind was lost")
        try require(projected.first{$0["id"] as? String=="retry-event"}?["retryable"] as? Bool==true,"Native eligible deferred attempt lost Retry")
        await store.retryBotRoomEvent(eventID:"retry-event",taskID:"retry-task",memberID:"member-a",generation:9,room:roomAfter)
        try require(retries.isEmpty,"Old generation retry was admitted")
        try await wait("typed cancellation, failure details and native deferred Retry") {
            (try? await web.evaluateJavaScript("(()=>{const c=document.querySelector('[data-native-event-id=\"cancelled-old\"]'),f=document.querySelector('[data-native-event-id=\"failed-old\"]'),r=document.querySelector('[data-native-event-id=\"retry-event\"]');return !!c&&c.dataset.nativeTurnState==='cancelled'&&c.textContent.includes('已取消')&&!c.textContent.includes('member turn cancelled')&&!c.querySelector('details')&&!!f?.querySelector('[role=alert]')&&f.querySelector('details pre')?.textContent.includes('fixture raw diagnostic')&&r?.dataset.nativeTurnState==='deferred'&&!!r.querySelector('button')})()")) as? Bool==true
        }
        _ = try await web.evaluateJavaScript("document.querySelector('[data-native-event-id=\"retry-event\"] button').click();true")
        try await wait("actual Web Retry reaches native tuple") { retries.count==1 && store.botRoomRetryPending.isEmpty && generation==2 }
        try require(retries.count==1 && retries[0]["execution_generation"].integer==1,"Retry did not carry the original native attempt tuple")
        try await wait("fresh native snapshot after retry") { (try? await web.evaluateJavaScript("window.qaRoomSource?.items.find(x=>x.id==='retry-event')?.retryable===false")) as? Bool==true }
        _ = try await web.evaluateJavaScript("(()=>{const s=window.qaRoomSource;window.webkit.messageHandlers.sidebar.postMessage({action:'botRoomRetry',value:'retry-event',eventID:'retry-event',taskID:'retry-task',memberID:'member-a',executionGeneration:1,profile:s.profile,roomID:s.roomID,roomRevision:s.roomRevision,renderToken:s.renderToken});return true})()")
        try await Task.sleep(for:.milliseconds(80))
        try require(retries.count==1,"A fresh Web document replayed an old native execution generation")
        _ = try await web.evaluateJavaScript("(()=>{const s=window.qaRoomSource;window.webkit.messageHandlers.sidebar.postMessage({action:'viewportPosition',top:381,pinned:false,profile:s.profile,roomID:s.roomID,roomRevision:s.roomRevision,renderToken:s.renderToken});return true})()")
        try await wait("real room viewport bridge") { (store.botRoomSurfaceSnapshot()["viewport"] as? [String:Any])?["top"] as? Double == 381 }
        store.openBotRoom(other)
        try require(store.botRoomSurfaceSnapshot()["viewport"] == nil,"Another room inherited the reading position")
        store.openBotRoom(rid)
        try require((store.botRoomSurfaceSnapshot()["viewport"] as? [String:Any])?["top"] as? Double == 381,"Returning to a room lost the saved reading position")
        window.setContentSize(.init(width:1120,height:780));store.showBotRoomInspector(store.activeBotRoom!)
        try await Task.sleep(for:.milliseconds(200))
        let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!;host.cacheDisplay(in:host.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("room-right-inspector.png"))
        let report:[String:Any]=["groupTitleOpensRightInspector":true,"memberDetailsPreserveGroupDraft":true,"narrowRetainsSelection":true,"closeRetiresActions":true,"stalePresentationAndRevisionRejected":true,"oldStopCannotCancelNewGeneration":true,"nativeStopProjection":true,"exactRetryTuple":true,"rawCancellationNotUsedForState":true,"realModelUsed":false,"realWorkStopped":false]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("room-inspector.json"))
        print("PASS: real RootView group/member right inspector, width/close/A-B-A ownership, preserved group drafts, exact current-work Stop and native deferred retry tuple (controlled native transport)")
    }
}

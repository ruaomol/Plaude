import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Presentation and stale-action checks only. Real profiles/model execution
/// are independently exercised by Scripts/check-bot-mode.py.
@main struct BotModeChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let suite = "plaude.bot-ui." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let folder = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Artifacts/bot-clawd-1.0.1/mode")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let index = folder.appendingPathComponent(suite + ".json")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        func json(_ text: String) throws -> JSON { try JSONDecoder().decode(JSON.self, from: Data(text.utf8)) }
        let approval = try json("""
        {"kind":"approval","member_id":"clx-ui-b","task_id":"native-task-b","execution_generation":7,"request_id":"original-native-approval-42","approval":{"description":"Write the requested page","choices":["once","deny"]}}
        """)
        var source = try json(#"""
        {"bots":[
          {"id":"clx-ui-a","name":"Plaude","role":"团队协调","instructions":"Coordinate real work.","sessionID":"fixture-bot-a","workspace":"/tmp","revision":"rev-a"},
          {"id":"clx-ui-b","name":"小橙","role":"设计与前端","instructions":"Build accessible interfaces.","sessionID":"fixture-bot-b","workspace":"/tmp","revision":"rev-b","avatarShape":"triangle","avatarColor":"sage"}],
        "rooms":[{"id":"clx-00000000000000000000000000000001","name":"闹钟网页","memberIDs":["clx-ui-a","clx-ui-b"],"leadID":"clx-ui-a","revision":"3"}],
        "tasks":[{"id":"native-task-b","roomID":"clx-00000000000000000000000000000001","targetID":"clx-ui-b","status":"running","executionGeneration":7}],
        "activity":[],"retiredSessionIDs":[],
        "roomLogs":{"clx-00000000000000000000000000000001":{"events":[
          {"event_id":"ui-user-1","kind":"message.user","payload":{"text":"做一个闹钟网页，请你们分工完成。"}},
          {"event_id":"ui-reply-2","kind":"message.member","payload":{"member_id":"clx-ui-a","text":"@clx-ui-b 请负责界面与键盘操作，我来检查定时与提醒逻辑。"}},
          {"event_id":"ui-reply-3","kind":"message.member","payload":{"member_id":"clx-ui-b","text":"已完成页面。\n\n| 项目 | 结果 |\n| --- | --- |\n| 键盘操作 | 支持 |\n| 时间输入 | 支持 |\n\n```js\nconst alarm = new Date();\n```"}}]}},
        "roomStates":{"clx-00000000000000000000000000000001":{"driver_status":{"working":true,"pending_actions":[]}}}}
        """#)
        var requests: [[String: JSON]] = [], failCreate = true, createIDs: [String] = [], failSend = true
        var suspendList = false
        var releaseList: CheckedContinuation<Void, Never>?
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        store.botTransport = { params in
            requests.append(params)
            switch params["action"]?.string {
            case "list":
                let snapshot = source
                if suspendList {
                    suspendList = false
                    await withCheckedContinuation { releaseList = $0 }
                }
                return snapshot
            case "update":
                var rows = source["bots"].array
                if let i = rows.firstIndex(where: { $0["id"] == params["bot_id"] }), case .object(var row) = rows[i] {
                    precondition(row["revision"] == params["revision"], "Pinning lost its original profile revision")
                    if let pinned = params["pinned"] { row["pinned"] = pinned }
                    row["revision"] = .string(row["revision"]!.string + "-updated"); rows[i] = .object(row)
                    if case .object(var catalog) = source { catalog["bots"] = .array(rows); source = .object(catalog) }
                    row["sessionID"] = nil
                    return .object(["bot": .object(row)])
                }
                return .object([:])
            case "create":
                createIDs.append(params["request_id"]!.string)
                if failCreate { throw RPCError("Probe lost acknowledgement") }
                return try json(#"{"bot":{"id":"receipt-ui-test-id","name":"同一个请求","sessionID":"receipt-ui-test-session","revision":"fixture-created","workspace":"/tmp"}}"#)
            case "message":
                if failSend { throw RPCError("Probe rejected admission") }
                return .object(["accepted": .bool(true), "client_event_id": params["request_id"] ?? .null])
            default: return .object([:])
            }
        }
        store.isConnected = true; store.mode = .bot; store.page = .botTeam
        await store.refreshBotTeam()
        precondition(store.activeCoworkers.count == 2 && store.botIsWorking(store.activeCoworkers[1]))
        // Real Pi deferred dispatch leaves the wrapper in ACP. It must
        // still project the concrete colleague and require a native ACK.
        var deferred = TranscriptItem(kind: .tool, title: "tool_call: message_agent", status: "in_progress",
            input: try json(#"{"calls":[{"name":"message_agent","arguments":{"target":"clx-ui-b","message":"请检查闹钟。"}}]}"#))
        let deferredPending = BotCollaborationPresentation.widget(deferred, bots: store.activeCoworkers, source: "clx-ui-a", links: [])!
        precondition(deferredPending["pending"] == .bool(true) && deferredPending["members"].array.first?["id"].string == "clx-ui-b")
        deferred.status = "completed"
        let withoutACK = BotCollaborationPresentation.widget(deferred, bots: store.activeCoworkers, source: "clx-ui-a", links: [])!
        precondition(withoutACK["acknowledged"] == .bool(false) && withoutACK["label"].string == "未收到同事操作回执")
        deferred.content = [.object(["type": .string("content"), "content": .object(["type": .string("text"), "text": .string(#"{"status":"queued","delivery_id":"deferred-native-id"}"#)])])]
        let withACK = BotCollaborationPresentation.widget(deferred, bots: store.activeCoworkers, source: "clx-ui-a", links: [])!
        precondition(withACK["acknowledged"] == .bool(true) && withACK["label"].string == "已发消息给" && withACK["deliveryID"].string == "deferred-native-id")
        deferred.input = try json(#"{"calls":[{"name":"message_agent","arguments":{}},{"name":"bot_team","arguments":{"action":"list"}}]}"#)
        precondition(BotCollaborationPresentation.widget(deferred, bots: store.activeCoworkers, source: "clx-ui-a", links: []) == nil, "A batch was falsely attributed to one colleague")
        var hostedSend = TranscriptItem(kind: .tool, title: "bot_team", status: "completed",
            input: try json(#"{"action":"group","room_id":"native-room"}"#))
        hostedSend.botToolReceipt = try json(#"{"tool":"bot_team","action":"group","eventRoomID":"native-room","eventID":"native-event"}"#)
        let roomACK = BotCollaborationPresentation.widget(hostedSend, bots: store.activeCoworkers, source: "clx-ui-a", links: [])!
        precondition(roomACK["acknowledged"] == .bool(true) && roomACK["label"].string == "已发消息到群聊" && roomACK["receiptID"].string == "room:native-event")
        hostedSend.input = try json(#"{"action":"group","room_id":"a-different-room"}"#)
        precondition(BotCollaborationPresentation.widget(hostedSend, bots: store.activeCoworkers, source: "clx-ui-a", links: [])?["acknowledged"] == .bool(false))
        var delayedDM = TranscriptItem(kind: .tool, title: "message_agent", status: "failed",
            input: try json(#"{"target":"clx-ui-b"}"#))
        delayedDM.botToolReceipt = try json(#"{"tool":"message_agent","action":"message","status":"ambiguous","deliveryID":"late-id","failed":true}"#)
        let foreignReceipt = try json(#"{"id":"late-id","status":"settled","sourceID":"not-the-sender","targetID":"clx-ui-b"}"#)
        let nativeReceipt = try json(#"{"id":"late-id","status":"settled","sourceID":"clx-ui-a","targetID":"clx-ui-b","hasReply":true}"#)
        precondition(BotCollaborationPresentation.widget(delayedDM, bots: store.activeCoworkers, source: "clx-ui-a", links: [foreignReceipt])?["ambiguous"] == .bool(true))
        precondition(BotCollaborationPresentation.widget(delayedDM, bots: store.activeCoworkers, source: "clx-ui-a", links: [nativeReceipt])?["label"].string == "已收到同事回复")
        _ = await store.createBot(name: "同一个请求", role: "测试", instructions: "")
        failCreate = false
        suspendList = true
        let poll = Task { await store.refreshBotTeam() }
        while releaseList == nil { await Task.yield() }
        let created = await store.createBotIdentity(name: "同一个请求", role: "测试", instructions: "", avatarShape: "none", avatarColor: "clay")
        precondition(created == "receipt-ui-test-id" && store.activeCoworkers.contains { $0.id == created }, "New identity required a later roster read")
        releaseList?.resume(); releaseList = nil
        await poll.value
        precondition(store.activeCoworkers.contains { $0.id == created }, "An older list erased the committed identity")
        await store.refreshBotTeam()
        precondition(createIDs.count == 2 && createIDs[0] == createIDs[1], "A lost creation ACK generated another native identity")
        store.botError = nil
        let prefs = InterfacePreferences(defaults: defaults); prefs.desktopClawdEnabled = false; prefs.clawdSounds = false; prefs.clawdVoice = false; prefs.motion = "reduced"; prefs.appearance = "light"
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1120, height: 780), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.title = "Isolated Bot UI checks"; window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil); store.shutdown() }
        @MainActor func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        @MainActor func axValue(_ node: NSObject, _ key: String) -> Any? { node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) : nil }
        @MainActor func axNodes(_ object: Any) -> [NSObject] {
            guard let node = object as? NSObject else { return [] }
            return [node] + (((axValue(node, "accessibilityChildren") ?? node.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap(axNodes)
        }
        @MainActor func wait(line: Int = #line, _ check: () async throws -> Bool) async throws {
            for _ in 0..<160 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(35)) }
            let state = try? await web("sidebar.html")?.evaluateJavaScript("({mode:document.querySelector('.workspace-sidebar')?.dataset.workspace,reduced:document.documentElement.dataset.reducedMotion,tools:[...document.querySelectorAll('.bot-rail-tools button')].map(e=>({label:e.getAttribute('aria-label'),disabled:e.disabled,rect:e.getBoundingClientRect().toJSON()})),pins:document.querySelectorAll('[data-pinned]').length})")
            throw RPCError("Bot UI did not reach its expected state at line \(line); menu=\(String(describing: store.referenceMenu?.rowID)), settings=\(store.showSettings), UI=\(String(describing:state))")
        }
        @MainActor func web(_ name: String) -> WKWebView? { descendants(host).compactMap { $0 as? WKWebView }.first { $0.url?.lastPathComponent == name } }
        try await wait { guard let view = web("sidebar.html") else { return false }; return (try await view.evaluateJavaScript("!!document.querySelector('.bot-nav')")) as? Bool == true }
        let sidebar = web("sidebar.html")!
        let navigation = try await sidebar.evaluateJavaScript("({modes:[...document.querySelectorAll('[role=radio]')].map(e=>e.textContent.trim()),contacts:document.querySelectorAll('.bot-rail [data-agent-id]').length,account:!!document.querySelector('.bot-rail [aria-label=账户菜单]'),settings:!!document.querySelector('.bot-rail-footer [aria-label=设置]'),overflow:document.documentElement.scrollWidth>innerWidth+1,glyphs:[...document.querySelectorAll('[data-cds=Icon]')].every(e=>e.textContent.trim().length>0)})") as! [String: Any]
        precondition(navigation["contacts"] as? Int == 3 && navigation["account"] as? Bool == false && navigation["settings"] as? Bool == true && navigation["overflow"] as? Bool == false && navigation["glyphs"] as? Bool == true, "Original rail/navigation glyphs failed: \(navigation)")
        @MainActor func capture(_ name: String) async throws {
            host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(300))
            if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
            }
        }
        try await capture("team-light")
        let contactCards = axNodes(host).filter { (axValue($0, "accessibilityIdentifier") as? String ?? "").hasPrefix("bot-card-") }
        let roomCards = axNodes(host).filter { (axValue($0, "accessibilityIdentifier") as? String ?? "").hasPrefix("bot-room-card-") }
        @MainActor func cardRect(_ node: NSObject) -> NSRect { (axValue(node, "accessibilityFrame") as? NSValue)?.rectValue ?? .zero }
        precondition(contactCards.count == 2 && roomCards.count == 1, "The real team cards lost their native button identities")
        let contactRect = cardRect(contactCards[0]), roomRect = cardRect(roomCards[0])
        precondition(contactRect.width > 200 && abs(contactRect.width-roomRect.width) < 1 && abs(contactRect.height-roomRect.height) < 1, "Coworker and room cards use different layout rhythms: \(contactRect), \(roomRect)")
        let teamCards: [String: Any] = ["coworkers": contactCards.count, "rooms": roomCards.count, "contactWidth": contactRect.width, "roomWidth": roomRect.width, "contactHeight": contactRect.height, "roomHeight": roomRect.height]
        let roster = try await sidebar.evaluateJavaScript("(()=>{const row=document.querySelector('[data-bot-row-id=clx-ui-a]'),button=row.querySelector('.sand-agent-item'),r=button.getBoundingClientRect();return {pulses:document.querySelectorAll('.bot-nav-active,.sand-agent-item__corner-ring,.sand-agent-item__corner-dot').length,rail:!!document.querySelector('.bot-rail'),width:document.querySelector('.bot-rail').getBoundingClientRect().width,tileWidth:r.width,tileHeight:r.height,name:button.getAttribute('aria-label'),help:button.title,menu:!!row.querySelector('[data-row-action]'),overflow:document.documentElement.scrollWidth>innerWidth+1}})()") as! [String: Any]
        precondition(roster["pulses"] as? Int == 0 && roster["rail"] as? Bool == true && roster["width"] as? Int == 88 && abs((roster["tileWidth"] as? Double ?? 0)-54)<0.5 && abs((roster["tileHeight"] as? Double ?? 0)-54)<0.5 && roster["name"] as? String == "Plaude" && (roster["help"] as? String ?? "").isEmpty && roster["menu"] as? Bool == true && roster["overflow"] as? Bool == false, "Compact Bot rail lost its original geometry or native identities: \(roster)")
        let tools = try await sidebar.evaluateJavaScript("(()=>{const tools=document.querySelector('.bot-rail-tools').getBoundingClientRect(),row=document.querySelector('[data-agent-id]').getBoundingClientRect(),settings=document.querySelector('.bot-rail-settings').getBoundingClientRect();return {top:tools.top,firstContact:row.top,settings:settings.top,height:innerHeight,buttons:document.querySelectorAll('.bot-rail-tools button').length}})()") as! [String: Any]
        precondition(tools["buttons"] as? Int == 2 && (tools["top"] as! Double) < (tools["firstContact"] as! Double) && (tools["settings"] as! Double) > (tools["height"] as! Double)-60, "Primary actions or settings moved out of their shared positions: \(tools)")
        let focusRoute = try await sidebar.evaluateJavaScript("(()=>{const first=document.querySelector('[data-agent-id]');first.focus({preventScroll:true});const route=[];for(const key of ['ArrowDown','End','Home']){document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}));route.push(document.activeElement.dataset.agentId)}return route})()") as! [String]
        precondition(focusRoute == ["clx-ui-b", "room:" + store.botRooms[0].id, "clx-ui-a"], "Original Grok rail keyboard route failed: \(focusRoute)")
        _ = try await sidebar.evaluateJavaScript("document.querySelector('.bot-rail-tools button').click();true")
        try await wait { store.referenceMenu?.rowID == "bot-rail:create" }
        precondition(store.referenceMenu!.items.filter { !$0.separator }.map(\.id) == ["colleague", "group"])
        store.referenceMenu = nil
        _ = try await sidebar.evaluateJavaScript("document.querySelector('.bot-rail-tools button:nth-of-type(2)').click();true")
        try await wait { store.referenceMenu?.rowID == "bot-rail:browse" }
        precondition(store.referenceMenu!.items.contains { $0.id == "home" } && store.referenceMenu!.items.contains { $0.id == "search" })
        store.referenceMenu = nil
        _ = try await sidebar.evaluateJavaScript("document.querySelector('.bot-rail-settings').click();true")
        try await wait { store.referenceMenu?.kind == "account" && store.showAccountMenu }
        precondition(!store.showSettings, "The settings gear bypassed the shared Plaude menu")
        var settingsMenu: WKWebView?
        try await wait {
            for candidate in descendants(host).compactMap({ $0 as? WKWebView }) where candidate !== sidebar {
                if (try? await candidate.evaluateJavaScript("!!document.querySelector('[role=menu]') && ['设置','语言','了解更多','键盘快捷键'].every(t=>document.body.textContent.includes(t))")) as? Bool == true { settingsMenu = candidate; return true }
            }
            return false
        }
        _ = try await settingsMenu!.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].find(e=>e.textContent.includes('设置')).click();true")
        try await wait { store.showSettings }
        store.showSettings = false
        try await Task.sleep(for: .milliseconds(320))
        window.setContentSize(.init(width: 650, height: 500)); try await capture("team-compact")
        window.setContentSize(.init(width: 1120, height: 780))
        // Coworkers and rooms use the installed CDS menu, with native target
        // identities. A WebKit reload menu must never be the Bot context menu.
        @MainActor func openContext(_ id: String) async throws -> WKWebView {
            _ = try await sidebar.evaluateJavaScript("(()=>{const row=document.querySelector('[data-bot-row-id=\"\(id)\"]'),r=row.getBoundingClientRect();row.dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true,clientX:r.left+24,clientY:r.top+12}));return true})()")
            try await wait { store.referenceMenu?.rowID == id }
            var result: WKWebView?
            try await wait {
                for candidate in descendants(host).compactMap({ $0 as? WKWebView }) {
                    if (try? await candidate.evaluateJavaScript("!!document.querySelector('[role=menuitem]')")) as? Bool == true { result = candidate; return true }
                }
                return false
            }
            return result!
        }
        // Real native pin actions reorganize one keyed roster. The SVG and
        // target identity survive moving into/out of the top pinned region.
        prefs.motion = "system"
        try await wait { (try await sidebar.evaluateJavaScript("document.documentElement.dataset.reducedMotion==='false'")) as? Bool == true }
        _ = try await sidebar.evaluateJavaScript("window.pinSvg=document.querySelector('[data-bot-row-id=clx-ui-a] .bot-rail-figure svg');true")
        for id in ["clx-ui-a", "clx-ui-b"] {
            let menu = try await openContext(id)
            _ = try await menu.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].find(e=>e.textContent.includes('置顶')&&!e.textContent.includes('取消')).click();true")
            try await wait { store.activeCoworkers.first(where: { $0.id == id })?.pinned == true }
        }
        try await wait { (try await sidebar.evaluateJavaScript("document.querySelectorAll('[data-rail-section=pinned]').length===2")) as? Bool == true }
        try await Task.sleep(for: .milliseconds(500))
        let pins = try await sidebar.evaluateJavaScript("(()=>{const rows=[...document.querySelectorAll('[data-rail-section=pinned]')],rects=rows.map(e=>e.getBoundingClientRect()),all=[...document.querySelectorAll('[data-agent-id]')].map(e=>e.dataset.agentId),paint=document.createElement('span');paint.hidden=true;paint.style.backgroundColor='var(--plaude-sidebar-material)';document.querySelector('.workspace-sidebar').append(paint);const resolvedSharedPaint=getComputedStyle(paint).backgroundColor;paint.remove();return {count:rows.length,first:rects[0].top,step:rects[1].top-rects[0].top,width:rects[0].width,unique:new Set(all).size===all.length,sameSvg:pinSvg===document.querySelector('[data-bot-row-id=clx-ui-a] .bot-rail-figure svg'),placeholder:!!document.querySelector('.bot-rail-home'),background:getComputedStyle(document.querySelector('.workspace-sidebar-stage')).backgroundColor,sharedBackground:getComputedStyle(document.documentElement).getPropertyValue('--plaude-sidebar-material').trim(),resolvedSharedPaint,ownPaint:getComputedStyle(document.querySelector('.bot-rail')).backgroundColor}})()") as! [String: Any]
        let sharedPaint = pins["resolvedSharedPaint"] as? String, ownPaint = pins["ownPaint"] as? String
        precondition(pins["count"] as? Int == 2 && abs((pins["first"] as! Double)-54)<1 && abs((pins["step"] as! Double)-62)<1 && pins["unique"] as? Bool == true && pins["sameSvg"] as? Bool == true && pins["placeholder"] as? Bool == false && pins["background"] as? String == sharedPaint && (ownPaint == "rgba(0, 0, 0, 0)" || ownPaint == sharedPaint), "Pinned colleagues or shared material failed: \(pins)")
        try await capture("rail-multiple-pinned")
        let unpin = try await openContext("clx-ui-a")
        _ = try await sidebar.evaluateJavaScript("window.pinTrail=[];window.recordPin=true;requestAnimationFrame(function tick(){const e=document.querySelector('[data-bot-row-id=clx-ui-a]');pinTrail.push({top:e.getBoundingClientRect().top,section:e.dataset.railSection,transform:e.style.transform,reduced:document.documentElement.dataset.reducedMotion});if(recordPin)requestAnimationFrame(tick)});true")
        _ = try await unpin.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].find(e=>e.textContent.includes('取消置顶')).click();true")
        try await wait { (try await sidebar.evaluateJavaScript("document.querySelector('[data-bot-row-id=clx-ui-a]').dataset.railSection==='coworker'")) as? Bool == true }
        var pinFrames: [Double] = []
        for _ in 0..<14 {
            pinFrames.append(try await sidebar.evaluateJavaScript("document.querySelector('[data-bot-row-id=clx-ui-a]').getBoundingClientRect().top") as! Double)
            try await Task.sleep(for: .milliseconds(20))
        }
        let pinTrail = try await sidebar.evaluateJavaScript("window.recordPin=false;pinTrail") as! [[String: Any]]
        let visualPositions = Set(pinTrail.compactMap { ($0["top"] as? Double).map { Int($0.rounded()) } })
        precondition(visualPositions.count > 2, "Unpinning jumped instead of carrying the original avatar: \(pinTrail)")
        let retainedPinSvg = try await sidebar.evaluateJavaScript("pinSvg===document.querySelector('[data-bot-row-id=clx-ui-a] .bot-rail-figure svg')") as? Bool
        precondition(retainedPinSvg == true)
        let lastPin = try await openContext("clx-ui-b")
        _ = try await lastPin.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].find(e=>e.textContent.includes('取消置顶')).click();true")
        try await wait { !store.activeCoworkers.contains(where: \.pinned) }
        try await wait { (try await sidebar.evaluateJavaScript("!document.querySelector('[data-rail-divider=pinned-divider]')")) as? Bool == true }
        prefs.motion = "reduced"
        let pinEvidence: [String: Any] = ["multiple": pins, "unpinFrames": pinFrames, "visualFrames": pinTrail, "originalRevision": true, "oneAvatarPerColleague": true]
        try JSONSerialization.data(withJSONObject: pinEvidence, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("rail-pinning.json"))
        let coworkerMenu = try await openContext("clx-ui-a")
        precondition(store.referenceMenu!.items.contains { $0.id == "pin" } && store.referenceMenu!.items.contains { $0.id == "delete" })
        try await capture("coworker-context-menu")
        _ = try await coworkerMenu.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].find(e=>e.textContent.includes('重命名')).click();true")
        try await wait { store.confirmation?.field?.value == "Plaude" }
        store.cancelConfirmation(); try await Task.sleep(for: .milliseconds(320))
        _ = try await sidebar.evaluateJavaScript("document.querySelector('[data-bot-row-id=clx-ui-a] [data-row-action]').click();true")
        try await wait { store.referenceMenu?.rowID == "clx-ui-a" }
        store.referenceMenu = nil
        let roomMenu = try await openContext(store.botRooms[0].id)
        precondition(store.referenceMenu!.items.contains { $0.id == "disband" } && store.referenceMenu!.items.contains { $0.id == "stop" })
        try await capture("room-context-menu")
        _ = try await roomMenu.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].find(e=>e.textContent.includes('重命名')).click();true")
        try await wait { store.confirmation?.field?.value == "闹钟网页" }
        store.cancelConfirmation(); try await Task.sleep(for: .milliseconds(320))
        store.openBotRoom(store.botRooms[0].id)
        try await wait { guard let view = web("bot-room.html") else { return false }; return (try await view.evaluateJavaScript("document.querySelectorAll('[data-message-id]').length")) as? Int == 3 }
        let roomWeb = web("bot-room.html")!
        let markdown = try await roomWeb.evaluateJavaScript("({table:!!document.querySelector('table'),code:!!document.querySelector('pre'),overflow:document.documentElement.scrollWidth>innerWidth+1})") as! [String: Bool]
        precondition(markdown["table"] == true && markdown["code"] == true && markdown["overflow"] == false)
        store.draft = "保留我的群聊草稿"
        func modelButton() -> NSObject? {
            axNodes(host).first { axValue($0, "accessibilityIdentifier") as? String == "bot.composer.model" }
        }
        try await wait { modelButton() != nil }
        precondition((modelButton() as AnyObject?)?.accessibilityPerformPress?() == true)
        try await wait { store.botInspectorVisible && store.botInspectorRoomTarget?.id == store.botRoomID }
        precondition(store.sessionID == nil && !store.showModelPicker && store.draft == "保留我的群聊草稿",
                     "The room model button created a Chat session or changed the draft")
        store.botInspectorVisible = false
        await store.send()
        precondition(store.draft == "保留我的群聊草稿" && store.botError != nil, "Rejected native admission discarded the draft")
        let firstSend = requests.last { $0["action"]?.string == "message" }!["request_id"]
        failSend = false; await store.send()
        precondition(store.draft.isEmpty && requests.last { $0["action"]?.string == "message" }!["request_id"] == firstSend)
        // Match the exact native request, task and generation. An old button
        // must never answer a newer approval for the same coworker.
        if case .object(var root) = source, case .object(var states) = root["roomStates"], case .object(var room) = states[store.botRooms[0].id] {
            room["driver_status"] = .object(["working": .bool(true), "pending_actions": .array([approval])])
            states[store.botRooms[0].id] = .object(room); root["roomStates"] = .object(states); source = .object(root)
        }
        await store.refreshBotTeam(); await store.answerBotRoomApproval(approval, allow: true)
        let answered = requests.last { $0["action"]?.string == "approve" }!
        precondition(answered["request_id"]?.string == "original-native-approval-42" && answered["execution_generation"]?.integer == 7)
        let before = requests.count
        await store.answerBotRoomApproval(.object(["task_id": .string("stale")]), allow: true)
        precondition(requests.count == before)
        try await capture("room-light")
        prefs.appearance = "dark"; try await capture("room-dark")
        window.setContentSize(.init(width: 650, height: 420)); host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        let editors = descendants(host).compactMap { $0 as? ComposerTextView }
        precondition(!editors.isEmpty && editors.allSatisfy { host.bounds.insetBy(dx: -1, dy: -1).contains($0.convert($0.bounds, to: host)) }, "Narrow Bot composer escaped its viewport")
        let editor = editors[0], point = editor.convert(NSPoint(x: 12, y: editor.bounds.midY), to: nil), frameView = host.superview!
        var hit = frameView.hitTest(frameView.convert(point, from: nil)), reachesEditor = false
        while let node = hit { if node === editor { reachesEditor = true; break }; hit = node.superview }
        precondition(reachesEditor, "The transparent shared titlebar area blocked the Bot editor below it")
        try await capture("room-compact")
        // Pinned pets are native windows, and calls hide every coworker.
        precondition(store.activeCoworkers.allSatisfy { bot in !store.botMenuItems(bot.id).contains { $0.id == "desktop" } })
        precondition(!NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix("PlaudeBotPet.") == true })
        // Feed original ACP events into the production transcript, then click
        // a trusted inline identity. These are presentation fixtures only.
        window.setContentSize(.init(width: 1120, height: 780)); prefs.appearance = "light"; prefs.motion = "system"; window.orderFront(nil)
        store.newConversation(.bot); store.sessionID = "fixture-bot-b"; store.sessionTitle = "小橙"
        store.transcript = Transcript(); store.transcript.user("检查闹钟页面。")
        store.transcript.items.append(.init(kind: .assistant, text: "键盘与时间输入已检查。"))
        store.newConversation(.bot); store.sessionID = "fixture-bot-a"; store.sessionTitle = "Plaude"; store.page = .conversation
        store.transcript = Transcript(); store.transcript.user("请和小橙一起检查闹钟。")
        store.transcript.apply(try json(#"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"我来联系小橙，一起检查。"}}"#))
        store.transcript.apply(try json(#"{"sessionUpdate":"tool_call","toolCallId":"native-ui-message-42","title":"tool_call: message_agent","status":"in_progress","rawInput":{"calls":[{"name":"message_agent","arguments":{"target":"clx-ui-b","message":"请检查闹钟。"}}]}}"#))
        store.isRunning = true
        try await wait { guard let view = web("bot-chat.html") else { return false }; return (try await view.evaluateJavaScript("!!document.querySelector('.bot-collaboration.is-pending')")) as? Bool == true }
        try await wait { guard let view = web("bot-chat.html") else { return false }; return (try await view.evaluateJavaScript("!!document.querySelector('[data-live-actor=working] .bot-working-avatar[data-bot-id=clx-ui-a]')")) as? Bool == true }
        _ = try await web("bot-chat.html")!.evaluateJavaScript("window.fixtureLivingActor=document.querySelector('.bot-live-actor .bot-avatar svg');true")
        try await capture("collaboration-contacting")
        let dmResult = try json(#"{"sessionUpdate":"tool_call_update","toolCallId":"native-ui-message-42","status":"completed","content":[{"type":"content","content":{"type":"text","text":"tool_call result\n- **status:** queued"}}],"_meta":{"plaude":{"botToolReceipt":{"tool":"message_agent","action":"message","status":"queued","deliveryID":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}}}}"#)
        store.transcript.apply(dmResult)
        store.transcript.apply(try json(#"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"已交给 @clx-ui-b；Plaude 继续核对定时逻辑。"}}"#))
        let chat = web("bot-chat.html")!
        try await wait { (try await chat.evaluateJavaScript("document.querySelectorAll('.bot-exchange [data-bot-id=clx-ui-b]').length===1 && !document.querySelector('.bot-collaboration.is-pending')")) as? Bool == true }
        let collaboration = try await chat.evaluateJavaScript("({bubble:!!document.querySelector('.sand-message[data-role=assistant]'),dedicatedRenderer:!!document.querySelector('.bot-thread')&&!document.querySelector('.conversation-turn,.turn-mark-persistent'),sameLivingActor:window.fixtureLivingActor===document.querySelector('.bot-live-actor .bot-avatar svg'),queueLabel:document.querySelector('.bot-exchange').dataset.botExchangePhase,mentions:[...document.querySelectorAll('.bot-mention,.bot-recipient-chip')].map(e=>e.textContent),rawProfileVisible:document.querySelector('.sand-message[data-role=assistant]:last-of-type')?.textContent.includes('@clx-ui-b')||false,overflow:document.documentElement.scrollWidth>innerWidth+1})") as! [String: Any]
        precondition(collaboration["bubble"] as? Bool == true && collaboration["rawProfileVisible"] as? Bool == false && collaboration["overflow"] as? Bool == false && collaboration["dedicatedRenderer"] as? Bool == true && collaboration["sameLivingActor"] as? Bool == true)
        precondition(collaboration["queueLabel"] as? String == "queued")
        try await capture("collaboration-queued")
        if case .object(var root) = source {
            root["links"] = .array([try json(#"{"id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","sourceID":"clx-ui-a","targetID":"clx-ui-b","kind":"message","status":"claimed"}"#)])
            source = .object(root)
        }
        await store.refreshBotTeam()
        try await wait { (try await chat.evaluateJavaScript("!!document.querySelector('[data-live-actor=working] .bot-working-avatar[data-bot-id=clx-ui-b]')")) as? Bool == true }
        try await capture("collaboration-rotating-coworker")
        // The queue ACK cannot produce a completed label; a native receipt can.
        if case .object(var root) = source {
            root["links"] = .array([try json(#"{"id":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","sourceID":"clx-ui-a","targetID":"clx-ui-b","kind":"message","status":"settled","hasReply":true}"#)])
            source = .object(root)
        }
        await store.refreshBotTeam()
        store.isRunning = false
        try await wait { (try await chat.evaluateJavaScript("!!document.querySelector('.bot-exchange[data-bot-exchange-phase=replied] [data-bot-exchange-open]')")) as? Bool == true }
        let mention = try await chat.evaluateJavaScript("(()=>{const e=document.querySelector('.sand-message[data-role=assistant] .bot-mention-inline');return {text:e.textContent,avatars:e.querySelectorAll('svg,.bot-avatar').length,tint:e.style.getPropertyValue('--bot-tint'),baseline:getComputedStyle(e).verticalAlign,handoffAvatars:document.querySelectorAll('.bot-exchange .bot-avatar').length}})()") as! [String: Any]
        precondition(mention["text"] as? String == "@小橙" && mention["avatars"] as? Int == 0 && mention["tint"] as? String == "#84987B" && mention["baseline"] as? String == "baseline" && (mention["handoffAvatars"] as? Int ?? 0) > 0)
        _ = try await chat.evaluateJavaScript("document.querySelector('.sand-message[data-role=assistant] .bot-mention-inline').click();true")
        try await wait { store.botPeekID == "clx-ui-b" && descendants(host).compactMap { $0 as? WKWebView }.filter { $0.url?.lastPathComponent == "bot-chat.html" }.count == 2 }
        try await wait {
            let views = descendants(host).compactMap { $0 as? WKWebView }.filter { $0.url?.lastPathComponent == "bot-chat.html" }
            guard views.count == 2 else { return false }
            for view in views { if (try await view.evaluateJavaScript("!!document.querySelector('.sand-message[data-role=assistant]')")) as? Bool != true { return false } }
            return true
        }
        let geometry = try await chat.evaluateJavaScript("(()=>{const lane=[...document.querySelectorAll('.bot-reply-lane')].at(-1),slot=lane.querySelector('.bot-actor-slot').getBoundingClientRect(),flow=lane.querySelector('.bot-reply-flow').getBoundingClientRect();return {avatarBaseline:Math.abs(slot.bottom-flow.bottom),selfMentions:lane.querySelectorAll('.sand-message[data-role=assistant] [data-bot-id=clx-ui-a]').length}})()") as! [String: Any]
        precondition((geometry["avatarBaseline"] as? Double ?? 99) <= 2 && geometry["selfMentions"] as? Int == 0, "Avatar drifted below its message: \(geometry)")
        let peek = descendants(host).compactMap { $0 as? WKWebView }.first { $0 !== chat && $0.url?.lastPathComponent == "bot-chat.html" }!
        let previewControls = try await peek.evaluateJavaScript("document.querySelectorAll('[aria-label=编辑消息],[aria-label=重新生成回复]').length") as? Int
        precondition(previewControls == 0, "A reading preview offered mutation controls")
        try await capture("collaboration-peek"); store.botPeekID = nil
        let chatHover = try await chat.evaluateJavaScript("(()=>{const figure=document.querySelector('.bot-live-actor .bot-avatar'),r=figure.getBoundingClientRect(),rig=figure.querySelector('[data-part=rig]');window.fixtureRig=rig.getAttribute('transform');figure.dispatchEvent(new PointerEvent('pointerenter'));return {hit:figure.contains(document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)),pointerEvents:getComputedStyle(figure).pointerEvents}})()") as! [String: Any]
        precondition(chatHover["hit"] as? Bool == true && chatHover["pointerEvents"] as? String == "auto", "The conversation avatar cannot receive pointer hover: \(chatHover)")
        try await wait { (try await chat.evaluateJavaScript("document.querySelector('.bot-live-actor [data-part=rig]').getAttribute('transform')!==window.fixtureRig")) as? Bool == true }
        _ = try await chat.evaluateJavaScript("document.querySelector('.bot-live-actor .bot-avatar').dispatchEvent(new PointerEvent('pointerleave'));true")
        try await wait { (try await chat.evaluateJavaScript("!document.querySelector('.bot-live-actor .bot-avatar').dataset.clawdAction")) as? Bool == true }
        // Reproduce the real second-turn regression: one existing portrait
        // hands off to the new reply; layout notifications cannot clone it or
        // abort its movement when reasoning and prose start arriving.
        let beforeLane = try await chat.evaluateJavaScript("document.querySelector('.bot-live-actor').dataset.liveLane") as! String
        _ = try await chat.evaluateJavaScript("window.fixtureHistoryLane=[...document.querySelectorAll('.bot-reply-lane')].at(-1);window.fixtureHistoryFlow=window.fixtureHistoryLane.querySelector('.bot-reply-flow');window.fixtureHistoryLeft=window.fixtureHistoryFlow.getBoundingClientRect().left;window.fixtureHistoryWidth=window.fixtureHistoryFlow.getBoundingClientRect().width;window.fixtureReceipt=window.fixtureHistoryFlow.querySelector('.bot-collaboration');window.fixtureReceiptLeft=window.fixtureReceipt.getBoundingClientRect().left;true")
        // Observe inside WebKit's display frames: native round trips and full
        // window screenshots can otherwise miss a short horizontal spring.
        _ = try await chat.evaluateJavaScript("window.fixtureHistoryAnimation=[];window.fixtureCaptureHistory=true;requestAnimationFrame(function sample(t){if(!window.fixtureCaptureHistory)return;if(window.fixtureHistoryLane.dataset.history==='true')window.fixtureHistoryAnimation.push({t,x:window.fixtureHistoryFlow.getBoundingClientRect().left-window.fixtureHistoryLeft});if(window.fixtureHistoryAnimation.length<120)requestAnimationFrame(sample)});true")
        store.transcript.user("创建一个同事。")
        store.isRunning = true
        try await wait { (try await chat.evaluateJavaScript("document.querySelector('.bot-live-actor').dataset.liveLane!==\"\(beforeLane)\" && document.querySelectorAll('.bot-actor-slot .bot-avatar').length===0")) as? Bool == true }
        var actorFrames: [[String: Any]] = []
        let handoffFrames = folder.appendingPathComponent("handoff-frames")
        try FileManager.default.createDirectory(at: handoffFrames, withIntermediateDirectories: true)
        for frame in 0..<20 {
            if frame == 2 { store.transcript.apply(try json(#"{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"检查当前同事与职责。"}}"#)) }
            if frame == 4 { store.transcript.apply(try json(#"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"我来安排这位同事的职责。"}}"#)) }
            if frame == 7 { store.transcript.apply(try json(#"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"\n\n确认后继续核对任务。"}}"#)) }
            try await Task.sleep(for: .milliseconds(20))
            let sample = try await chat.evaluateJavaScript("(()=>{const live=document.querySelector('.bot-live-actor'),slot=document.querySelector('.bot-reply-lane:last-of-type .bot-actor-slot'),a=live.getBoundingClientRect(),b=slot.getBoundingClientRect();return {y:a.y,target:b.y,error:Math.abs(a.y-b.y),copies:document.querySelectorAll('.bot-actor-slot .bot-avatar').length,sameSVG:window.fixtureLivingActor===live.querySelector('.bot-avatar svg'),historyX:window.fixtureHistoryFlow.getBoundingClientRect().left-window.fixtureHistoryLeft,sameHistory:window.fixtureHistoryLane.isConnected&&window.fixtureHistoryFlow===window.fixtureHistoryLane.querySelector('.bot-reply-flow'),history:window.fixtureHistoryLane.dataset.history}})()") as! [String: Any]
            precondition(sample["copies"] as? Int == 0 && sample["sameSVG"] as? Bool == true && sample["sameHistory"] as? Bool == true && sample["history"] as? String == "true")
            actorFrames.append(sample)
            if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: handoffFrames.appendingPathComponent(String(format: "%03d.png", frame)))
            }
        }
        store.isRunning = false
        try await wait { (try await chat.evaluateJavaScript("(()=>{const a=document.querySelector('.bot-live-actor').getBoundingClientRect(),b=document.querySelector('.bot-reply-lane:last-of-type .bot-actor-slot').getBoundingClientRect();return Math.abs(a.y-b.y)<1.2})()")) as? Bool == true }
        try await wait { (try await chat.evaluateJavaScript("Math.abs(window.fixtureHistoryFlow.getBoundingClientRect().left-window.fixtureHistoryLeft+12)<.3")) as? Bool == true }
        let historicalLayout = try await chat.evaluateJavaScript("(()=>{const lane=window.fixtureHistoryLane,flow=window.fixtureHistoryFlow,r=flow.getBoundingClientRect(),current=[...document.querySelectorAll('.bot-reply-lane')].at(-1),avatar=document.querySelector('.bot-live-actor').getBoundingClientRect(),slot=current.querySelector('.bot-actor-slot').getBoundingClientRect();return {offset:r.left-window.fixtureHistoryLeft,liveOffset:getComputedStyle(current).transform,sameFlow:flow===lane.querySelector('.bot-reply-flow'),widthChange:r.width-window.fixtureHistoryWidth,receiptOffset:window.fixtureReceipt.getBoundingClientRect().left-window.fixtureReceiptLeft,finalAvatarError:Math.abs(avatar.y-slot.y)}})()") as! [String: Any]
        precondition(abs(historicalLayout["widthChange"] as? Double ?? 99) < 0.3 && abs((historicalLayout["receiptOffset"] as? Double ?? 99) + 12) < 0.3, "Historical replies rewrapped or split the handoff receipt: \(historicalLayout)")
        let historyAnimation = try await chat.evaluateJavaScript("window.fixtureCaptureHistory=false;window.fixtureHistoryAnimation") as! [[String: Any]]
        let historyPositions = Set(historyAnimation.compactMap { $0["x"] as? Double }.map { ($0 * 10).rounded() })
        precondition(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || historyPositions.count >= 3, "A completed reply snapped left without intermediate positions: \(historyAnimation)")
        try await capture("second-turn-avatar-handoff")
        prefs.appearance = "light"; prefs.motion = "system"
        // An occluded WebKit view throttles display frames. Show this isolated
        // fixture briefly, without activating the app or taking keyboard focus.
        window.orderFront(nil)
        window.setContentSize(.init(width: 1120, height: 780)); store.page = .botTeam
        try await wait { (try await sidebar.evaluateJavaScript("!!document.querySelector('.workspace-mode .bot-mode-icon')")) as? Bool == true }
        _ = try await sidebar.evaluateJavaScript("window.fixtureModeControl=document.querySelector('.workspace-mode [role=radiogroup]'); window.fixtureModeButtons=[...document.querySelectorAll('.workspace-mode [role=radio]')]; true")
        var transitions: [[String: Any]] = []
        let frames = folder.appendingPathComponent("navigation-frames"); try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        for (index, mode) in [WorkspaceMode.chat, .code, .bot].enumerated() {
            // Click the actual original CDS control through the native bridge.
            _ = try await sidebar.evaluateJavaScript("window.fixtureModeButtons[\(index)].click(); true")
            try await wait { store.mode == mode }
            var mid: [String: Any] = [:]
            try await wait {
                guard let frame = try await sidebar.evaluateJavaScript("({sameControl:window.fixtureModeControl===document.querySelector('.workspace-mode [role=radiogroup]'),sameButtons:window.fixtureModeButtons.every(e=>e.isConnected),exiting:[...document.querySelectorAll('.workspace-sidebar-pane[inert]')].every(e=>e.getAttribute('aria-hidden')==='true'),opacity:[...document.querySelectorAll('.workspace-sidebar-pane:not([inert])')].map(e=>Number(getComputedStyle(e).opacity)),count:document.querySelectorAll('.workspace-mode [role=radio]').length})") as? [String: Any],
                      let opacity = frame["opacity"] as? [Double], opacity.contains(where: { $0 > 0 && $0 < 0.999 }) else { return false }
                mid = frame
                return true
            }
            precondition(mid["sameControl"] as? Bool == true && mid["sameButtons"] as? Bool == true && mid["exiting"] as? Bool == true && mid["count"] as? Int == 3, "Navigation rebuilt the mode control or left an outgoing page interactive")
            if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: frames.appendingPathComponent("\(index)-mid.png"))
            }
            try await wait { (try await sidebar.evaluateJavaScript("document.querySelectorAll('.workspace-sidebar-pane').length===1 && Number(getComputedStyle(document.querySelector('.workspace-sidebar-pane')).opacity)>.999")) as? Bool == true }
            transitions.append(["mode": mode.rawValue, "sample": mid])
            try await capture("mode-" + mode.rawValue.lowercased())
        }
        // Interrupted navigation converges to one live pane with no exit queue.
        store.switchMode(.code); try await Task.sleep(for: .milliseconds(35)); store.switchMode(.chat)
        try await Task.sleep(for: .milliseconds(35)); store.switchMode(.bot)
        try await wait { (try await sidebar.evaluateJavaScript("document.querySelectorAll('.workspace-sidebar-pane').length===1 && !!document.querySelector('.bot-nav')")) as? Bool == true }
        prefs.motion = "reduced"; store.switchMode(.chat)
        try await wait { (try await sidebar.evaluateJavaScript("document.documentElement.dataset.reducedMotion==='true' && document.querySelectorAll('.workspace-sidebar-pane').length===1 && getComputedStyle(document.querySelector('.workspace-sidebar-pane')).transform==='none'")) as? Bool == true }
        let result: [String: Any] = ["passed": true, "scope": "Presentation fixtures; real execution is separately recorded in live-model.json", "navigation": navigation, "rosterHoverLayout": roster, "teamCards": teamCards, "conversationAvatarHover": chatHover, "secondTurnAvatarFrames": actorFrames, "historicalLayout": historicalLayout, "historyAnimationFrames": historyAnimation, "coworkerAndRoomContextMenus": true, "inlineMention": mention, "avatarGeometry": geometry, "readOnlyPeekControls": true, "workspaceTransitions": transitions, "interruptedNavigation": true, "navigationReducedMotion": true, "collaboration": collaboration, "botAvatarReplacesStatusSpark": true, "multipleCoworkersRotate": true, "inlineConversationPeek": true, "receiptRequiredForReply": true, "markdown": markdown, "creationRetryIdentity": true, "failedSendDraft": true, "originalApprovalIdentity": true, "staleApprovalRejected": true, "narrowComposer": true, "desktopEntryRemoved": true]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("native-ui.json"))
        print("PASS: Bot navigation, real Markdown components, native composer, retries, original approval identities and removed desktop entry")
    }
}

import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct BotHomeRecipientChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }
        app.run()
    }
    @MainActor static func run() async throws {
        let output = URL(fileURLWithPath: "Artifacts/bot-home-recipient-picker", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let suite = "plaude.bot-home-recipient." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = output.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        var roomRevision = "r1", extraCount = 0
        store.botTransport = { fields in
            if fields["action"]?.string == "room_snapshot" { return .object([:]) }
            precondition(fields["action"]?.string == "list", "Selection performed a backend mutation")
            var bots: [JSON] = [
                .object(["id": .string("picker-a"), "name": .string("Plaude"), "sessionID": .string("picker-session-a"), "workspace": .string(output.path), "revision": .string("a1"), "avatarShape": .string("blob"), "avatarColor": .string("orange")]),
                .object(["id": .string("picker-b"), "name": .string("通助"), "sessionID": .string("picker-session-b"), "workspace": .string(output.path), "revision": .string("b1"), "avatarShape": .string("square"), "avatarColor": .string("sage")])]
            bots += (0..<extraCount).map { .object(["id": .string("extra-\($0)"), "name": .string("同事 \($0 + 1)"), "sessionID": .string("extra-session-\($0)"), "workspace": .string(output.path), "revision": .string("1")]) }
            return .object(["bots": .array(bots), "rooms": .array([.object(["id": .string("picker-room"), "name": .string("一起做点事"), "memberIDs": .array([.string("picker-a"), .string("picker-b")]), "revision": .string(roomRevision)])])])
        }
        store.isConnected = true; store.switchMode(.bot); store.setInterfaceLocale("zh-CN"); await store.refreshBotTeam(); store.prepareBotHome()
        let prefs = InterfacePreferences(defaults: defaults); prefs.desktopClawdEnabled = false; prefs.motion = "reduced"; prefs.appearance = "light"
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: .init(x: 20, y: 40, width: 1040, height: 760), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        let foreground = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        defer { store.referenceMenu = nil; window.orderOut(nil); if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options: []) } }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        func value(_ node: NSObject, _ key: String) -> Any? { node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) : nil }
        func nodes(_ object: Any) -> [NSObject] {
            guard let node = object as? NSObject else { return [] }
            return [node] + (((value(node, "accessibilityChildren") ?? node.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap(nodes)
        }
        func wait(_ name: String, _ check: () async throws -> Bool) async throws {
            for _ in 0..<240 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
            throw RPCError("Timed out: " + name)
        }
        try await wait("home editor") { all(host).compactMap { $0 as? ComposerTextView }.contains { $0.accessibilityIdentifier() == "bot-home-input" } }
        let editor = all(host).compactMap { $0 as? ComposerTextView }.first { $0.accessibilityIdentifier() == "bot-home-input" }!
        window.makeFirstResponder(editor); editor.insertText("保留正文与选择区", replacementRange: .init(location: 0, length: 0)); editor.setSelectedRange(.init(location: 2, length: 2))
        let selection = editor.selectedRange()
        func open() async throws -> WKWebView {
            guard let button = nodes(host).first(where: { value($0, "accessibilityIdentifier") as? String == "bot-home-recipient" }) else { throw RPCError("Recipient trigger missing") }
            precondition((button as AnyObject).accessibilityPerformPress?() == true)
            try await wait("native recipient request") { store.referenceMenu?.preferredSide == .top && store.referenceMenu?.label == "选择对话" }
            let requestID = store.referenceMenu!.id.uuidString
            var menu: WKWebView?
            try await wait("original recipient menu") {
                for web in all(host).compactMap({ $0 as? WKWebView }) {
                    if (try? await web.evaluateJavaScript("!!document.querySelector('[data-menu-id=\"\(requestID)\"]') && document.querySelectorAll('[data-menu-choice]').length>=3")) as? Bool == true { menu = web; return true }
                }; return false
            }
            precondition(store.referenceMenu?.preferredSide == .top)
            return menu!
        }
        func capture(_ web: WKWebView, _ name: String) async throws {
            try await Task.sleep(for: .milliseconds(220))
            let rect = try await web.evaluateJavaScript("(()=>{const r=document.querySelector('[role=menu]').getBoundingClientRect();return {x:r.x,y:r.y,width:r.width,height:r.height}})()") as! [String: Double]
            let config = WKSnapshotConfiguration(); config.rect = CGRect(x: rect["x"]! - 12, y: rect["y"]! - 12, width: rect["width"]! + 24, height: rect["height"]! + 24)
            let image = try await web.takeSnapshot(configuration: config)
            try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        var menu = try await open()
        let geometry = try await menu.evaluateJavaScript("""
        (()=>{const m=document.querySelector('[role=menu]'),t=document.querySelector('button[aria-label="选择对话"]'),r=m.getBoundingClientRect(),a=t.getBoundingClientRect();return {top:r.top,bottom:r.bottom,left:r.left,right:r.right,anchorTop:a.top,height:r.height,sections:[...document.querySelectorAll('[data-menu-section]')].map(e=>e.textContent),portraits:document.querySelectorAll('.menu-recipient-portrait svg').length,checked:document.querySelectorAll('[aria-checked=true][data-menu-choice]').length}})()
        """) as! [String: Any]
        precondition((geometry["bottom"] as! Double) <= (geometry["anchorTop"] as! Double) + 1 && (geometry["top"] as! Double) >= 0, "The picker did not open above its native anchor: \(geometry)")
        try await capture(menu, "picker-light")
        try JSONSerialization.data(withJSONObject: geometry, options: [.prettyPrinted]).write(to: output.appendingPathComponent("initial-geometry.json"))
        precondition(geometry["sections"] as? [String] == ["同事", "群聊"] && geometry["portraits"] as? Int == 3 && geometry["checked"] as? Int == 1, "Unexpected section/avatar/selection projection: \(geometry)")
        let autoSelected = try await menu.evaluateJavaScript("document.querySelector('[data-menu-choice=automatic]')?.getAttribute('aria-checked')==='true'") as? Bool
        precondition(store.botHomeTarget == .automatic && autoSelected == true)
        _ = try await menu.evaluateJavaScript("document.querySelector('[data-menu-choice=\"room:picker-room\"]').click();true")
        try await wait("selected room") { store.referenceMenu == nil && store.botHomeTarget == .room("picker-room") }
        precondition(store.botSetup.goal == "保留正文与选择区" && all(host).contains { $0 === editor } && editor.selectedRange() == selection && store.nativeMenuDepth == 0)
        menu = try await open()
        _ = try await menu.evaluateJavaScript("(()=>{const e=document.querySelector('[data-menu-choice=\"coworker:picker-a\"]');e.focus();e.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowDown',code:'ArrowDown',bubbles:true}));return true})()")
        try await wait("arrow skips section headings") { (try await menu.evaluateJavaScript("document.activeElement?.dataset.menuChoice==='coworker:picker-b'")) as? Bool == true }
        _ = try await menu.evaluateJavaScript("document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',code:'Enter',bubbles:true}));true")
        try await wait("keyboard selects colleague") { store.referenceMenu == nil && store.botHomeTarget == .coworker("picker-b") }
        menu = try await open(); roomRevision = "r2"; await store.refreshBotTeam()
        _ = try await menu.evaluateJavaScript("document.querySelector('[data-menu-choice=\"room:picker-room\"]').click();true")
        try await wait("stale room menu closes") { store.referenceMenu == nil }
        precondition(store.botHomeTarget == .coworker("picker-b") && store.botSetup.goal == "保留正文与选择区", "A stale room choice replaced the current recipient or draft")
        menu = try await open()
        _ = try await menu.evaluateJavaScript("document.querySelector('[data-menu-choice=automatic]').click();true")
        try await wait("automatic selected without mutation") { store.referenceMenu == nil && store.botHomeTarget == .automatic }
        precondition(store.botSetup.goal == "保留正文与选择区" && editor.selectedRange() == selection)
        prefs.appearance = "dark"; menu = try await open(); try await capture(menu, "picker-dark")
        _ = try await menu.evaluateJavaScript("document.activeElement?.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',code:'Escape',bubbles:true}));true")
        try await wait("Escape closes picker") { store.referenceMenu == nil && store.nativeMenuDepth == 0 }
        extraCount = 14; await store.refreshBotTeam(); window.setContentSize(.init(width: 650, height: 520)); host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100)); menu = try await open()
        try await capture(menu, "picker-compact-scroll")
        let compact = try await menu.evaluateJavaScript("(()=>{const e=document.querySelector('[role=menu]'),r=e.getBoundingClientRect(),scroller=[e,...e.querySelectorAll('*')].find(n=>n.clientHeight>0&&n.scrollHeight>n.clientHeight+1&&['auto','scroll'].includes(getComputedStyle(n).overflowY));return {height:r.height,top:r.top,left:r.left,right:r.right,bottom:r.bottom,windowWidth:innerWidth,windowHeight:innerHeight,scrollHeight:scroller?.scrollHeight||0,clientHeight:scroller?.clientHeight||0,maxHeight:parseFloat(getComputedStyle(e).maxHeight)||0,items:document.querySelectorAll('[data-menu-choice]').length}})()") as! [String: Double]
        try JSONSerialization.data(withJSONObject: compact, options: [.prettyPrinted]).write(to: output.appendingPathComponent("compact-geometry.json"))
        let bounded = compact["height"]! <= 321 && compact["scrollHeight"]! > compact["clientHeight"]! && compact["left"]! >= 0 && compact["right"]! <= compact["windowWidth"]! + 1 && compact["top"]! >= 0
        precondition(bounded, "A long recipient roster exceeded its viewport: \(compact)")
        let request = store.referenceMenu!.id.uuidString
        _ = try await menu.evaluateJavaScript("window.webkit.messageHandlers.sidebar.postMessage({action:'customMenuAction',value:'home-rooms',menuID:'\(request)'});true")
        try await Task.sleep(for: .milliseconds(50)); precondition(store.referenceMenu?.id.uuidString == request, "A section header was treated as an action")
        let report: [String: Any] = ["passed": true, "scope": "Real native trigger and original CDS Menu in WebKit; isolated roster, no model requests", "geometry": geometry, "upwardAnchor": true, "automaticDefaultAndSelectionNoMutation": true, "realAvatarsAndRoomMembers": true, "separateSections": true, "selectionRetainsEditorAndTextSelection": true, "keyboardAndEscape": true, "staleRevisionRejected": true, "headersNotActions": true, "boundedLongRoster": true]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("picker.json"))
        print("PASS: upward original Menu, real colleague/group avatars, sections, keyboard, retained editor, stale revisions and bounded scrolling")
    }
}

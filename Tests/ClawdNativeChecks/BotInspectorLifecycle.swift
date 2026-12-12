import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Exercise the actual RootView lifecycle, rather than a standalone inspector.
@main struct BotInspectorLifecycleChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; app.run()
    }
    @MainActor static func run() async throws {
        let out = URL(fileURLWithPath: "Artifacts/bot-clawd-1.0.1/inspector-lifecycle")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let suite = "bot-inspector-lifecycle-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = out.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        var mutations = 0
        store.botTransport = { fields in
            switch fields["action"]?.string {
            case "list": return .object(["bots": .array(["a", "b"].map { id in .object(["id": .string("life-" + id), "name": .string("同事 " + id), "role": .string("验收"), "sessionID": .string("life-session-" + id), "revision": .string(id), "workspace": .string(out.path)]) }), "rooms": .array([]), "tasks": .array([]), "activity": .array([])])
            case "memory": return .object(["memory": .object(["text": .string("仅用于验收的记忆"), "revision": .string("m1")])])
            case "appearance": mutations += 1; throw RPCError("Unexpected mutation")
            case "observe": return .object(["phase": .string("idle")])
            default: return .object([:])
            }
        }
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw RPCError(message) } }
        func wait(_ message: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<250 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(20)) }
            throw RPCError("Inspector lifecycle timed out: " + message)
        }
        store.isConnected = true; await store.refreshBotTeam()
        try require(!store.botInspectorVisible, "A new AppStore opened the inspector automatically")
        for id in ["a", "b"] {
            store.newConversation(.bot); store.sessionID = "life-session-" + id
            store.transcript.user("历史 " + id); store.draft = "中文草稿 " + id
        }
        store.newConversation(.bot)
        let prefs = InterfacePreferences(defaults: defaults); prefs.desktopClawdEnabled = false; prefs.motion = "system"
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: .init(x: 20, y: 50, width: 1060, height: 750), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        let foreground = NSWorkspace.shared.frontmostApplication
        window.orderFront(nil);NSApp.activate(ignoringOtherApps:true)
        defer { window.orderOut(nil); if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options: []) } }
        do {
            try await wait("fixture activation") { NSApp.isActive }
            window.makeKeyAndOrderFront(nil)
            try await wait("fixture window visible") { window.occlusionState.contains(.visible) }
        } catch {
            let focus:[String:Any]=["appActive":NSApp.isActive,"windowVisible":window.isVisible,"windowKey":window.isKeyWindow,"windowOcclusionVisible":window.occlusionState.contains(.visible),"keyIsOwned":NSApp.keyWindow === window]
            try JSONSerialization.data(withJSONObject:focus,options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("lifecycle-window-focus-diagnostic.json"))
            throw error
        }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        func value(_ n: NSObject, _ key: String) -> Any? { n.responds(to: NSSelectorFromString(key)) ? n.value(forKey: key) : nil }
        func nodes(_ object: Any) -> [NSObject] { guard let n = object as? NSObject else { return [] }; return [n] + (((value(n, "accessibilityChildren") ?? n.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap(nodes) }
        func button(_ id: String) -> NSObject? { nodes(host).first { value($0, "accessibilityIdentifier") as? String == id } }
        var phase="opening-conversation"
        var actionObservations=[[String:Any]]()
        func enabled(_ node:NSObject)->Bool {
            (value(node,"accessibilityEnabled") ?? value(node,"isAccessibilityEnabled") ?? node.accessibilityAttributeValue(.enabled)) as? Bool == true
        }
        func frame(_ node:NSObject)->CGRect? { (value(node,"accessibilityFrame") as? NSValue)?.rectValue }
        func visible(_ node:NSObject)->Bool {
            guard let rect=frame(node),rect.width>0,rect.height>0,!rect.isInfinite,!rect.isNull else { return false }
            let bounds=window.convertToScreen(host.convert(host.visibleRect,to:nil))
            return bounds.intersects(rect) && window.frame.intersects(rect)
        }
        func saveActionDiagnostic(_ id:String) throws {
            let target=button(id)
            let report:[String:Any]=["phase":phase,"id":id,"mode":String(describing:store.mode),"page":String(describing:store.page),
                "profile":store.profile,"activeBot":store.activeBot?.id ?? "nil","inspectedBot":store.botInspectedCoworker?.id ?? "nil",
                "presented":store.botInspectorVisible,"editingOwner":store.botInspectorEditing.owner,"editingBot":store.botInspectorEditing.botID,
                "token":store.botInspectorEditing.token.uuidString,"working":store.botWorking,"clearing":store.botInspectedCoworker?.clearing ?? false,
                "axEnabled":target.map(enabled) ?? false,"axVisible":target.map(visible) ?? false,
                "axRole":target.flatMap{value($0,"accessibilityRole")}.map{String(describing:$0)} ?? "missing",
                "axFrame":target.flatMap(frame).map{NSStringFromRect($0)} ?? "missing","observations":actionObservations]
            try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("lifecycle-action-diagnostic.json"))
            if let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) {
                host.cacheDisplay(in:host.bounds,to:bitmap)
                try bitmap.representation(using:.png,properties:[:])?.write(to:out.appendingPathComponent("lifecycle-action-failure.png"))
            }
        }
        func press(_ id: String) async throws {
            var candidate:NSObject?
            var previous=""
            do { try await wait(id+" enabled and visible at "+phase) {
                // Model navigation can finish within the same main-actor
                // turn. Query the rendered hosting transaction, not the old
                // header whose captured presentation has already retired.
                host.layoutSubtreeIfNeeded();host.displayIfNeeded()
                let node=button(id),isEnabled=node.map(enabled) ?? false,isVisible=node.map(visible) ?? false
                let signature="\(phase)|\(id)|\(isEnabled)|\(isVisible)"
                if previous != signature {
                    previous=signature
                    actionObservations.append(["stage":phase,"id":id,"enabled":isEnabled,"visible":isVisible,"frame":node.flatMap(frame).map{NSStringFromRect($0)} ?? "missing",
                        "editingOwns":store.botInspectedCoworker.map{store.botInspectorEditing.owns(store.profile,$0.id)} ?? false,
                        "inspectedID":store.botInspectedCoworker?.id ?? "nil","presented":store.botInspectorVisible,"working":store.botWorking,
                        "clearing":store.botInspectedCoworker?.clearing ?? false,"appActive":NSApp.isActive,"windowOcclusionVisible":window.occlusionState.contains(.visible)])
                }
                guard let node,isEnabled,isVisible else { return false }
                candidate=node;return true
            } }
            catch {
                let dump = nodes(host).map { "\(type(of: $0)) \(value($0, "accessibilityIdentifier") ?? "-") \(value($0, "accessibilityLabel") ?? "-")" }.joined(separator: "\n")
                try dump.write(to: out.appendingPathComponent("lifecycle-ax.txt"), atomically: true, encoding: .utf8)
                try saveActionDiagnostic(id)
                throw error
            }
            guard (candidate as AnyObject?)?.accessibilityPerformPress?() == true else {
                try saveActionDiagnostic(id)
                throw RPCError("Button did not activate: "+id+" at "+phase)
            }
        }
        func avatar() async throws -> WKWebView {
            var found: WKWebView?
            var candidates=[[String:Any]]()
            do {
                try await wait("rendered avatar in inspector appearance control") {
                    guard let appearance=button("bot.inspector.appearance").flatMap(frame) else { return false }
                    for (index,web) in all(host).compactMap({$0 as? WKWebView}).enumerated() {
                        let script="""
                        (()=>{const a=window.plaudeBot;if(!a)return null;const r=a.svg.getBoundingClientRect();return {ambient:a.options.ambient===true,connected:a.svg.isConnected,documentHidden:document.hidden,width:r.width,height:r.height,paused:a.options.paused,last:a.last}})()
                        """
                        guard var state=(try? await web.evaluateJavaScript(script)) as? [String:Any] else { continue }
                        let owned=web.window === window,native=owned ? window.convertToScreen(web.convert(web.bounds,to:nil)):.zero
                        let inAppearance=owned && abs(native.minX-appearance.minX)<0.5 && abs(native.minY-appearance.minY)<0.5 && abs(native.width-appearance.width)<0.5 && abs(native.height-appearance.height)<0.5
                        state["index"]=index;state["ownedWindow"]=owned;state["insideAppearance"]=inAppearance
                        state["nativeFrame"]=NSStringFromRect(native);state["appearanceFrame"]=NSStringFromRect(appearance);candidates.append(state)
                        if inAppearance,state["ambient"] as? Bool == true,state["connected"] as? Bool == true,state["documentHidden"] as? Bool == false,
                           let width=state["width"] as? Double,let height=state["height"] as? Double,width.isFinite,height.isFinite,width>0,height>0 {
                            found=web;return true
                        }
                    };return false
                }
            } catch {
                try JSONSerialization.data(withJSONObject:candidates,options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("lifecycle-avatar-candidates.json"))
                throw error
            }
            try JSONSerialization.data(withJSONObject:candidates,options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("lifecycle-avatar-candidates.json"))
            return found!
        }
        func picker(_ stage:String) async throws {
            phase=stage
            try await press("bot.inspector.appearance")
            try await wait("functional palette") {
                for web in NSApp.windows.filter(\.isVisible).flatMap({ $0.contentView.map(all) ?? [] }).compactMap({ $0 as? WKWebView }) {
                    if (try? await web.evaluateJavaScript("document.querySelectorAll('.appearance-shape:not(:disabled)').length===14")) as? Bool == true { return true }
                }; return false
            }
            store.botInspectorEditing.appearancePresented = false
        }
        await store.openBot("life-a")
        try await wait("A conversation") { store.activeBot?.id == "life-a" }
        try require(!store.botInspectorVisible && button("bot.inspector.appearance") == nil, "Entering a colleague mounted an unsolicited inspector")
        try await press("bot.conversation.inspector")
        try await wait("bound identity") { store.botInspectorEditing.owns(store.profile, "life-a") }
        let first = try await avatar()
        try await wait("avatar unpaused") {
            let data: [String: Any] = ["js": (try? await first.evaluateJavaScript("({options:window.plaudeBot.options,visible:window.plaudeBot.visible})")) ?? "none", "windowVisible":window.isVisible,"occluded":window.occlusionState.contains(.visible),"frame":NSStringFromRect(first.frame),"visibleRect":NSStringFromRect(first.visibleRect),"owner":store.botInspectorEditing.owner,"bot":store.botInspectorEditing.botID,"active":store.activeBot?.id ?? "nil","presented":store.botInspectorVisible]
            try JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("avatar-diagnostic.json"))
            return (try await first.evaluateJavaScript("!window.plaudeBot.options.paused && window.plaudeBot.visible")) as? Bool == true
        }
        _ = try await first.evaluateJavaScript("window.originalSVG=window.plaudeBot.svg;window.paths=[];true")
        var shapes = Set<String>()
        var renderObservations=[[String:Any]]()
        let systemReduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func saveRenderDiagnostic(_ passed:Bool) throws {
            try JSONSerialization.data(withJSONObject:["passed":passed,"systemReducedMotion":systemReduced,"realRigFrames":shapes.count,
                "nativeBounds":NSStringFromRect(first.bounds),"nativeFrame":NSStringFromRect(first.frame),"nativeRectInHost":NSStringFromRect(first.convert(first.bounds,to:host)),
                "observations":renderObservations],options:[.prettyPrinted,.sortedKeys]).write(to:out.appendingPathComponent("lifecycle-idle-diagnostic.json"))
        }
        do {
            try await wait("real idle rig frames after rendered readiness") {
                let script="""
                (()=>{const a=window.plaudeBot,h=a.host.getBoundingClientRect(),s=a.svg.getBoundingClientRect(),box=r=>({x:r.x,y:r.y,width:r.width,height:r.height});return {path:a.svg.querySelector('[data-part=rig]').getAttribute('transform'),host:box(h),svg:box(s),geometryReady:[h.x,h.y,h.width,h.height,s.x,s.y,s.width,s.height].every(Number.isFinite)&&h.width>0&&h.height>0&&s.width>0&&s.height>0,documentHidden:document.hidden,visibility:document.visibilityState,reduced:a.options.reduced,paused:a.options.paused,actorLast:a.last,rafClock:performance.now(),sameSVG:window.originalSVG===a.svg}})()
                """
                guard var data=(try await first.evaluateJavaScript(script)) as? [String:Any],let path=data.removeValue(forKey:"path") as? String else { return false }
                let nativeRect=first.convert(first.bounds,to:host)
                let nativeReady=first.bounds.width>0 && first.bounds.height>0 && !nativeRect.isNull && !nativeRect.isInfinite && host.bounds.intersects(nativeRect) && host.visibleRect.intersects(nativeRect)
                data["nativeReady"]=nativeReady;data["windowOcclusionVisible"]=window.occlusionState.contains(.visible);renderObservations.append(data)
                guard nativeReady,!first.isLoading,data["geometryReady"] as? Bool == true,data["sameSVG"] as? Bool == true,window.occlusionState.contains(.visible) else { return false }
                if systemReduced { return true }
                guard data["documentHidden"] as? Bool == false,data["paused"] as? Bool == false,data["reduced"] as? Bool == false else { return false }
                shapes.insert(path);return shapes.count>2
            }
            try saveRenderDiagnostic(true)
        } catch { try saveRenderDiagnostic(false);throw error }
        try require(systemReduced || shapes.count>2,"Inspector idle rig remained frozen after visible rendering")
        try await picker("initial-a")
        let token = store.botInspectorEditing.token
        for _ in 0..<3 {
            store.botInspectorVisible = false; try await Task.sleep(for: .milliseconds(25))
            try require(!store.botInspectorEditing.owns(store.profile, "life-a") && !store.botInspectorEditing.appearancePresented, "Closing did not immediately retire input ownership")
            store.botInspectorVisible = true; try await Task.sleep(for: .milliseconds(25))
        }
        try await wait("same retained document") { all(host).contains { $0 === first } && store.botInspectorEditing.owns(store.profile, "life-a") }
        try require(token != store.botInspectorEditing.token, "Reopening retained a retired transaction token")
        try await picker("rapid-reopen-a")
        window.setContentSize(.init(width: 680, height: 650))
        try await Task.sleep(for: .milliseconds(220))
        try require(store.botInspectorVisible && all(host).contains { $0 === first }, "Wide-to-narrow replaced the inspector or lost its visibility")
        try await picker("narrow-a")
        window.setContentSize(.init(width: 1060, height: 750)); try await Task.sleep(for: .milliseconds(220))
        try require(all(host).contains { $0 === first }, "Narrow-to-wide replaced the retained inspector")
        try require((try await first.evaluateJavaScript("window.originalSVG===window.plaudeBot.svg")) as? Bool == true, "Panel transitions remounted the avatar SVG")
        store.page = .botHome; await store.openBot("life-a")
        try await wait("same Bot reentry") { store.page == .conversation && store.activeBot?.id == "life-a" }
        try require(!store.botInspectorVisible, "Reentering the same Bot reopened the inspector")
        phase="reentry-a-header"
        try await press("bot.conversation.inspector")
        try await wait("reentry inspector transaction") { store.botInspectorVisible && store.botInspectorEditing.owns(store.profile,"life-a") }
        try await picker("reentry-a")
        await store.openBot("life-b")
        try require(!store.botInspectorVisible, "A different Bot inherited the old inspector presentation")
        phase="switch-b-header"
        try await press("bot.conversation.inspector")
        try await wait("switched inspector transaction") { store.botInspectorVisible && store.botInspectorEditing.owns(store.profile,"life-b") }
        try await picker("switch-b")
        try require(store.botInspectorEditing.owns(store.profile, "life-b") && store.draft == "中文草稿 b" && mutations == 0, "Inspector actions changed the conversation or mutated a real profile")
        let report: [String: Any] = ["passed": true, "rootView": true, "defaultCollapsed": true, "explicitHeaderToggle": true, "paletteWorksAfterRapidCloseReopen": true, "sameWebViewAcrossWideNarrow": true, "sameAvatarSVG": true, "idlePathFrames": shapes.count,"systemReducedMotion":systemReduced, "sameBotReentryCollapsedAndInteractive": true, "switchDoesNotInheritPresentation": true, "draftPreserved": true,"actionObservations":actionObservations, "modelCalls": 0]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("inspector-lifecycle.json"))
        print("PASS: real RootView inspector ownership, explicit open, palette, interrupted close/reopen, same WebKit/SVG across widths, idle motion, reentry and drafts")
    }
}

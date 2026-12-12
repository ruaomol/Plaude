import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct BotRailHoverSurfaceChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; app.run()
    }
    @MainActor static func run() async throws {
        let suite = "rail-hover-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-presentation-refinement-20261118/rail-hover")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: output.appendingPathComponent(suite + ".json"))
        var reads = 0
        store.botTransport = { fields in
            if fields["action"]?.string == "rail_preview" {
                reads += 1
                return .object(["kind":.string("coworker"),"id":.string("a"),"revision":.string("r1"),"sessionID":.string("canonical-a"),"source":.string("reply"),"text":.string("Actual recent conversation excerpt"),"atMs":.number(2000)])
            }
            return try JSONDecoder().decode(JSON.self, from: Data(#"{"bots":[{"id":"a","name":"Plaude","role":"Coordinator","sessionID":"canonical-a","workspace":"/tmp","revision":"r1","avatarShape":"none","avatarColor":"blue"}],"rooms":[],"tasks":[],"activity":[]}"#.utf8))
        }
        store.isConnected = true; store.newConversation(.bot); store.page = .botTeam
        await store.refreshBotTeam()
        let webHost = NSHostingView(rootView: SidebarWebSurface().environmentObject(store).environment(\.plaudeReduceMotion,false).frame(width:288,height:650))
        let view = NSView(frame: .init(x:0,y:0,width:840,height:650)), editor = NSTextView(frame:.init(x:320,y:30,width:400,height:120))
        editor.string = "Keep this draft and responder"; webHost.frame = .init(x:0,y:0,width:288,height:650)
        view.addSubview(webHost); view.addSubview(editor)
        let window = NSWindow(contentRect:.init(x:120,y:140,width:840,height:650),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = view; window.acceptsMouseMovedEvents = true
        let foreground = NSWorkspace.shared.frontmostApplication, original = CGEvent(source:nil)?.location
        NSApp.activate(ignoringOtherApps:true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(editor)
        defer { window.orderOut(nil); store.shutdown(); if let original { CGWarpMouseCursorPosition(original) }; if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options:[]) }; try? FileManager.default.removeItem(at:output.appendingPathComponent(suite + ".json")) }
        func descendants(_ node:NSView)->[NSView] { [node]+node.subviews.flatMap(descendants) }
        func require(_ condition:Bool,_ text:String)throws { if !condition { throw RPCError(text) } }
        func wait(_ text:String,_ condition:()async throws->Bool)async throws { for _ in 0..<200 { if (try? await condition()) == true { return }; try await Task.sleep(for:.milliseconds(20)) }; throw RPCError("Timed out: "+text+"; store="+(store.error ?? store.botError ?? "none")+" mode="+store.mode.rawValue) }
        var sidebar:WKWebView!
        try await wait("sidebar") { sidebar=descendants(webHost).compactMap{$0 as? WKWebView}.first; return (try await sidebar?.evaluateJavaScript("!!document.querySelector('[data-agent-id=a]')")) as? Bool == true }
        func panel()->NSWindow? { NSApp.windows.first{$0.identifier?.rawValue == "PlaudeBotRailPreview" && $0.isVisible} }
        func popupWeb()->WKWebView? { panel()?.contentView.map(descendants)?.compactMap{$0 as? WKWebView}.first }
        func move(_ point:NSPoint) { let quartz=CGPoint(x:point.x,y:NSScreen.screens[0].frame.maxY-point.y); CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:quartz,mouseButton:.left)?.post(tap:.cghidEventTap) }
        let outside = window.convertPoint(toScreen:.init(x:700,y:500))
        move(outside)
        try await wait("decoded centered sidebar art") {
            (try await sidebar.evaluateJavaScript("!!document.querySelector('.bot-rail-figure svg > g[style*=translateY] [data-part=body] use[href^=\"#bot-clawd-body-\"]')")) as? Bool == true
        }
        let rect=try await sidebar.evaluateJavaScript("document.querySelector('.bot-rail-row').getBoundingClientRect().toJSON()") as! [String:Double]
        let art=try await sidebar.evaluateJavaScript("document.querySelector('.bot-rail-figure [data-part=rig]').getBoundingClientRect().toJSON()") as! [String:Double]
        let artCenter=art["y"]!+art["height"]!/2, tileCenter=rect["y"]!+rect["height"]!/2
        try require(art["height"]! > 10 && abs(artCenter-tileCenter) < 2, "Plain compact rail art remained off-center: \(artCenter-tileCenter) pt")
        let css=NSPoint(x:rect["x"]!+rect["width"]!*0.8,y:rect["y"]!+rect["height"]!*0.4)
        let local=sidebar.isFlipped ? css : NSPoint(x:css.x,y:sidebar.bounds.height-css.y)
        let target=window.convertPoint(toScreen:sidebar.convert(local,to:nil))
        _ = try await sidebar.evaluateJavaScript("""
            (()=>{window.railHoverSVG=document.querySelector('.bot-rail-figure svg');window.railHoverBody=window.railHoverSVG.querySelector('[data-part=rig]').getAttribute('transform');
              window.fixtureRailEvents=[];const row=document.querySelector('.bot-rail-row'),reflect=window.plaudeBotRailPreviewOpen;
              window.plaudeBotRailPreviewOpen=(request,open)=>{fixtureRailEvents.push({event:'native-reflect',open,hovered:row.matches(':hover'),time:performance.now()});return reflect(request,open);};
              for(const event of ['pointerenter','pointerleave'])row.addEventListener(event,()=>fixtureRailEvents.push({event,time:performance.now()}));
              return true})()
            """)
        try await Task.sleep(for:.milliseconds(100))
        let started=ContinuousClock.now; move(target)
        try await Task.sleep(for:.milliseconds(110)); try require(panel() == nil && reads == 0,"Preview opened/fetched before original hover intent")
        let immediate = try await sidebar.evaluateJavaScript("({same:window.railHoverSVG===document.querySelector('.bot-rail-figure svg'),changed:window.railHoverBody!==window.railHoverSVG.querySelector('[data-part=rig]').getAttribute('transform'),hovered:!!document.querySelector('[data-agent-id=a][data-rail-hovered=true]'),reduced:document.documentElement.dataset.reducedMotion})") as! [String:Any]
        try require(immediate["same"] as? Bool == true && immediate["changed"] as? Bool == true && immediate["hovered"] as? Bool == true,"Rail avatar did not animate immediately on the same SVG: "+String(describing:immediate))
        let more=try await sidebar.evaluateJavaScript("document.querySelector('.bot-rail-more').getBoundingClientRect().toJSON()") as! [String:Double]
        let moreY=more["y"]!+more["height"]!/2, moreLocal=NSPoint(x:more["x"]!+more["width"]!/2,y:sidebar.isFlipped ? moreY : sidebar.bounds.height-moreY)
        move(window.convertPoint(toScreen:sidebar.convert(moreLocal,to:nil)))
        try await wait("more belongs to same hovering portrait") {
            (try await sidebar.evaluateJavaScript("!!document.querySelector('[data-agent-id=a][data-rail-hovered=true]')&&window.railHoverSVG===document.querySelector('.bot-rail-figure svg')")) as? Bool == true
        }
        try await wait("original preview opens") { guard let web=popupWeb() else{return false}; return (try await web.evaluateJavaScript("document.querySelector('.sand-agent-hover-card__preview')?.textContent.includes('Actual recent')")) as? Bool == true }
        let elapsed=started.duration(to:.now), preview=panel()!, previewWeb=popupWeb()!
        try require(reads == 1 && !preview.canBecomeKey && NSApp.keyWindow === window && window.firstResponder === editor,"Hover stole focus or fetched more than the requested tail")
        try require(preview.frame.maxX > window.convertToScreen(sidebar.convert(.init(x:0,y:0,width:88,height:1),to:nil)).maxX,"Hover card was clipped into the 88-point rail")
        let presentation=try await previewWeb.evaluateJavaScript("(()=>{const e=document.querySelector('.sand-agent-hover-card');return {text:e.textContent,width:document.querySelector('.grok-rail-preview>div').getBoundingClientRect().width,contentWidth:e.getBoundingClientRect().width,source:document.querySelector('[data-preview-source]').dataset.previewSource,clamp:getComputedStyle(e.querySelector('.sand-agent-hover-card__preview')).webkitLineClamp}})()") as! [String:Any]
        try require((presentation["width"] as? Double).map { abs($0-260)<0.1 } == true,"Original preview surface width changed: "+String(describing:presentation))
        _ = try await previewWeb.evaluateJavaScript("window.webkit.messageHandlers.sidebar.postMessage({action:'account',value:'settings'});window.webkit.messageHandlers.sidebar.postMessage({action:'navigate',value:'artifacts'});true")
        try await Task.sleep(for:.milliseconds(35))
        try require(!store.showSettings && store.page == .botTeam,"A read-only preview document invoked a main-window action")
        let image=try await previewWeb.takeSnapshot(configuration:nil)
        try NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("original-preview.png"))
        move(.init(x:preview.frame.midX,y:preview.frame.midY)); try await Task.sleep(for:.milliseconds(240))
        try require(panel() != nil,"Cross-window pointer handoff closed the card")
        move(outside); try await wait("pointer leave closes") { panel() == nil }
        try require(store.sessionID == nil && store.page == .botTeam && editor.string == "Keep this draft and responder","Preview navigated or modified the composer")
        move(target)
        do { try await wait("reopen") { panel() != nil } }
        catch {
            let timing=try await sidebar.evaluateJavaScript("({events:fixtureRailEvents,hovered:document.querySelector('.bot-rail-row').matches(':hover'),open:document.querySelector('.bot-rail-row').hasAttribute('data-popup-open')})")
            if let timing, JSONSerialization.isValidJSONObject(timing) {
                try JSONSerialization.data(withJSONObject:timing,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("reopen-diagnostic.json"))
            }
            throw error
        }
        store.switchMode(.chat)
        try await wait("mode switch closes") { panel() == nil }
        try require(reads == 1,"A cached hover issued another history request")
        let evidence:[String:Any] = ["originalCard":presentation,"intentDelay":String(describing:elapsed),"centerOffsetPoints":artCenter-tileCenter,"moreSharesOneHoveredPortrait":true,"readOnlyTailRequests":reads,"focusPreserved":true,"unclipped":true,"crossWindowPointerHandoff":true,"leaveAndModeClose":true,"noNavigationOrDraftMutation":true,"physicalPointer":true,"nativeWebViewFlipped":sidebar.isFlipped]
        try JSONSerialization.data(withJSONObject:evidence,options:[.prettyPrinted,.sortedKeys]).write(to:output.appendingPathComponent("verification.json"))
        print("PASS: real WK original preview delay/card, native unclipped pointer handoff, focus, cache and mode isolation")
    }
}

import AppKit
import SwiftUI
import WebKit
import ScreenCaptureKit
import PiKit
@testable import Plaude

private struct NavigationWindowChrome: NSViewRepresentable {
    let autosaveName: String
    func makeNSView(context: Context) -> WindowChromeView { let view = WindowChromeView(); view.frameAutosaveName = autosaveName; return view }
    func updateNSView(_ view: WindowChromeView, context: Context) { view.alignTrafficLights() }
}

/// Exercises the shipped CDS selector in its real native titlebar overlay.
/// Uses isolated preferences and no microphone, model or Bot execution.
@main struct WorkspaceNavigationChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let suite = "plaude.navigation." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/workspace-navigation")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try Data(#"{"passed":false,"status":"running"}"#.utf8).write(to: output.appendingPathComponent("verification.json"))
        let index = output.appendingPathComponent(suite + ".json")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        defaults.set(288, forKey: "sidebarPreferredWidth")
        defaults.set(true, forKey: "independentRuntimeV1")
        let cwd = FileManager.default.temporaryDirectory.path
        var call = SessionMetadata(mode: .chat, cwd: cwd, title: "通话记录"); call.realtimeCall = true
        var bot = SessionMetadata(mode: .bot, cwd: cwd, title: "测试同事"); bot.botID = "fixture-colleague"
        let records = ["fixture-daily": SessionMetadata(mode: .chat, cwd: cwd, title: "日常记录"), "fixture-call": call, "fixture-bot": bot]
        defaults.set(try JSONEncoder().encode(records), forKey: "sessionMetadata")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        store.botTransport = { _ in .object(["bots": .array([.object(["id": .string("fixture-colleague"), "name": .string("测试同事"), "sessionID": .string("fixture-bot"), "workspace": .string(cwd)])]), "rooms": .array([.object(["id": .string("fixture-room"), "name": .string("测试群聊"), "memberIDs": .array([.string("fixture-colleague")]), "sessions": .object(["fixture-colleague": .string("fixture-room-session")])])]), "tasks": .array([]), "activity": .array([])]) }
        store.isConnected = true
        store.sessions = records.map { SessionSummary(id: $0.key, title: $0.value.title!, cwd: cwd, updatedAt: "") }
        await store.refreshBotTeam()
        store.sessionID = "fixture-bot"; store.mode = .bot; store.draft = "保留 Bot 草稿"
        store.transcript.user("Isolated cached Bot history")
        store.newConversation(.chat)
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = false; prefs.clawdSounds = false; prefs.clawdVoice = false
        prefs.motion = "system"; prefs.appearance = "light"
        let host = NSHostingView(rootView: RootView().background(NavigationWindowChrome(autosaveName: suite)).environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: CGRect(x: 50, y: 50, width: 1060, height: 720), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.setFrameAutosaveName(suite); window.appearance = NSAppearance(named: .aqua); window.acceptsMouseMovedEvents = true; window.orderFront(nil)
        defer { window.orderOut(nil); NSWindow.removeFrame(usingName: suite); store.shutdown() }

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func wait(_ label: String, _ check: () async throws -> Bool) async throws {
            for _ in 0..<180 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(30)) }
            throw RPCError("Navigation check timed out: " + label)
        }
        var sidebar: WKWebView?
        try await wait("sidebar ready") {
            for view in descendants(host).compactMap({ $0 as? WKWebView }) where view.url?.lastPathComponent == "sidebar.html" {
                if (try? await view.evaluateJavaScript("!!document.querySelector('.workspace-sidebar-chrome [role=radiogroup]')")) as? Bool == true { sidebar = view; return true }
            }
            return false
        }
        let web = sidebar!
        // A backend startup failure must not disable local new-draft navigation.
        store.isConnected = false; store.page = .projects
        try await wait("offline new draft enabled") {
            (try? await web.evaluateJavaScript("!!document.querySelector('[data-navigation-action=new]') && !document.querySelector('[data-navigation-action=new]').disabled && document.querySelector('[data-navigation-action=new]').getAttribute('aria-disabled')!=='true'")) as? Bool == true
        }
        _ = try await web.evaluateJavaScript("document.querySelector('[data-navigation-action=new]').click();void 0")
        try await wait("offline new draft callback") { store.page == .conversation && store.sessionID == nil }
        precondition(!store.canSend, "A local new draft cannot send before Pi connects")
        store.isConnected = true
        let foreground = NSWorkspace.shared.frontmostApplication
        window.makeKey(); window.makeFirstResponder(web)
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != foreground?.processIdentifier {
            foreground?.activate(options: [])
            throw RPCError("The isolated navigation window must not take application focus")
        }
        _ = try await web.evaluateJavaScript("window.fixtureControl=document.querySelector('.workspace-mode [role=radiogroup]');window.fixtureButtons=[...fixtureControl.querySelectorAll('[role=radio]')];true")
        func frame(_ index: Int) async throws -> CGRect {
            let r = try await web.evaluateJavaScript("(()=>{let r=fixtureButtons[\(index)].getBoundingClientRect();return [r.x,r.y,r.width,r.height]})()") as! [Double]
            return CGRect(x: r[0], y: r[1], width: r[2], height: r[3])
        }
        func windowPoint(_ rect: CGRect) -> CGPoint {
            web.convert(CGPoint(x: rect.midX, y: web.isFlipped ? rect.midY : web.bounds.height - rect.midY), to: nil)
        }
        func hit(_ point: CGPoint) -> NSView? {
            let frameView = host.superview!
            return frameView.hitTest(frameView.convert(point, from: nil))
        }
        func belongsToWeb(_ view: NSView?) -> Bool {
            var next = view
            while let value = next { if value === web { return true }; next = value.superview }
            return false
        }
        func capture(_ name: String) async throws {
            host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(280))
            let view = host.superview!
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        func sidebarPaint(_ mode: WorkspaceMode, dark: Bool = false) async throws -> [String: Any] {
            // Wait for both the DOM pane and the native rail geometry to settle.
            try await Task.sleep(for: .milliseconds(420))
            let paint = try await web.evaluateJavaScript("(()=>{const stage=document.querySelector('.workspace-sidebar-stage'),root=stage.querySelector('.workspace-sidebar-pane:not([inert]) > *');return {stage:getComputedStyle(stage).backgroundColor,root:getComputedStyle(root).backgroundColor}})()") as! [String: String]
            let expected = mode == .bot ? (dark ? "rgb(17, 17, 17)" : "rgb(251, 250, 249)") : "rgba(0, 0, 0, 0)"
            guard paint.values.allSatisfy({ $0 == expected }) else { throw RPCError("Unexpected \(mode) sidebar background: \(paint)") }
            let materials = descendants(host).compactMap { $0 as? NSVisualEffectView }.filter {
                $0.material == .sidebar && $0.bounds.width >= 0.5 && !$0.isHiddenOrHasHiddenAncestor
            }
            guard materials.count == (mode == .bot ? 0 : 1), materials.allSatisfy({
                $0.blendingMode == .behindWindow && $0.state == .followsWindowActiveState
            }) else { throw RPCError("Unexpected \(mode) native backdrops: \(materials.map(\.frame))") }
            let handles = descendants(host).compactMap { $0 as? SidebarResizeHandle.InputView }.filter { $0.expanded }
            precondition(handles.count == 1, "Missing or duplicate sidebar boundary in \(mode)")
            let handle = handles[0]
            let expectedBoundary: CGFloat = mode == .bot ? 88 : web.bounds.width
            try await wait("native boundary \(mode)") { abs(handle.convert(CGPoint(x: handle.bounds.midX, y: 0), to: host).x - expectedBoundary) < 1 }
            let boundary = handle.convert(CGPoint(x: handle.bounds.midX, y: 0), to: host).x
            precondition(abs(boundary - expectedBoundary) < 1, "The \(mode) boundary missed its rail: \(boundary)")
            precondition(mode != .bot || !handle.interactive && handle.toolTip == nil, "The fixed Bot rail exposed a resize/collapse control")
            let line = handle.layer!.sublayers!.first!
            precondition(line.opacity == 1 && abs(line.frame.width - 0.5) < 0.01 && line.backgroundColor != nil, "The shared native boundary was not visible")
            if let material = materials.first {
                let rail = material.convert(material.bounds, to: host)
                guard abs(rail.width - expectedBoundary) < 1, rail.minX.magnitude < 1, abs(rail.height - host.bounds.height) < 1 else {
                    throw RPCError("Material escaped the \(mode) sidebar: \(rail)")
                }
            }
            var evidence: [String: Any] = ["mode": mode.rawValue, "dark": dark, "stage": paint["stage"]!, "visibleRoot": paint["root"]!, "nativeMaterialViews": materials.count, "boundaryX": boundary, "boundaryWidth": line.frame.width]
            if #available(macOS 14.4, *) {
                if !window.isKeyWindow {
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                }
                try await wait("active material window") { window.isKeyWindow }
                try await Task.sleep(for: .milliseconds(250))
                let content = try await SCShareableContent.currentProcess
                guard let source = content.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else { throw RPCError("Owned sidebar window missing") }
                let filter = SCContentFilter(desktopIndependentWindow: source)
                let config = SCStreamConfiguration()
                config.width = Int(filter.contentRect.width); config.height = Int(filter.contentRect.height); config.showsCursor = false
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                let bitmap = NSBitmapImageRep(cgImage: image)
                guard let color = bitmap.colorAt(x: 7, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { throw RPCError("Unable to sample the composited sidebar") }
                let rgb = [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
                let tone = dark ? "dark" : "light"
                try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("composited-sidebar-\(mode.rawValue.lowercased())-\(tone).png"))
                let range = mode == .bot ? (dark ? 13...24 : 245...254) : (dark ? 14...57 : 226...244)
                guard rgb.allSatisfy(range.contains), let minimum = rgb.min(), let maximum = rgb.max(), maximum - minimum <= 4 else {
                    throw RPCError("Unexpected \(mode) sidebar sample \(rgb)")
                }
                evidence["renderedRGB"] = rgb
            }
            return evidence
        }
        func sidebarTransition(_ mode: WorkspaceMode, interruptions: [Int: WorkspaceMode] = [:], reduceAt: Int? = nil) async throws -> [[String: Any]] {
            store.switchMode(mode)
            var samples: [[String: Any]] = []
            let start = ProcessInfo.processInfo.systemUptime
            for index in 0..<30 {
                if let next = interruptions[index] { store.switchMode(next) }
                if index == reduceAt { prefs.motion = "reduced" }
                try await Task.sleep(for: .milliseconds(16))
                let clipBefore = (web as? SidebarProjectionWebView)?.railWidth
                var sample = try await web.evaluateJavaScript("""
                (()=>{const stage=document.querySelector('.workspace-sidebar-stage');return {
                  mode:document.querySelector('.workspace-sidebar').dataset.workspace,width:stage.getBoundingClientRect().width,reduced:document.documentElement.dataset.reducedMotion==='true',
                  panes:[...stage.children].map(e=>({mode:e.dataset.workspacePane||e.querySelector('.bot-rail')&&'bot'||e.querySelector('.desktop-sidebar-root')&&'code'||'chat',opacity:Number(getComputedStyle(e).opacity),transform:getComputedStyle(e).transform,width:e.getBoundingClientRect().width,inert:e.inert,focused:e.contains(document.activeElement)})),
                  sameControl:fixtureControl===document.querySelector('.workspace-mode [role=radiogroup]')};})()
                """) as! [String: Any]
                sample["elapsed"] = ProcessInfo.processInfo.systemUptime - start
                sample["nativeClipBefore"] = clipBefore
                sample["nativeClipAfter"] = (web as? SidebarProjectionWebView)?.railWidth
                if let handle = descendants(host).compactMap({ $0 as? SidebarResizeHandle.InputView }).first(where: { $0.expanded }) {
                    sample["nativeBoundary"] = handle.convert(CGPoint(x: handle.bounds.midX, y: 0), to: host).x
                }
                if let edge = (web as? SidebarProjectionWebView)?.railWidth, edge + 10 < web.bounds.width {
                    let point = web.convert(CGPoint(x: edge + 8, y: web.isFlipped ? 280 : web.bounds.height - 280), to: web.superview)
                    sample["outsideHitsWeb"] = web.hitTest(point) != nil
                }
                samples.append(sample)
            }
            return samples
        }
        func withFocusedMotion<T>(_ selector: String, _ sample: () async throws -> T) async throws -> T {
            // Hover and keyboard focus share the exact production selectors.
            // Keep the app in the background and exercise WebKit's real focus
            // branch instead of activating it to force a physical mouse hover.
            window.makeFirstResponder(web)
            _ = try await web.callAsyncJavaScript("document.querySelector(selector).focus({preventScroll:true,focusVisible:true});return true", arguments: ["selector": selector], in: nil, contentWorld: .page)
            try await Task.sleep(for: .milliseconds(70))
            window.makeFirstResponder(web)
            let tab = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!
            // Route keyboard modality through the window, as the real app
            // does. Calling a hit view's keyDown bypasses WebKit's tracking.
            window.makeKey(); window.sendEvent(tab)
            _ = try await web.callAsyncJavaScript("document.querySelector(selector).focus({preventScroll:true});return true", arguments: ["selector": selector], in: nil, contentWorld: .page)
            do {
                try await wait("focus motion " + selector) { (try await web.callAsyncJavaScript("return document.querySelector(selector)?.matches(':focus-visible')", arguments: ["selector": selector], in: nil, contentWorld: .page)) as? Bool == true }
            } catch {
                let state = try? await web.evaluateJavaScript("({focus:document.hasFocus(),active:document.activeElement?.outerHTML})")
                print("Native focus diagnostics: key=\(window.isKeyWindow), active=\(NSApp.isActive), DOM=\(String(describing: state))")
                throw error
            }
            return try await sample()
        }
        func motion(_ selector: String) async throws -> [String: Any] {
            try await web.callAsyncJavaScript("const e=document.querySelector(selector),a=e.querySelector('[data-cds-anim]'),g=e.querySelector('.sidebar-glyph,.sidebar-history-mark[data-state=settled] > *,.bot-mode-shell'),r=e.getBoundingClientRect();return {axis:a?Number(getComputedStyle(a).getPropertyValue('--cds-anim')):null,font:a?getComputedStyle(a).fontVariationSettings:null,loop:a?getComputedStyle(a).animationName:null,transform:g?getComputedStyle(g).transform:null,background:getComputedStyle(e).backgroundColor,x:r.x,y:r.y,width:r.width,height:r.height,hover:e.matches(':hover'),focus:e.matches(':focus-visible'),iconHover:!!a?.matches(':hover')}", arguments: ["selector": selector], in: nil, contentWorld: .page) as! [String: Any]
        }
        var layouts: [[String: Any]] = []
        for width in [200, 288, 420] {
            defaults.set(width, forKey: "sidebarPreferredWidth")
            do { try await wait("sidebar width \(width)") { abs(web.bounds.width - Double(width)) < 1 } }
            catch {
                print("LAYOUT: window=\(window.frame), host=\(host.bounds), web=\(web.frame), saved=\(defaults.double(forKey: "sidebarPreferredWidth"))")
                try await capture("width-failure"); throw error
            }
            try await capture("chat-width-\(width)")
            let measured = try await web.evaluateJavaScript("JSON.stringify([...document.querySelectorAll('.workspace-sidebar-chrome,.workspace-mode,[data-cds=SegmentedControl],.workspace-mode [role=radio]')].map(e=>({class:e.className,rect:e.getBoundingClientRect().toJSON(),height:getComputedStyle(e).height,padding:getComputedStyle(e).padding,transform:getComputedStyle(e).transform})))") as! String
            try measured.write(to: output.appendingPathComponent("geometry-\(width).json"), atomically: true, encoding: .utf8)
            for i in 0..<3 {
                let rect = try await frame(i)
                precondition(rect.minX >= 108 && rect.maxX <= Double(width) - 8 + 1 && rect.minY >= 10 && rect.maxY <= 38.5 && rect.width >= 24, "Mode control overlaps native chrome: \(rect)")
                precondition(belongsToWeb(hit(windowPoint(rect))), "Native drag region intercepted mode \(i) at width \(width)")
            }
            let layout = try await web.evaluateJavaScript("({width:innerWidth,header:document.querySelector('.workspace-sidebar-chrome').getBoundingClientRect().height,contentTop:document.querySelector('.workspace-sidebar-stage').getBoundingClientRect().top,controls:document.querySelectorAll('.workspace-mode').length,names:fixtureButtons.map(e=>e.getAttribute('aria-label')||e.querySelector('.workspace-mode-name')?.textContent.trim()),overflow:document.documentElement.scrollWidth>innerWidth+1,sameControl:fixtureControl===document.querySelector('.workspace-mode [role=radiogroup]')})") as! [String: Any]
            precondition(layout["contentTop"] as? Double == 46 && layout["controls"] as? Int == 1 && layout["overflow"] as? Bool == false && layout["sameControl"] as? Bool == true)
            precondition((layout["names"] as? [String])?.allSatisfy { !$0.isEmpty } == true)
            layouts.append(layout)
        }

        defaults.set(288, forKey: "sidebarPreferredWidth")
        try await wait("default width") { abs(web.bounds.width - 288) < 1 }
        let dragPoint = windowPoint(CGRect(x: 136, y: 20, width: 8, height: 8))
        precondition(hit(dragPoint) is WindowDragArea.DragView, "Moving the selector disabled native titlebar dragging")
        let toggleHit = hit(windowPoint(CGRect(x: 92, y: 20, width: 8, height: 8)))
        precondition(toggleHit != nil && !belongsToWeb(toggleHit) && !(toggleHit is WindowDragArea.DragView), "The selector intercepted the native sidebar toggle")
        let documentFocused = (try await web.evaluateJavaScript("document.hasFocus()")) as? Bool == true
        let keyboardFocusAvailable = window.isKeyWindow && documentFocused
        if !keyboardFocusAvailable { print("UNVERIFIED: focus-visible glyph samples require a key AppKit window; background harness will not activate over the user") }
        var motionSamples: [[String: Any]] = []
        if keyboardFocusAvailable {
        for selector in [".workspace-mode [role=radio]:nth-of-type(1)", ".workspace-mode [role=radio]:nth-of-type(2)", ".sidebar-navigation button:nth-child(2)", ".sidebar-navigation button:nth-child(3)", ".sidebar-navigation button:nth-child(4)", ".sidebar-navigation button:nth-child(5)", ".sidebar-navigation button:nth-child(6)", "[data-sidebar-category=daily] button", "[data-sidebar-category=calls] button", "[data-sidebar-category=bots] button", "[data-session-id=fixture-daily]"] {
            let before = try await motion(selector)
            let (during, after) = try await withFocusedMotion(selector) {
                try await Task.sleep(for: .milliseconds(120))
                let during = try await motion(selector)
                try await capture("focus-\(motionSamples.count)")
                return (during, try await motion(selector))
            }
            for field in ["x", "y", "width", "height"] { precondition(before[field] as? Double == after[field] as? Double, "Hover changed the control's layout") }
            precondition(after["focus"] as? Bool == true, "Focus left \(selector) during its native sample: before=\(before), during=\(during), after=\(after)")
            if let axis = after["axis"] as? Double { precondition(axis > 99, "The original variable glyph did not animate from the whole target: \(after)") }
            else { precondition((after["transform"] as? String).map { $0 != "none" } == true, "Static navigation glyph has no hover feedback: \(after)") }
            motionSamples.append(["selector": selector, "before": before, "during": during, "after": after])
            if store.mode != .chat {
                store.switchMode(.chat)
                try await wait("restore chat after mode focus") { (try await web.evaluateJavaScript("document.querySelectorAll('.workspace-sidebar-pane').length===1 && !!document.querySelector('.sidebar-navigation')")) as? Bool == true }
            }
        }
        }
        _ = try await web.evaluateJavaScript("document.querySelector('[data-session-id=fixture-bot]').click();true")
        try await wait("canonical Bot history route") { store.mode == .bot && store.sessionID == "fixture-bot" && store.draft == "保留 Bot 草稿" }
        store.switchMode(.chat)
        try await wait("Bot history category restored") { (try await web.evaluateJavaScript("!!document.querySelector('[data-session-id=fixture-room-session]')")) as? Bool == true }
        _ = try await web.evaluateJavaScript("document.querySelector('[data-session-id=fixture-room-session]').click();true")
        try await wait("native Bot room route") { store.mode == .bot && store.botRoomID == "fixture-room" }
        store.switchMode(.chat)
        try await wait("chat after Bot history routes") { (try await web.evaluateJavaScript("document.querySelectorAll('.workspace-sidebar-pane').length===1 && !!document.querySelector('.sidebar-navigation')")) as? Bool == true }
        var sidebarMaterials: [[String: Any]] = []
        for (i, mode) in [WorkspaceMode.code, .bot, .chat].enumerated() {
            let buttonIndex = [1, 2, 0][i], point = windowPoint(try await frame(buttonIndex))
            let target = hit(point)!
            let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.01, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0)!
            target.mouseDown(with: down); target.mouseUp(with: up)
            try await wait("native mode click \(mode)") { store.mode == mode }
            try await wait("pane settled") { (try await web.evaluateJavaScript("document.querySelector('.workspace-sidebar')?.dataset.workspace==='\(mode.rawValue.lowercased())' && document.querySelectorAll('.workspace-sidebar-pane').length===1 && fixtureButtons.every(e=>e.isConnected)")) as? Bool == true }
            try await Task.sleep(for: .milliseconds(280))
            if mode == .code && keyboardFocusAvailable {
                let selector = "[data-navigation-action=new]"
                _ = try await web.evaluateJavaScript("document.activeElement?.blur();true")
                try await Task.sleep(for: .milliseconds(180))
                let resting = try await motion(selector)
                let focused = try await withFocusedMotion(selector) {
                    try await Task.sleep(for: .milliseconds(180))
                    return try await motion(selector)
                }
                precondition(resting["background"] as? String != focused["background"] as? String, "Selected Code New masked its interaction paint")
                precondition(focused["transform"] as? String != "none", "Code New plus remained static")
                motionSamples.append(["selector": selector, "before": resting, "after": focused])
            }
            // Each mode retains a visible search entry; verify its native action.
            let navigation = try await web.evaluateJavaScript("[...document.querySelectorAll('nav')].map(e=>e.outerHTML).join('\\n')") as! String
            try navigation.write(to: output.appendingPathComponent("navigation-" + mode.rawValue.lowercased() + ".html"), atomically: true, encoding: .utf8)
            if mode == .bot {
                for index in 0..<3 {
                    let rect = try await frame(index)
                    precondition(rect.minY >= 10 && rect.maxY <= 38.5 && rect.minX >= 108 && belongsToWeb(hit(windowPoint(rect))), "Bot moved the shared titlebar control: \(rect)")
                }
                precondition(!belongsToWeb(hit(windowPoint(CGRect(x: 180, y: 280, width: 4, height: 4)))), "Transparent Bot chrome blocked the workspace")
                _ = try await web.evaluateJavaScript("document.querySelector('.bot-rail-tools button:nth-of-type(2)').click();true")
                try await wait("Bot browse menu") { store.referenceMenu?.rowID == "bot-rail:browse" }
                var menuWeb: WKWebView?
                try await wait("Bot menu renderer") {
                    for candidate in descendants(host).compactMap({ $0 as? WKWebView }) {
                        if (try? await candidate.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].some(e=>e.textContent.includes('搜索'))")) as? Bool == true { menuWeb = candidate; return true }
                    }
                    return false
                }
                _ = try await menuWeb!.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].find(e=>e.textContent.includes('搜索')).click();true")
            } else {
                _ = try await web.evaluateJavaScript("(()=>{const e=[...document.querySelectorAll('nav *')].find(e=>['搜索','Search','検索'].includes(e.textContent.trim()));if(!e)throw Error('Missing search: '+document.querySelector('nav')?.textContent);e.click();return true})()")
            }
            try await wait("search \(mode)") { store.showSearch }
            store.showSearch = false
            try await capture("mode-" + mode.rawValue.lowercased())
        }

        var sidebarTransitions: [String: Any] = [:]
        for (mode, name) in [(WorkspaceMode.code, "chat-code"), (.bot, "code-bot"), (.chat, "bot-chat")] {
            sidebarTransitions[name] = try await sidebarTransition(mode)
        }
        sidebarTransitions["interrupted"] = try await sidebarTransition(.bot, interruptions: [3: .chat, 6: .code, 9: .bot, 12: .chat])
        try await wait("sidebar motion settled") { (try await web.evaluateJavaScript("document.querySelectorAll('.workspace-sidebar-pane').length===1 && getComputedStyle(document.querySelector('.workspace-sidebar-pane')).opacity==='1'")) as? Bool == true }
        try JSONSerialization.data(withJSONObject: sidebarTransitions, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("sidebar-transitions.json"))
        for (name, value) in sidebarTransitions {
            let samples = value as! [[String: Any]]
            for sample in samples {
                precondition(sample["sameControl"] as? Bool == true, "\(name) replaced the shared selector")
                precondition(sample["outsideHitsWeb"] as? Bool != true, "\(name) intercepted input outside the visible rail")
                let clip = sample["nativeClipAfter"] as! CGFloat, boundary = sample["nativeBoundary"] as! CGFloat
                precondition(abs(clip - boundary) <= 1, "\(name) animated its native rail and divider on different clocks: \(sample)")
                for pane in sample["panes"] as! [[String: Any]] {
                    let expected = pane["mode"] as? String == "bot" ? 88.0 : web.bounds.width
                    precondition(abs((pane["width"] as! Double) - expected) < 1, "\(name) squeezed an outgoing sidebar's text")
                    if pane["mode"] as? String != sample["mode"] as? String {
                        precondition(pane["inert"] as? Bool == true && pane["focused"] as? Bool == false, "An exiting sidebar remained interactive")
                    }
                }
            }
            if name != "chat-code", !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                precondition(Set(samples.map { (($0["width"] as! Double) * 10).rounded() }).count >= 3, "\(name) snapped between widths")
            }
        }
        let reducedDuringSwitch = try await sidebarTransition(.bot, reduceAt: 3)
        try JSONSerialization.data(withJSONObject: reducedDuringSwitch, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("sidebar-reduced-transition.json"))
        for sample in reducedDuringSwitch.suffix(5) {
            precondition(sample["reduced"] as? Bool == true && abs((sample["width"] as! Double) - 88) < 1, "Reduced sidebar did not settle at its compact target")
            for pane in sample["panes"] as! [[String: Any]] {
                precondition(pane["transform"] as? String == "none", "Reduced sidebar retained a content transform")
                let expectedOpacity = pane["inert"] as? Bool == true ? 0.0 : 1.0
                precondition(pane["opacity"] as? Double == expectedOpacity, "Reduced sidebar left a partially visible pane")
            }
        }
        store.switchMode(.chat); prefs.motion = "system"
        try await wait("chat after reduced switch") { (try await web.evaluateJavaScript("document.querySelectorAll('.workspace-sidebar-pane').length===1 && document.querySelector('.workspace-sidebar').dataset.workspace==='chat'")) as? Bool == true }
        _ = try await web.evaluateJavaScript("fixtureButtons[0].focus();fixtureButtons[0].dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',code:'ArrowRight',bubbles:true}));true")
        try await wait("original radio keyboard navigation") { store.mode == .code }
        let hoverPoint = windowPoint(try await frame(2))
        let hoverEvent = NSEvent.mouseEvent(with: .mouseMoved, location: hoverPoint, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 3, clickCount: 0, pressure: 0)!
        hit(hoverPoint)!.mouseMoved(with: hoverEvent)
        // Base UI deliberately uses a native mouseenter listener in addition
        // to React's pointer enter/move handlers. Exercise both event paths.
        _ = try await web.evaluateJavaScript("(()=>{const e=fixtureButtons[2],r=e.getBoundingClientRect(),p={bubbles:true,pointerType:'mouse',clientX:r.x+r.width/2,clientY:r.y+r.height/2};e.dispatchEvent(new PointerEvent('pointerover',p));e.dispatchEvent(new MouseEvent('mouseenter',{...p,bubbles:false}));e.dispatchEvent(new MouseEvent('mouseover',p));e.dispatchEvent(new MouseEvent('mousemove',p));return true})()")
        do {
            try await wait("original tooltip") { (try await web.evaluateJavaScript("[...document.querySelectorAll('[role=tooltip]')].some(e=>e.textContent.includes('Bot') && e.getBoundingClientRect().top>=38 && e.getBoundingClientRect().height>0)")) as? Bool == true }
        } catch {
            let html = try await web.evaluateJavaScript("document.body.innerHTML") as! String
            try html.write(to: output.appendingPathComponent("tooltip-failure.html"), atomically: true, encoding: .utf8)
            throw error
        }
        try await capture("tooltip")
        _ = try await web.evaluateJavaScript("fixtureButtons[2].dispatchEvent(new PointerEvent('pointerout',{bubbles:true,pointerType:'mouse',relatedTarget:document.body}));fixtureButtons[2].dispatchEvent(new MouseEvent('mouseleave',{relatedTarget:document.body}));true")

        for mode in [WorkspaceMode.bot, .chat, .code, .bot, .chat] { store.switchMode(mode); try await Task.sleep(for: .milliseconds(30)) }
        try await wait("interrupted transition") { (try await web.evaluateJavaScript("document.querySelectorAll('.workspace-sidebar-pane').length===1 && fixtureControl===document.querySelector('.workspace-mode [role=radiogroup]')")) as? Bool == true }
        store.toggleSidebar(); try await Task.sleep(for: .milliseconds(350))
        let collapsedPoint = windowPoint(try await frame(1))
        precondition(!store.sidebarVisible && !belongsToWeb(hit(collapsedPoint)), "Collapsed sidebar remained clickable")
        store.switchMode(.bot)
        try await wait("fixed Bot rail from collapsed chat") {
            guard store.mode == .bot else { return false }
            let rect = try await frame(2)
            return belongsToWeb(hit(windowPoint(rect)))
        }
        store.toggleSidebar(); store.setSidebarVisible(false)
        precondition(store.sidebarVisible && !store.sidebarPreview, "The permanent Bot rail could be hidden")
        store.switchMode(.chat)
        precondition(!store.sidebarVisible, "Bot replaced the collapsed Chat sidebar preference")
        store.switchMode(.code)
        precondition(!store.sidebarVisible, "Code lost the original sidebar preference")
        store.setSidebarVisible(true)
        try await wait("sidebar restored") { belongsToWeb(hit(windowPoint(try await frame(1)))) }
        for mode in [WorkspaceMode.code, .bot, .chat] {
            store.switchMode(mode)
            try await wait("light material \(mode)") { (try await web.evaluateJavaScript("document.querySelector('.workspace-sidebar')?.dataset.workspace==='\(mode.rawValue.lowercased())' && document.querySelectorAll('.workspace-sidebar-pane').length===1")) as? Bool == true }
            sidebarMaterials.append(try await sidebarPaint(mode))
        }
        prefs.appearance = "dark"; window.appearance = NSAppearance(named: .darkAqua); prefs.motion = "reduced"; store.switchMode(.bot)
        try await wait("dark and reduced motion") { (try await web.evaluateJavaScript("document.documentElement.dataset.mode==='dark' && document.documentElement.dataset.reducedMotion==='true' && document.querySelectorAll('.workspace-sidebar-pane').length===1 && getComputedStyle(document.querySelector('.workspace-sidebar-pane')).transform==='none'")) as? Bool == true }
        let reducedSelector = ".bot-rail-settings"
        let reduced = try await motion(reducedSelector)
        let reducedAxis = reduced["axis"] as? Double, reducedLoop = reduced["loop"] as? String
        precondition((reducedAxis == nil || reducedAxis == 0) && reduced["transform"] as? String == "none" && (reducedLoop == nil || reducedLoop == "none"), "Reduced motion left a glyph moving: \(reduced)")
        try await capture("bot-dark-reduced")
        for mode in [WorkspaceMode.bot, .code, .chat] {
            store.switchMode(mode)
            try await wait("dark material \(mode)") { (try await web.evaluateJavaScript("document.querySelector('.workspace-sidebar')?.dataset.workspace==='\(mode.rawValue.lowercased())' && document.querySelectorAll('.workspace-sidebar-pane').length===1")) as? Bool == true }
            sidebarMaterials.append(try await sidebarPaint(mode, dark: true))
        }
        store.switchMode(.bot)
        window.setContentSize(CGSize(width: 650, height: 500)); defaults.set(200, forKey: "sidebarPreferredWidth")
        try await wait("narrow window") { abs(web.bounds.width - 200) < 1 }
        try await capture("narrow-dark")
        store.isSubmitting = true
        try await wait("submission disables mode") { (try await web.evaluateJavaScript("fixtureButtons.every(e=>e.hasAttribute('data-disabled')||e.getAttribute('aria-disabled')==='true')")) as? Bool == true }
        try JSONSerialization.data(withJSONObject: sidebarMaterials, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("sidebar-materials.json"))
        _ = try await web.evaluateJavaScript("fixtureButtons[0].click();true")
        try await Task.sleep(for: .milliseconds(80)); precondition(store.mode == .bot)
        let report: [String: Any] = ["passed": true, "layouts": layouts, "focusMotion": motionSamples, "focusMotionVerified": keyboardFocusAvailable, "physicalHoverAutomated": false, "reducedGlyphMotion": reduced, "botHistoryRoutes": true, "nativeClickPassThrough": true, "keyboardNavigation": true, "tooltipBelowTitlebar": true, "searchAcrossModes": true, "interruptedSwitches": true, "collapseAndRestore": true, "darkAndReducedMotion": true, "submissionGuard": true, "scope": "Real AppKit and WKWebView presentation; isolated store, no model execution. Focus-visible samples are separately reported and require an available key window."]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("verification.json"))
        print("PASS: titlebar geometry, native clicks, original keyboard/tooltip, Bot history routes, narrow/dark/reduced motion; focus-visible verified=\(keyboardFocusAvailable)")
    }
}

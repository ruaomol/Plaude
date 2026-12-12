import AppKit
import SwiftUI
import WebKit
import ImageIO
import ScreenCaptureKit
import PiKit
@testable import Plaude

/// macOS 14.4+, built ChatSurface and ChatReference, isolated home. No real Pi
/// provider: all native interaction is with this process's own fixture window.
/// Run: python3 Scripts/check-clawd-probe.py DuetDocument
@main struct DuetDocumentChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        guard #available(macOS 14.4, *) else { throw RPCError("Document capture requires macOS 14.4+") }
        let fm = FileManager.default
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home.contains("/plaude-probe-"),
              URL(fileURLWithPath: home).resolvingSymlinksInPath().path == fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path,
              !fm.fileExists(atPath: PiRuntime.sessions.path) else { throw RPCError("Isolated home required") }
        try PiRuntime.prepareDirectories()
        let root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/duet-document-zh")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let suite = "plaude-probe-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = PiRuntime.root.appendingPathComponent("probe.json")
        defaults.set("zh-CN", forKey: "interfaceLocale")
        defaults.set(true, forKey: "independentRuntimeV1")
        let row = SessionMetadata(mode:.duet, cwd:home, dot: DotThread(profile:"default",channelID:"main",task:"核对产品更新说明",stopReason:"end_turn"))
        try JSONEncoder().encode(["preview-test":row]).write(to:index)
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite) }
        func check(_ ok: Bool, _ label: String) throws {
            if !ok { throw RPCError(label + " " + (store.error ?? "")) }
        }
        store.isConnected = true
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = false; prefs.clawdSounds = false; prefs.clawdVoice = false
        prefs.appearance = "light"
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: CGRect(x: 50, y: 50, width: 1280, height: 760), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .aqua); window.acceptsMouseMovedEvents = true
        // Occluded WK views pause their transition clock, including the
        // disclosure being checked here. Never activate the user's desktop.
        window.level = .floating
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func capture(_ name: String, panel: NSPanel? = nil) async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(480))
            guard #available(macOS 14.4, *) else { return }
            let content = try await SCShareableContent.currentProcess
            guard let source = content.windows.first(where: { $0.windowID == UInt32((panel ?? window).windowNumber) }) else { throw RPCError("Missing fixture window") }
            let filter = SCContentFilter(desktopIndependentWindow: source)
            let config = SCStreamConfiguration()
            config.width = Int(filter.contentRect.width); config.height = Int(filter.contentRect.height); config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func wait(_ label: String, _ check: () async throws -> Bool) async throws {
            for _ in 0..<220 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(35)) }
            throw RPCError("Timed out " + label + " " + (store.error ?? ""))
        }
        func web(_ condition: String) async throws -> WKWebView {
            var result: WKWebView?
            try await wait(condition) {
                for view in descendants(host).compactMap({ $0 as? WKWebView }) {
                    if (try? await view.evaluateJavaScript(condition)) as? Bool == true { result = view; return true }
                }
                return false
            }
            return result!
        }
        let sidebar = try await web("!!document.querySelector('.workspace-sidebar-chrome .workspace-mode')")
        func assertNoEntry(_ mode: String) async throws {
            try await wait("No Duet entry in " + mode) {
                try await sidebar.evaluateJavaScript("""
                    document.querySelector('.workspace-sidebar')?.dataset.workspace==='\(mode)' &&
                      !document.querySelector('[data-navigation-action=duet],.duet-mode,[data-navigation-action=dot]') &&
                      document.querySelectorAll('.workspace-mode [role=radio]').length===3
                    """) as? Bool == true
            }
        }
        func duetButton(_ mode: String, width: Int, click: Bool = false, hover: Bool = false) async throws {
            defaults.set(width, forKey: "sidebarPreferredWidth")
            try await wait("Duet header geometry") {
                try await sidebar.evaluateJavaScript("""
                    (()=>{
                        const entry=document.querySelector('.workspace-sidebar-chrome .duet-mode');
                        const group=document.querySelector('.workspace-mode');
                        if(!entry||entry.disabled||innerWidth!==\(width)||entry.closest('[data-workspace]').dataset.workspace!=='\(mode)')return false;
                        const r=entry.getBoundingClientRect(),m=group.getBoundingClientRect();
                        return r.top===10&&r.height===28&&r.width>=20&&r.left>=76&&r.right<=m.left&&
                          document.querySelectorAll('[data-navigation-action=duet]').length===1&&
                          entry.querySelectorAll('svg[data-part=main-channel-mark] path').length===2&&
                          entry.getAttribute('aria-label')==='Duet'
                    })()
                    """) as? Bool == true
            }
            let x = try await sidebar.evaluateJavaScript("(()=>{const r=document.querySelector('.duet-mode').getBoundingClientRect();return r.left+r.width/2})()") as! Double
            let point = sidebar.convert(NSPoint(x:x,y:sidebar.isFlipped ? 24 : sidebar.bounds.height - 24), to:nil)
            guard let frame = host.superview, let target = frame.hitTest(frame.convert(point, from:nil)),
                  target === sidebar || target.isDescendant(of: sidebar) else { throw RPCError("Titlebar intercepted Duet in " + mode + " at " + String(width)) }
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                    context:nil,eventNumber:1,clickCount:type == .mouseMoved ? 0 : 1,pressure:type == .leftMouseDown ? 1 : 0)!
            }
            if hover {
                let motion = try await sidebar.evaluateJavaScript("({button:typeof CSS!=='undefined',reduced:matchMedia('(prefers-reduced-motion:reduce)').matches,hasVector:document.querySelector('.duet-mode svg[data-part=main-channel-mark] path:last-child')!==null})") as! [String:Any]
                try check(motion["hasVector"] as? Bool == true, "Missing original Duet vector for hover")
                try check(motion["button"] as? Bool == true, "Missing titlebar style support")
            }
            if click {
                target.mouseDown(with:mouse(.leftMouseDown))
                target.mouseUp(with:mouse(.leftMouseUp))
            }
        }
        try await assertNoEntry("chat")
        try await capture("entry")
        store.switchMode(.code)
        try await assertNoEntry("code")
        store.switchMode(.bot)
        for width in [200,230,420,288] { try await duetButton("bot",width:width) }
        try await capture("bot-entry")
        store.botSetup.goal = "Keep this draft"
        try await duetButton("bot",width:288,click:true,hover:true)
        try await wait("Duet entry") { store.mode == .duet }
        try check(store.codeProvider == .pi && store.draft.isEmpty, "Duet ownership")
        try await assertNoEntry("duet")
        print("PASS: Bot-only titlebar entry, four widths, native click and hover")

        let fileURL = URL(fileURLWithPath:home).appendingPathComponent("产品更新记录.md")
        try "# 体验更新\n\n本次更新聚焦于文档阅读与预览。\n\n## 窗口适配\n\n- 窄屏：从底部上滑，给文档留出空间。\n- 宽屏：在当前工作区居中打开文档。\n- 在预览与源代码之间自由切换。\n\n## 交互体验\n\n关闭前后，原频道和草稿保持不变。".write(to:fileURL,atomically:true,encoding:.utf8)
        let file = LocalArtifact(url:fileURL)!
        store.artifactLibrary = [file]
        store.draft = "稍后把结论发给我"
        @MainActor func node(_ id: String) -> NSObject? {
            func visit(_ obj: Any) -> NSObject? {
                guard let n=obj as? NSObject else { return nil }
                if n.responds(to:NSSelectorFromString("accessibilityIdentifier")), n.value(forKey:"accessibilityIdentifier") as? String == id { return n }
                let children=((n.responds(to:NSSelectorFromString("accessibilityChildren")) ? n.value(forKey:"accessibilityChildren") : nil) ?? n.accessibilityAttributeValue(.children)) as? [Any] ?? []
                for child in children { if let found = visit(child) { return found } }
                return nil
            }
            return visit(host) ?? visit(window)
        }
        @MainActor func press(_ id:String) async throws {
            try await Task.sleep(for:.milliseconds(35))
            try await wait("AX "+id) { node(id) != nil }
            guard let target=node(id), (target as AnyObject).accessibilityPerformPress?() == true else { throw RPCError("press "+id) }
        }
        @MainActor func record(_ name:String) async throws {
            guard #available(macOS 14.4, *) else { return }
            let content = try await SCShareableContent.currentProcess
            guard let source = content.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else { throw RPCError("window") }
            let filter = SCContentFilter(desktopIndependentWindow: source)
            let config = SCStreamConfiguration()
            config.width = Int(filter.contentRect.width * 0.7);config.height=Int(filter.contentRect.height * 0.7);config.showsCursor=false
            var stills=[CGImage]()
            func snap() async throws {
                stills.append(try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config))
            }
            try await snap()
            try await press("duet.make.preview")
            try await wait("file") { store.previewFile?.id == file.id }
            let start = Date.now
            repeat { try await snap(); try await Task.sleep(for:.milliseconds(20)) } while Date.now.timeIntervalSince(start) < 0.95
            try await capture(name)
            guard let close = node("duet.document.close"),
                  let rect = close.value(forKey:"accessibilityFrame") as? NSValue else { throw RPCError("Missing sheet geometry") }
            // 288pt rail + 16pt leading inset. Centered mode has another
            // 86pt margin, while the narrow sheet is flush with the rail.
            let margin = rect.rectValue.minX - window.frame.minX - 288 - 16
            try check(name == "sheet" ? abs(margin) < 5 : margin > 65, "Unexpected document alignment")
            try await press("duet.document.source")
            try await Task.sleep(for:.milliseconds(160))
            try await snap()
            try await press("duet.document.preview")
            try await Task.sleep(for:.milliseconds(180))
            try await snap()
            try await press("duet.document.close")
            for _ in 0..<6 { try await snap(); try await Task.sleep(for:.milliseconds(35)) }
            try check(store.previewFile == nil && store.draft=="稍后把结论发给我", "close displaced draft")
            let url=output.appendingPathComponent(name+".gif")
            let gif=CGImageDestinationCreateWithURL(url as CFURL,"com.compuserve.gif" as CFString,stills.count,nil)!
            CGImageDestinationSetProperties(gif,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
            for i in stills.indices {
                CGImageDestinationAddImage(gif,stills[i],[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:(i==0 || i==stills.count-8 || i==stills.count-7 ? 0.45 : 0.08)]] as CFDictionary)
            }
            precondition(CGImageDestinationFinalize(gif))
            print("GIF",stills.count,url.path)
        }
        if !store.dot.panelOpen { try await press("dot.panel.toggle") }
        try await capture("before-make")
        try await press("duet.make")
        try await capture("make-grid")
        try await record("center")
        window.setContentSize(NSSize(width:810,height:610))
        try await Task.sleep(for:.milliseconds(500))
        if !store.dot.panelOpen {try await press("dot.panel.toggle")}
        try await record("sheet")
        try await press("duet.make.preview")
        try await Task.sleep(for:.milliseconds(95))
        try await press("duet.document.close")
        try await Task.sleep(for:.milliseconds(50))
        try await press("duet.make.preview")
        try await Task.sleep(for:.milliseconds(800))
        try check(store.previewFile?.id==file.id && node("duet.document.close") != nil,"interrupted")
        try await press("duet.document.close")
        prefs.motion="reduced";prefs.appearance="dark";window.appearance=NSAppearance(named:.darkAqua)
        try await Task.sleep(for:.milliseconds(500))
        try await press("duet.make.preview")
        try await capture("reduced-dark")
        try await press("duet.document.close")
        try await press("duet.tasks")
        store.sessionID="preview-test"
        store.transcript.items = [.init(id:"review",kind:.assistant,text:"## 更新说明\n\n宽窗口下，文档会在工作区居中展开。")]
        store.isRunning=true
        store.showDotPanel(.tasks)
        try await Task.sleep(for:.milliseconds(250))
        try await press("duet.task.preview")
        try check(store.dotTasks.first?.phase == .working, "Task not running")
        try await capture("task-running")
        store.transcript.items[0].text += "\n\n窄窗口则沿底部滑入，保留充足的阅读空间。"
        store.isRunning=false
        try check(store.dotTasks.first?.phase == .review, "Task not ready")
        try await capture("task-ready")
        try await press("duet.document.close")
        print("PASS: Bot → Duet → Make → file → source → preview → close; center/compact, quick reopen, dark reduced, draft retained")
    }
}

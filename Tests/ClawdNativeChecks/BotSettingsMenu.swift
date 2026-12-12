import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Exercise the real compact rail, original menu and native settings routing.
/// No Pi process, model request or real profile mutation is started.
@main struct BotSettingsMenuChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let out = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-settings-menu")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let suite = "plaude.bot-settings-menu." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = out.appendingPathComponent(suite + ".json")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        store.botTransport = { _ in .object(["bots": .array([]), "rooms": .array([]), "tasks": .array([]), "activity": .array([])]) }
        store.setInterfaceLocale("zh-CN"); store.isConnected = true; store.switchMode(.bot); store.prepareBotHome()
        store.botHomeStep = .task; store.botSetup.name = "菜单验收"; store.botSetup.goal = "保留第一件事的草稿"
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.appearance = "light"; prefs.motion = "reduced"; prefs.desktopClawdEnabled = false; prefs.clawdVoice = false; prefs.clawdSounds = false
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: .init(x: 30, y: 50, width: 940, height: 680), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        let foreground = NSWorkspace.shared.frontmostApplication
        window.isReleasedWhenClosed = false; window.contentView = host
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil); store.shutdown()
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options: []) }
        }
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func wait(_ label: String, _ check: () async throws -> Bool) async throws {
            for _ in 0..<180 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
            throw RPCError("Bot settings menu timed out: " + label)
        }
        var rail: WKWebView?
        try await wait("rail") {
            for web in views(host).compactMap({ $0 as? WKWebView }) {
                if (try? await web.evaluateJavaScript("!!document.querySelector('.bot-rail-settings')")) as? Bool == true { rail = web; return true }
            }; return false
        }
        let web = rail!
        func open() async throws -> WKWebView {
            _ = try await web.evaluateJavaScript("document.querySelector('.bot-rail-settings').click();true")
            try await wait("native account menu") { store.referenceMenu?.kind == "account" && store.showAccountMenu }
            precondition(!store.showSettings && store.page == .botHome && store.botHomeStep == .task)
            precondition(store.botSetup.name == "菜单验收" && store.botSetup.goal == "保留第一件事的草稿")
            var menu: WKWebView?
            try await wait("original menu contents") {
                for candidate in views(host).compactMap({ $0 as? WKWebView }) where candidate !== web {
                    if (try? await candidate.evaluateJavaScript("!!document.querySelector('[role=menu]') && ['设置','语言','了解更多','键盘快捷键'].every(t=>document.body.textContent.includes(t))")) as? Bool == true { menu = candidate; return true }
                }; return false
            }
            try await wait("expanded trigger") { (try await web.evaluateJavaScript("document.querySelector('.bot-rail-settings').getAttribute('aria-expanded')==='true'")) as? Bool == true }
            return menu!
        }
        let menu = try await open()
        let bounds = try await menu.evaluateJavaScript("(()=>{const e=document.querySelector('[role=menu]'),r=e.getBoundingClientRect();return {width:r.width,left:r.left,right:r.right,top:r.top,bottom:r.bottom,height:r.height,viewportWidth:innerWidth,viewportHeight:innerHeight}})()") as! [String: Double]
        precondition(bounds["width"]! >= 260 && bounds["width"]! <= 300 && bounds["left"]! >= 0 && bounds["right"]! <= bounds["viewportWidth"]! + 1)
        precondition(bounds["top"]! >= 0 && bounds["bottom"]! <= bounds["viewportHeight"]! + 1)
        let picture = try await menu.takeSnapshot(configuration: nil)
        try NSBitmapImageRep(data: picture.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("settings-menu.png"))
        host.layoutSubtreeIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("bot-settings-surface.png"))
        _ = try await menu.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].find(e=>e.textContent.includes('设置')).click();true")
        try await wait("settings chosen after menu dismissal") { store.showSettings && store.referenceMenu == nil && !store.showAccountMenu && store.nativeMenuDepth == 0 }
        precondition(store.botSetup.goal == "保留第一件事的草稿" && store.botHomeStep == .task)
        store.showSettings = false
        let reopened = try await open()
        _ = try await reopened.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].find(e=>e.textContent.includes('语言')).click();true")
        try await wait("language chosen from reopened menu") { store.accountSheet == "language" && store.referenceMenu == nil && store.nativeMenuDepth == 0 }
        precondition(!store.showSettings && store.botSetup.goal == "保留第一件事的草稿")
        let result: [String: Any] = ["passed": true, "scope": "Actual RootView, original menu in WKWebView and native callbacks; isolated preferences, no models", "gearOpensMenuBeforeSettings": true, "sharedPlaudeMenuContents": true, "boundedMenu": bounds, "settingsAction": true, "reopenLanguageAction": true, "draftAndStepRetained": true, "nativeMenuDepthBalanced": true]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("native.json"))
        print("PASS: Bot settings gear opens the original Plaude menu; settings/language route after dismissal, retain drafts and balance native menu lifetime")
    }
}

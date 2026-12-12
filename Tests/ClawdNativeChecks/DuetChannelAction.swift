import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct DuetChannelActionChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task {
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        let output = URL(fileURLWithPath: ".build/duet-channel-action")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let suite = "plaude.duet-cards." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? fm.removeItem(at: scratch) }
        defaults.set("zh-CN", forKey:"interfaceLocale")
        let index = scratch.appendingPathComponent("index.json")
        func task(_ title: String,_ channel: String = "main", _ owner: String = "default") -> SessionMetadata {
            .init(mode: .duet,cwd:scratch.path,dot:.init(profile:owner,channelID:channel,task:title),title:title)
        }
        try JSONEncoder().encode(["first":task("本周会议纪要与待办"),"next":task("审阅发布计划"),
                                  "other":task("其他频道的任务","other"),"outside":task("其他配置的任务","main","different")]).write(to:index)
        let store = AppStore(starting:false, defaults:defaults, sessionIndexURL:index)
        defer { store.shutdown() }
        let prefs = InterfacePreferences(defaults:defaults)
        prefs.desktopClawdEnabled = false; prefs.clawdSounds = false; prefs.appearance = "light"
        store.mode = .duet; store.dot.panelOpen = false; store.isConnected = true
        store.sessionID = "channel"; store.isRunning = true
        store.transcript.items = [.init(id:"request",kind:.user,text:"帮我看一下发布事项。"),.init(id:"work",kind:.thought,text:"整理原来的会议纪要。")]
        let host = NSHostingView(rootView: DotWorkspace { Text($0) }
            .environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: CGRect(x:180,y:120,width:520,height:650),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named:.aqua)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        func job(_ session: String, target: String = "main", running: Bool = false) -> PotsJob {
            PotsJob(.object(["id":.string(UUID().uuidString),"kind":.string("dot"),"target":.string(target),
                "title":.string(store.sessionRecords[session]?.title ?? session),"session":.string(session),
                "status":.string(running ? "running" : "done"),"at":.number(1000),"run":.number(1),"unread":.bool(!running)]))!
        }
        let first = job("first"), next = job("next"), waiting = job("next",running:true)
        guard DuetActionCard.next([first,waiting],profile:"default",channel:"main",hidden:[],owns:{ _ in true },awaiting:{ $0 == "next" }) == waiting else {
            throw RPCError("A real pending decision should take priority over a finished task")
        }
        store.potsJobs = [job("outside"),job("other",target:"other"),first,next]
        func nodes(_ object: Any) -> [NSObject] {
            guard let node = object as? NSObject else { return [] }
            let children = (node.responds(to:NSSelectorFromString("accessibilityChildren"))
                ? node.value(forKey:"accessibilityChildren") : node.accessibilityAttributeValue(.children)) as? [Any]
            return [node]+(children ?? []).flatMap(nodes)
        }
        func node(_ identifier: String) -> NSObject? {
            nodes(window).first { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) &&
                $0.value(forKey:"accessibilityIdentifier") as? String == identifier }
        }
        func wait(_ message:String, _ condition:()->Bool) async throws {
            for _ in 0..<100 {
                if condition() { return }
                try await Task.sleep(for:.milliseconds(30))
            }
            throw RPCError(message)
        }
        try await wait("Missing scoped card/header status",{node("duet.action.card") != nil && node("duet.mark.working") != nil})
        try await Task.sleep(for:.milliseconds(500))
        host.layoutSubtreeIfNeeded();host.displayIfNeeded()
        if let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) {
            host.cacheDisplay(in:host.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent("working-and-action.png"))
        }
        func hide() throws {
            guard let hide = node("duet.action.hide"),(hide as AnyObject).accessibilityPerformPress?() == true else {
                throw RPCError("Hide action missing")
            }
        }
        try hide()
        try await Task.sleep(for:.milliseconds(400))
        try await wait("Hiding one task should reveal the next",{node("duet.action.hide") != nil})
        try hide()
        try await wait("Hidden or out-of-scope task reappeared",{node("duet.action.card") == nil})
        guard store.potsJobs.count == 4,store.potsJobs.contains(first),store.potsJobs.contains(next) else {
            throw RPCError("Hiding the card mutated the scheduler")
        }
        store.isRunning = false
        try await wait("Working status did not clear",{node("duet.mark.working") == nil})
        print("PASS: channel/profile-scoped Duet action card, independent Hide, and real working badge")
    }
}

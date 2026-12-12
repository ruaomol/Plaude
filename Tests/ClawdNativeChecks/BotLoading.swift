import AppKit
import SwiftUI
import WebKit
import CryptoKit
import PiKit
@testable import Plaude

@MainActor private final class ReadinessProbe: ObservableObject {
    @Published var ready = false
    var events: [Bool] = []
    var failures = 0
    func receive(_ value: Bool) { ready = value; events.append(value) }
}
private struct LoadingHarness: View {
    @ObservedObject var probe: ReadinessProbe
    var room = false
    var body: some View {
        BotLoadingRegion(active: !probe.ready) {
            Group {
                if room { SidebarWebSurface(role: "botRoom", onContentReady: probe.receive, onContentFailure: { probe.failures += 1 }) }
                else { ChatTranscriptSurface(botSurface: true, onContentReady: probe.receive) }
            }
        }.background(Theme.canvas)
    }
}

@main struct BotLoadingChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-interface-polish-20261115")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "local.plaude.bot-loading." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("unused-loading-index.json"))
        let prefs = InterfacePreferences(defaults: defaults); prefs.desktopClawdEnabled = false
        defer { store.shutdown() }
        let probe = ReadinessProbe()
        store.mode = .bot; store.page = .conversation; store.sessionID = "loading-a"; store.isLoading = true
        store.draft = "不应受页面加载影响的草稿"
        let host = NSHostingView(rootView: LoadingHarness(probe: probe).environmentObject(store).environmentObject(prefs))
        let window = NSWindow(contentRect: .init(x: 40, y: 60, width: 780, height: 540), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.orderOut(nil) }
        @MainActor func require(_ value: Bool, _ message: String) throws { if !value { throw RPCError(message) } }
        @MainActor func wait(_ check: () async throws -> Bool, line: UInt = #line) async throws {
            for _ in 0..<260 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(15)) }
            throw RPCError("Loading check did not settle at line \(line)")
        }
        @MainActor func webs(_ view: NSView) -> [WKWebView] { (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap(webs) }
        var surface: WKWebView?
        try await wait { surface = webs(host).first; return (try await surface?.evaluateJavaScript("document.documentElement.dataset.botMode==='true'")) as? Bool == true }
        let chat = surface!
        _ = try await chat.evaluateJavaScript("window.documentIdentity='kept-chat';const original=window.plaudeUpdate;window.plaudeUpdate=s=>{window.lastBotSnapshot=s;original(s)};true")
        store.setInterfaceLocale("en-US")
        try await wait { (try await chat.evaluateJavaScript("!!window.lastBotSnapshot?.renderToken")) as? Bool == true }
        let firstToken = try await chat.evaluateJavaScript("window.lastBotSnapshot.renderToken") as! String
        try require(!probe.ready, "Bridge ready uncovered an empty loading conversation")
        let readyAt = ContinuousClock.now
        store.isLoading = false
        try await wait { probe.ready }
        let duration = readyAt.duration(to: .now).components
        let readinessSeconds = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        try require(readinessSeconds < 0.6, "Ready content waited for a decorative minimum duration")
        store.transcript.items = [.init(id: "loading-reply", kind: .assistant, text: "页面已准备好。")]
        try await wait { (try await chat.evaluateJavaScript("document.body.textContent.includes('页面已准备好')")) as? Bool == true }
        let beforeStream = probe.events.count
        store.transcript.items[0].text += "流式增量保留同一文档。"
        try await wait { (try await chat.evaluateJavaScript("document.body.textContent.includes('流式增量')")) as? Bool == true }
        try require(probe.ready && probe.events.count == beforeStream, "Streaming restarted the full-page loading transition")
        store.sessionID = "loading-b"; store.isLoading = true; store.transcript = Transcript()
        try await wait { guard !probe.ready else { return false }; return (try await chat.evaluateJavaScript("window.lastBotSnapshot.sessionID==='loading-b'")) as? Bool == true }
        let secondToken = try await chat.evaluateJavaScript("window.lastBotSnapshot.renderToken") as! String
        try require(firstToken != secondToken, "Session changed without invalidating the first-paint token")
        _ = try await chat.callAsyncJavaScript("window.webkit.messageHandlers.chat.postMessage({action:'rendered',value:old,sessionID:'loading-b'});", arguments: ["old": firstToken], in: nil, contentWorld: .page)
        try await Task.sleep(for: .milliseconds(60))
        try require(!probe.ready, "Stale document commit uncovered the new conversation")
        store.profile = "loading-profile"
        try await wait { (try await chat.evaluateJavaScript("window.lastBotSnapshot.renderToken")) as? String != secondToken }
        let profileToken = try await chat.evaluateJavaScript("window.lastBotSnapshot.renderToken") as! String
        try require(profileToken != secondToken && !probe.ready, "Same session ID in another profile reused readiness")
        store.isLoading = false
        try await wait { probe.ready }
        try require((try await chat.evaluateJavaScript("window.documentIdentity")) as? String == "kept-chat", "Navigation rebuilt the actual WebKit document")
        try require(store.draft == "不应受页面加载影响的草稿", "Loading replaced the draft")
        store.isLoading = true
        try await wait {
            guard !probe.ready, let token = try await chat.evaluateJavaScript("window.lastBotSnapshot.renderToken") as? String else { return false }
            return token != profileToken
        }
        let retryToken = try await chat.evaluateJavaScript("window.lastBotSnapshot.renderToken") as! String
        try require(retryToken != profileToken, "Empty-history retry reused a completed loading cycle")
        store.isLoading = false
        try await wait { probe.ready }
        let beforeReload = probe.events.count
        chat.reload()
        try await wait { probe.events.dropFirst(beforeReload).contains(false) && probe.ready }
        // An actual top-level renderer error releases the gate and leaves a
        // visible native failure, rather than an endless ring.
        _ = try await chat.evaluateJavaScript("window.dispatchEvent(new ErrorEvent('error',{message:'isolated renderer failure'}));true")
        try await wait { store.botError?.contains("isolated renderer failure") == true && probe.ready }
        store.botError = nil
        let rooms = try JSONDecoder().decode(JSON.self, from: Data(#"{"bots":[],"rooms":[{"id":"room-a","name":"A","memberIDs":[],"revision":"1"},{"id":"room-b","name":"B","memberIDs":[],"revision":"1"}],"tasks":[],"activity":[]}"#.utf8))
        store.botTransport = { fields in
            guard fields["action"]?.string == "room_snapshot" else { return rooms }
            return .object(["roomID": fields["room_id"] ?? .null, "roomRevision": fields["room_revision"] ?? .null,
                "roomState": .object([:]), "tasks": .array([]),
                "roomLog": .object(["cursor": .number(0), "events": .array([])])])
        }; store.isConnected = true
        await store.refreshBotTeam(); store.openBotRoom("room-a")
        probe.ready = false; probe.events = []
        host.rootView = LoadingHarness(probe: probe, room: true).environmentObject(store).environmentObject(prefs)
        var room: WKWebView?
        try await wait {
            room = webs(host).first { $0.url?.lastPathComponent == "bot-room.html" }
            guard probe.ready else { return false }
            return (try await room?.evaluateJavaScript("document.documentElement.dataset.botMode==='true'")) as? Bool == true
        }
        let roomWeb = room!
        _ = try await roomWeb.evaluateJavaScript("window.documentIdentity='kept-room';const original=window.plaudeSidebarUpdate;window.plaudeSidebarUpdate=s=>{window.lastBotSnapshot=s;original(s)};true")
        store.setInterfaceLocale(store.interfaceLocale == "zh-CN" ? "en-US" : "zh-CN")
        try await wait { (try await roomWeb.evaluateJavaScript("!!window.lastBotSnapshot?.renderToken")) as? Bool == true }
        let oldRoomToken = try await roomWeb.evaluateJavaScript("window.lastBotSnapshot.renderToken") as! String
        store.openBotRoom("room-b")
        try await wait { guard probe.ready else { return false }; return (try await roomWeb.evaluateJavaScript("window.lastBotSnapshot.roomID==='room-b'")) as? Bool == true }
        try require((try await roomWeb.evaluateJavaScript("window.lastBotSnapshot.renderToken")) as? String != oldRoomToken, "Room changed without invalidating readiness")
        try require((try await roomWeb.evaluateJavaScript("window.documentIdentity")) as? String == "kept-room", "Room handoff rebuilt the document")
        _ = try await roomWeb.evaluateJavaScript("window.plaudeSidebarUpdate=()=>{throw Error('failed room snapshot application')};true")
        store.openBotRoom("room-a")
        try await wait { probe.failures == 1 && probe.ready }
        try require(store.logs.contains("Bot room renderer:"), "A failed room snapshot left its first paint hanging")
        let beforeRoomReload = probe.events.count
        roomWeb.reload()
        try await wait { probe.events.dropFirst(beforeRoomReload).contains(false) && probe.ready }
        try require(probe.failures == 1, "Room reload failed to restore a usable renderer")

        store.setInterfaceLocale("zh-CN"); store.accountSheet = "shortcuts"
        let shortcutsHost = NSHostingView(rootView: SidebarWebSurface(role: "accountDocument").environmentObject(store))
        window.contentView = shortcutsHost; window.setContentSize(.init(width: 740, height: 650))
        var shortcuts: WKWebView?
        try await wait { shortcuts = webs(shortcutsHost).first; return (try await shortcuts?.evaluateJavaScript("document.body.textContent.includes('小 C（全局快捷键）')")) as? Bool == true }
        let modal = try await shortcuts!.evaluateJavaScript("(()=>{const region=document.querySelector('[role=region]'),rows=[...region.querySelectorAll('div.flex.items-center.justify-between')];return {rows:rows.map(r=>({label:r.firstChild.textContent,keys:[...r.querySelectorAll('kbd')].map(k=>k.textContent)})),height:region.clientHeight,total:region.scrollHeight,overflow:getComputedStyle(region).overflowY}})()") as! [String: Any]
        try require((modal["rows"] as? [[String: Any]])?.count == 21, "Shortcut rows did not use the original row component")
        try require((modal["total"] as? Double ?? 0) > (modal["height"] as? Double ?? 0) && modal["overflow"] as? String == "auto", "Expanded shortcut reference is not scrollable")
        _ = try await shortcuts!.evaluateJavaScript("const r=document.querySelector('[role=region]');r.scrollTop=r.scrollHeight;true")
        try await Task.sleep(for: .milliseconds(100))
        let rep = shortcutsHost.bitmapImageRepForCachingDisplay(in: shortcutsHost.bounds)!
        shortcutsHost.cacheDisplay(in: shortcutsHost.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("shortcuts-bottom.png"))
        try JSONSerialization.data(withJSONObject: modal, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("shortcuts.json"))

        @MainActor func ring(_ t: Double, dark: Bool, reduced: Bool = false) throws -> Data {
            let renderer = ImageRenderer(content: BotLoadingRing(time: t).frame(width: 116, height: 116).environment(\.colorScheme, dark ? .dark : .light).environment(\.plaudeReduceMotion, reduced))
            renderer.scale = 2
            guard let image = renderer.cgImage else { throw RPCError("Ring did not render") }
            return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
        }
        let frames = try [0.0, 1.4, 2.8].map { try ring($0, dark: false) }
        for (index, data) in frames.enumerated() { try data.write(to: folder.appendingPathComponent("ring-light-\(index).png")) }
        try ring(1.4, dark: true).write(to: folder.appendingPathComponent("ring-dark.png"))
        try require(Set(frames.map { SHA256.hash(data: $0).description }).count == 3, "Three-dimensional loading frames were identical")
        let reducedA = try ring(0, dark: false, reduced: true), reducedB = try ring(8, dark: false, reduced: true)
        try reducedA.write(to: folder.appendingPathComponent("ring-reduced-a.png")); try reducedB.write(to: folder.appendingPathComponent("ring-reduced-b.png"))
        let pixelsA = NSBitmapImageRep(data: reducedA)!, pixelsB = NSBitmapImageRep(data: reducedB)!
        let bytes = pixelsA.bytesPerRow * pixelsA.pixelsHigh
        // Metal's subpixel mesh antialiasing varies by up to 3/255 between
        // offscreen captures. A changing pose moves whole edges, not low bits.
        let changed = zip(UnsafeBufferPointer(start: pixelsA.bitmapData!, count: bytes), UnsafeBufferPointer(start: pixelsB.bitmapData!, count: bytes)).filter { abs(Int($0) - Int($1)) > 3 }.count
        try require(changed == 0, "Reduce motion still rotated or breathed (\(changed) changed pixel components)")
        // Sample the real SwiftUI presence transition, including the Canvas
        // clock continuing through removal, rather than testing easing constants.
        let presence = ReadinessProbe()
        // A small observed host makes state changes propagate through the same
        // generic gate used by the workspace, without a simulated web renderer.
        struct PresenceHarness: View {
            @ObservedObject var state: ReadinessProbe
            var body: some View { BotLoadingRegion(active: !state.ready) { Color.white }.background(Color.white).frame(width: 240, height: 240) }
        }
        let animatedHost = NSHostingView(rootView: PresenceHarness(state: presence).environment(\.plaudeReduceMotion, false))
        window.contentView = animatedHost; window.setContentSize(.init(width: 240, height: 240))
        @MainActor func sample(_ label: String, _ milliseconds: [Int]) async throws -> [[String: Double]] {
            var rows: [[String: Double]] = [], previous = 0
            for (index, elapsed) in milliseconds.enumerated() {
                try await Task.sleep(for: .milliseconds(elapsed - previous)); previous = elapsed
                animatedHost.layoutSubtreeIfNeeded()
                let bitmap = animatedHost.bitmapImageRepForCachingDisplay(in: animatedHost.bounds)!
                animatedHost.cacheDisplay(in: animatedHost.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("ring-\(label)-\(index).png"))
                var mass = 0.0
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
                    for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) {
                        if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) { mass += max(0, Double(c.redComponent - c.greenComponent)) }
                    }
                }
                rows.append(["milliseconds": Double(elapsed), "orangeMass": mass])
            }
            return rows
        }
        let entrance = try await sample("entrance", [1, 55, 120, 210, 330])
        presence.ready = true
        let exit = try await sample("exit", [1, 45, 100, 170, 290])
        let entranceMass = entrance.map { $0["orangeMass"]! }, exitMass = exit.map { $0["orangeMass"]! }
        try require((entranceMass.last ?? 0) > 10, "Actual loading ring never became visible")
        try require((exitMass.last ?? 1) < (entranceMass.last ?? 0) * 0.05, "Exiting ring remained over ready content")
        try require(exitMass.dropFirst().dropLast().contains { $0 > 1 && $0 < (exitMass.first ?? 0) * 0.95 }, "Loading ring disappeared without an intermediate exit frame")
        let report: [String: Any] = ["readinessSeconds": readinessSeconds, "initialSnapshot": true, "streamingRetainsDocument": true, "staleSessionCommitRejected": true, "profileScoped": true, "emptyHistoryRetry": true, "reload": true, "rendererFailureReleased": true, "roomHandoff": true, "draftPreserved": true, "shortcutRows": modal["rows"]!, "reducedMotionStatic": true, "entrance": entrance, "exit": exit]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("loading-verification.json"))
        print("PASS: Bot first-commit gate, session/profile fencing, retained streaming/room documents, failure release, real shortcut components and reduced-motion ring frames")
    }
}

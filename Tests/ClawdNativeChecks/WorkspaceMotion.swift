import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class MotionScene: ObservableObject {
    @Published var code = false
    @Published var reduced = false
}
private struct MotionWorkspace: View {
    @ObservedObject var scene: MotionScene
    var body: some View {
        Group {
            if scene.code { CodeWorkspaceView() }
            else { ChatWorkspace { Text("Conversation").frame(height: 48) } conversation: { Color.clear } }
        }.environment(\.plaudeReduceMotion, scene.reduced)
    }
}

/// Production Chat/Code panels in AppKit. No sends, tools or model requests.
@main struct WorkspaceMotionChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        let showWindow = CommandLine.arguments.contains("--show-window")
        app.setActivationPolicy(showWindow ? .accessory : .prohibited)
        Task { @MainActor in
            do { try await run(showWindow: showWindow); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
    @MainActor static func run(showWindow: Bool) async throws {
        let suite = "plaude.workspace-motion." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "independentRuntimeV1")
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temporary) }
        let folder = URL(fileURLWithPath: showWindow ? "Artifacts/workspace-motion-20261115" : ".build/workspace-motion-offscreen")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: temporary.appendingPathComponent("index.json"))
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = false; prefs.clawdSounds = false; prefs.clawdVoice = false
        store.workspace = temporary.path; store.isConnected = true; store.mode = .chat
        store.transcript.apply(.object(["sessionUpdate": .string("plan"), "entries": .array((0..<24).map { .object(["content": .string("Observed task \($0)"), "status": .string("pending")]) })]))
        let scene = MotionScene()
        let host = NSHostingView(rootView: MotionWorkspace(scene: scene).environmentObject(store).environmentObject(prefs))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1080, height: 600), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        if showWindow { window.orderBack(nil) } else { window.orderOut(nil) }
        defer { window.orderOut(nil); store.shutdown() }
        func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
        func require(_ value: Bool, _ message: String = "Workspace state mismatch") throws {
            if !value { throw RPCError(message) }
        }
        func wait(_ label: String, _ check: () async throws -> Bool) async throws {
            for _ in 0..<200 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(30)) }
            throw RPCError("Workspace motion timed out: " + label)
        }
        func find(_ selector: String) async throws -> WKWebView {
            var result: WKWebView?
            try await wait(selector) {
                for web in descendants(host).compactMap({ $0 as? WKWebView }) {
                    if (try? await web.callAsyncJavaScript("return !!document.querySelector(selector)", arguments: ["selector": selector], in: nil, contentWorld: .page)) as? Bool == true { result = web; return true }
                }
                return false
            }
            return result!
        }
        func render(_ name: String) throws -> Data {
            host.layoutSubtreeIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = bitmap.representation(using: .png, properties: [:])!
            try png.write(to: folder.appendingPathComponent(name + ".png")); return png
        }
        store.showChatActivity = true
        let activity = try await find("[data-testid=chat-activity]")
        try await Task.sleep(for: .milliseconds(500))
        let initial = try await activity.evaluateJavaScript("(()=>{const e=document.querySelector('.workspace-activity');e.scrollTop=137;window.motionIdentity=crypto.randomUUID();return {identity:motionIdentity,scroll:e.scrollTop}})()") as! [String: Any]
        try require((initial["scroll"] as? Double ?? 0) > 100, "Actual activity content did not scroll")
        store.showChatActivity = false
        var closingFrames = Set<Int>(), samples: [[String: Any]] = []
        for index in 0..<12 {
            try await Task.sleep(for: .milliseconds(20))
            closingFrames.insert(try render("chat-close-\(index)").hashValue)
            let r = activity.convert(activity.visibleRect, to: host)
            samples.append(["x": r.minX, "width": r.width, "height": r.height])
        }
        try await Task.sleep(for: .milliseconds(300))
        try require(descendants(host).contains { $0 === activity }, "Closing destroyed the real activity WebView")
        try require((try await activity.evaluateJavaScript("document.querySelector('.workspace-activity').inert")) as? Bool == true, "Hidden activity document is still interactive")
        store.showChatActivity = true
        try await Task.sleep(for: .milliseconds(500))
        try require(try await find("[data-testid=chat-activity]") === activity, "Reopening replaced activity state")
        let reopened = try await activity.evaluateJavaScript("({identity:motionIdentity,scroll:document.querySelector('.workspace-activity').scrollTop})") as! [String: Any]
        try require(reopened["identity"] as? String == initial["identity"] as? String && reopened["scroll"] as? Double == initial["scroll"] as? Double, "Activity lost its document or reading position")
        try require(closingFrames.count > 2, "Panel disappeared in a single frame")
        window.setContentSize(.init(width: 650, height: 500)); try await Task.sleep(for: .milliseconds(500))
        try require(try await find("[data-testid=chat-activity]") === activity, "Responsive activity layout rebuilt its document")
        for _ in 0..<5 {
            store.showChatActivity = false; try await Task.sleep(for: .milliseconds(35))
            store.showChatActivity = true; try await Task.sleep(for: .milliseconds(35))
        }
        try await Task.sleep(for: .milliseconds(500))
        try require(try await find("[data-testid=chat-activity]") === activity, "Interrupted activity changes duplicated a surface")

        store.showChatActivity = false; store.mode = .code; store.sessionID = "isolated-motion-code"
        store.draft = "Preserve main draft"; store.transcript.user("Cached fixture only")
        scene.code = true; window.setContentSize(.init(width: 1280, height: 760))
        store.showCodeEnvironment = true; store.toggleCodeSideChat()
        let rail = try await find("[data-testid=code-session-rail]"), side = try await find(".desktop-side-chat")
        _ = try await side.evaluateJavaScript("window.motionIdentity='retained-side-document';true")
        store.updateCodeSideChatDraft("Preserve side draft")
        try await wait("side draft") { (try await side.evaluateJavaScript("document.querySelector('textarea').value")) as? String == "Preserve side draft" }
        _ = try render("code-both-panels")
        let focusRevision = store.composerFocusRevision
        store.hideCodeSideChat(); store.showCodeEnvironment = false
        try await Task.sleep(for: .milliseconds(500))
        try require(store.composerFocusRevision > focusRevision && store.draft == "Preserve main draft")
        try require(descendants(host).contains { $0 === side } && descendants(host).contains { $0 === rail }, "Code closing destroyed panel state")
        try require((try await rail.evaluateJavaScript("document.querySelector('.desktop-session-rail').inert")) as? Bool == true, "Hidden Code rail is still interactive")
        try require((try await side.evaluateJavaScript("document.querySelector('.desktop-side-chat').inert && !document.querySelector('.desktop-side-chat').contains(document.activeElement)")) as? Bool == true, "Hidden side chat retained keyboard focus")
        store.toggleCodeSideChat(); store.showCodeEnvironment = true
        try await Task.sleep(for: .milliseconds(500))
        try require(try await find(".desktop-side-chat") === side)
        try require(try await find("[data-testid=code-session-rail]") === rail)
        try require((try await rail.evaluateJavaScript("!document.querySelector('.desktop-session-rail').inert")) as? Bool == true, "Reopened Code rail is still inert")
        window.setContentSize(.init(width: 680, height: 500)); try await Task.sleep(for: .milliseconds(500))
        try require(try await find(".desktop-side-chat") === side && descendants(host).contains { $0 === rail }, "Responsive Code panels rebuilt editors")
        try require((try await side.evaluateJavaScript("motionIdentity==='retained-side-document' && document.querySelector('textarea').value==='Preserve side draft'")) as? Bool == true)
        _ = try render("code-compact-side-chat")
        store.hideCodeSideChat(); try await Task.sleep(for: .milliseconds(500))
        try require(try await find("[data-testid=code-session-rail]") === rail)
        _ = try render("code-compact-rail")
        scene.reduced = true; window.appearance = NSAppearance(named: .darkAqua)
        try await wait("reduced motion document") { (try await rail.evaluateJavaScript("document.documentElement.dataset.reduceMotion==='true'")) as? Bool == true }
        store.showCodeEnvironment = false; try await Task.sleep(for: .milliseconds(60))
        store.showCodeEnvironment = true; try await Task.sleep(for: .milliseconds(60))
        try require(try await find("[data-testid=code-session-rail]") === rail)
        _ = try render("code-dark-reduced")
        let report: [String: Any] = ["passed": true, "scope": "Production Chat/Code views and original WKWebView components; no model execution", "activityScrollRetained": true, "activityResponsiveIdentity": true, "closingDistinctFrames": closingFrames.count, "activityFrames": samples, "interruptedToggles": 10, "codePanelIdentityRetained": true, "codeResponsiveIdentity": true, "separateDrafts": true, "hiddenSideChatInert": true, "focusReturned": true, "darkReduced": true]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("verification.json"))
        print("PASS: real Chat/Code panel motion, retained WebKit identity/scroll/editors across close and responsive layout, interrupted toggles, independent drafts, hidden focus and dark/reduced motion")
    }
}

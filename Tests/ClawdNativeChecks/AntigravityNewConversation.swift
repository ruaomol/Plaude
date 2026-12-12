import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct AntigravityNewConversationProbe {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await run()
                app.terminate(nil)
            } catch {
                fputs("FAIL: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    @MainActor private static func run() async throws {
        let io = FileManager.default
        let folder = io.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("plaude-ag-new-" + UUID().uuidString)
        let firstWorkspace = folder.appendingPathComponent("first-workspace")
        let nextWorkspace = folder.appendingPathComponent("next-workspace")
        let oldWorkspace = folder.appendingPathComponent("history-workspace")
        for directory in [firstWorkspace, nextWorkspace, oldWorkspace] {
            try io.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        defer { try? io.removeItem(at: folder) }
        let executable = folder.appendingPathComponent("fixture-agy")
        try fixture.write(to: executable, atomically: true, encoding: .utf8)
        try io.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)

        let suite = "plaude.antigravity.new." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "independentRuntimeV1")
        defaults.set(["group": "none"], forKey: "sidebarSettings.code")
        let manager = AntigravityACPManager(maxRuntimes: 4, executable: executable, geminiDirectory: folder.appendingPathComponent("gemini"))
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("sessions.json"),
                             antigravityManager: manager)
        defer { store.shutdown() }
        store.mode = .code
        store.codeProvider = .pi
        store.isConnected = true
        store.workspace = firstWorkspace.path
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = false
        let root = HStack(spacing: 0) {
            SidebarWebSurface().frame(width: 260)
            CodeWorkspaceView()
        }
        .environmentObject(store).environmentObject(prefs).environment(\.plaudeReduceMotion, true)
        let bounds = NSRect(x: 0, y: 0, width: 1060, height: 720)
        let host = NSHostingView(rootView: root)
        host.frame = bounds
        let window = NSWindow(contentRect: bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        func didReach(_ name: String) -> Bool { io.fileExists(atPath: folder.appendingPathComponent(name).path) }
        func release(_ name: String) throws { try Data().write(to: folder.appendingPathComponent(name), options: .atomic) }
        func receipt(_ name: String) throws -> JSON {
            try JSONDecoder().decode(JSON.self, from: Data(contentsOf: folder.appendingPathComponent(name)))
        }
        func sameWorkspace(_ path: String, as url: URL) -> Bool {
            SessionProjectPath.canonical(path) == SessionProjectPath.canonical(url.path)
        }
        defer { for gate in ["allow-catalog", "allow-history", "allow-second-prompt"] { try? release(gate) } }

        let sidebar = try await wait("Code sidebar") {
            guard let web = webView(in: host, page: "sidebar.html"),
                  try await javascript("!!document.querySelector('[data-navigation-action=new]')", in: web) else { return nil as WKWebView? }
            return web
        }
        store.selectCodeProvider(.antigravity)
        store.page = .sessions
        try await waitFor("catalog blocked in session/list") { didReach("catalog-started") && store.antigravityCatalogLoading }
        try require(!store.isLoading, "Catalog loading also blocked conversation loading state")
        try await clickNew(in: sidebar)
        try await waitFor("Web sidebar New during catalog load") { store.page == .conversation && store.sessionID == nil && !store.isLoading }

        store.draft = "First isolated prompt"
        try require(store.canSend, "The catalog blocked sending from a new draft")
        let first = Task { await store.send() }
        defer { first.cancel() }
        try await waitFor("first prompt completed before the catalog") {
            didReach("first-prompt.json") && !store.isRunning && store.transcript.items.contains(where: { $0.text == "First isolated reply" })
        }
        guard let firstID = store.sessionID else { throw RPCError("The first prompt did not create a conversation") }
        let firstReceipt = try receipt("first-prompt.json")
        try require(sameWorkspace(firstReceipt["cwd"].string, as: firstWorkspace) && firstReceipt["session"].string.hasPrefix("fresh-"),
                    "The first prompt used \(firstReceipt.pretty), expected a fresh session in \(firstWorkspace.path)")
        try release("allow-catalog")
        try await waitFor("delayed catalog merged without removing the new conversation") {
            !store.antigravityCatalogLoading && store.sidebarHistorySessions.contains(where: { $0.id == firstID }) &&
            store.sidebarHistorySessions.contains(where: { $0.id == "antigravity:slow-history" })
        }
        try require(store.sessionID == firstID, "A delayed catalog changed the active conversation")

        try await waitFor("old history in the native sidebar") {
            try await javascript("!!document.querySelector('[data-session-id=\"antigravity:slow-history\"]')", in: sidebar)
        }
        _ = try await sidebar.evaluateJavaScript("document.querySelector('[data-session-id=\"antigravity:slow-history\"]').click();void 0")
        try await waitFor("history replay blocked in session/load") {
            didReach("history-load.json") && store.sessionID == "antigravity:slow-history" && store.isLoading
        }
        let historyWorkspace = store.workspace
        let load = try receipt("history-load.json")
        try require(sameWorkspace(load["cwd"].string, as: oldWorkspace) && load["session"].string == "slow-history",
                    "History used \(load.pretty), expected slow-history in \(oldWorkspace.path)")
        try await clickNew(in: sidebar)
        try await waitFor("Web sidebar New during history replay") {
            store.sessionID == nil && !store.isLoading && store.showsConversationHome && store.transcript.items.isEmpty
        }

        store.useWorkspace(nextWorkspace.path)
        store.draft = "Second isolated prompt"
        try require(store.canSend, "The abandoned history replay blocked a second new prompt")
        let second = Task { await store.send() }
        defer { second.cancel() }
        try await waitFor("second prompt admitted independently of history") { didReach("second-prompt.json") && store.isRunning }
        guard let secondID = store.sessionID else { throw RPCError("The second prompt did not create a conversation") }
        let secondReceipt = try receipt("second-prompt.json")
        try require(secondID != firstID && secondID != "antigravity:slow-history" &&
                    sameWorkspace(secondReceipt["cwd"].string, as: nextWorkspace) && secondReceipt["session"].string.hasPrefix("fresh-") &&
                    secondReceipt["session"].string != firstReceipt["session"].string,
                    "The second prompt used \(secondReceipt.pretty), expected a separate fresh session in \(nextWorkspace.path)")

        try release("allow-history")
        try await waitFor("fixture sent delayed history replay") { didReach("history-returned") }
        let historyKey = AntigravityACPKey(profileID: store.profile, botID: "antigravity:slow-history", workspace: historyWorkspace)
        _ = try await manager.sessionSetup(key: historyKey, restoring: "slow-history")
        try release("allow-second-prompt")
        try await waitFor("second reply survived the delayed history result") {
            !store.isRunning && store.transcript.items.contains(where: { $0.text == "Second isolated reply" })
        }
        try require(store.sessionID == secondID && sameWorkspace(store.workspace, as: nextWorkspace) && !store.isLoading &&
                    store.error == nil && store.transcript.items.allSatisfy { !$0.text.contains("Old history") },
                    "A retired history result replaced the new conversation or its transcript")
        var transcriptView: WKWebView?
        do {
            try await waitFor("new conversation selected and rendered in WebKit") {
                guard let transcript = webView(in: host, page: "index.html") else { return false }
                transcriptView = transcript
                return try await javascript("Array.from(document.querySelectorAll('.ag-reply-prose')).some(reply=>reply.textContent.includes('Second isolated reply'))", in: transcript)
            }
        } catch {
            if let transcriptView {
                let state = try? await transcriptView.evaluateJavaScript("JSON.stringify({provider:document.documentElement.dataset.provider, text:document.body.innerText.substring(0,500)})")
                throw RPCError("\(error), transcript projection: \(state ?? "unavailable")")
            }
            throw error
        }
        await manager.close()
        print("PASS: Code sidebar New stays live during Antigravity catalog and history reads; both new prompts retain their native sessions and workspaces")
    }

    @MainActor private static func clickNew(in web: WKWebView) async throws {
        try await waitFor("enabled sidebar New action") {
            try await javascript("""
                (() => { const button=document.querySelector('[data-navigation-action=new]');
                return !!button && !button.disabled && button.getAttribute('aria-disabled')!=='true'; })()
                """, in: web)
        }
        _ = try await web.evaluateJavaScript("document.querySelector('[data-navigation-action=new]').click();void 0")
    }

    @MainActor private static func javascript(_ source: String, in web: WKWebView) async throws -> Bool {
        (try await web.evaluateJavaScript(source)) as? Bool == true
    }

    @MainActor private static func webView(in view: NSView, page: String) -> WKWebView? {
        if let web = view as? WKWebView, web.url?.lastPathComponent == page { return web }
        for child in view.subviews {
            if let web = webView(in: child, page: page) { return web }
        }
        return nil
    }

    private static func require(_ valid: Bool, _ reason: String) throws {
        guard valid else { throw RPCError(reason) }
    }

    @MainActor private static func waitFor(_ label: String, _ check: () async throws -> Bool) async throws {
        let _: Bool = try await wait(label) { try await check() ? true : nil }
    }

    @MainActor private static func wait<T>(_ label: String, _ value: () async throws -> T?) async throws -> T {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if let result = try? await value() { return result }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw RPCError("Timed out waiting for " + label)
    }

    private static let fixture = #"""
    #!/usr/bin/env python3
    import json
    import os
    from pathlib import Path
    import sys
    from time import monotonic, sleep

    root = Path(__file__).resolve().parent
    cwd = str(Path.cwd())
    fresh_session = "fresh-" + str(os.getpid())

    def gate(name):
        deadline = monotonic() + 20
        while not (root / name).exists():
            if monotonic() > deadline:
                raise TimeoutError(name)
            sleep(0.02)

    def mark(name, payload):
        output = root / name
        temporary = output.with_suffix(output.suffix + ".ready")
        temporary.write_text(json.dumps(payload))
        temporary.replace(output)

    def emit(message):
        print(json.dumps(dict(jsonrpc="2.0", **message)), flush=True)

    def update(session, kind, text):
        emit(dict(method="session/update", params=dict(sessionId=session, update=dict(
            sessionUpdate=kind, content=dict(type="text", text=text)))))

    for line in sys.stdin:
        request = json.loads(line)
        method = request.get("method")
        params = request.get("params", {})
        if method == "initialize":
            value = dict(protocolVersion=1, agentCapabilities=dict(loadSession=True))
        elif method == "session/new":
            value = dict(sessionId=fresh_session, configOptions=[])
        elif method == "session/list":
            value = dict(sessions=[dict(sessionId="slow-history", title="Delayed Antigravity history",
                                        cwd=str(root / "history-workspace"), updatedAt="2026-11-22T19:00:00Z")])
            mark("catalog-started", value)
            gate("allow-catalog")
        elif method == "session/load":
            session = params.get("sessionId")
            mark("history-load.json", dict(cwd=cwd, session=session))
            gate("allow-history")
            update(session, "user_message_chunk", "Old history prompt")
            update(session, "agent_message_chunk", "Old history reply")
            value = dict(configOptions=[])
        elif method == "session/prompt":
            text = params["prompt"][0]["text"]
            first = text == "First isolated prompt"
            session = params.get("sessionId")
            mark("first-prompt.json" if first else "second-prompt.json", dict(cwd=cwd, session=session, text=text))
            if not first:
                gate("allow-second-prompt")
            update(session, "agent_message_chunk", "First isolated reply" if first else "Second isolated reply")
            value = dict(stopReason="end_turn")
        else:
            value = {}
        if "id" in request:
            emit(dict(id=request["id"], result=value))
        if method == "session/load":
            mark("history-returned", value)
    """#
}

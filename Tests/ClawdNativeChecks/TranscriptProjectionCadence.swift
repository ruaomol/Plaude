import AppKit
import Combine
import PiKit
import WebKit
@testable import Plaude

@main struct TranscriptProjectionCadenceChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await run(); exit(EXIT_SUCCESS) }
            catch { print("FAIL: \(error)"); exit(EXIT_FAILURE) }
        }
        app.run()
    }

    @MainActor private static func run() async throws {
        let suite = "plaude.transcript-cadence." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw RPCError("Missing isolated defaults") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let preferences = InterfacePreferences(defaults: defaults)
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"))
        store.sessionID = "cadence-a"
        store.isConnected = true
        for index in 0..<80 {
            store.transcript.user("Fixture prompt \(index)")
            store.transcript.items.append(.init(kind: .assistant, text: "Fixture answer \(index)"))
        }
        store.isRunning = true

        let coordinator = ChatTranscriptSurface.Coordinator(store: store)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(coordinator, name: "chat")
        configuration.setURLSchemeHandler(coordinator, forURLScheme: "plaude-chat")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 960, height: 640), configuration: configuration)
        coordinator.surfaceView = web
        web.navigationDelegate = coordinator
        defer { coordinator.invalidate(); configuration.userContentController.removeScriptMessageHandler(forName: "chat") }
        func update(width: CGFloat = 100) {
            coordinator.update(store: store, preferences: preferences, dark: false, reducedMotion: true,
                               transcriptMode: "normal", bottomInset: width, dockTopInset: 12)
        }
        func bodyContains(_ literal: String) async -> Bool {
            let result = try? await web.callAsyncJavaScript("return document.body.innerText.includes(needle)",
                                                            arguments: ["needle": literal], in: nil, contentWorld: .page)
            return result as? Bool == true
        }
        func wait(_ label: String, condition: () async -> Bool) async throws {
            for _ in 0..<120 {
                if await condition() { return }
                try await Task.sleep(for: .milliseconds(30))
            }
            throw RPCError("Timed out: " + label)
        }

        web.load(URLRequest(url: coordinator.surfaceURL))
        update()
        try await wait("initial history") { await bodyContains("Fixture answer 79") }
        let baseline = coordinator.builtSnapshotCount
        let start = ProcessInfo.processInfo.systemUptime
        for index in 0..<120 {
            store.transcript.items[159].text += " delta-\(index) "
            update(width: 100 + CGFloat(index % 3))
        }
        let mainThreadInputMS = (ProcessInfo.processInfo.systemUptime - start) * 1_000
        try await wait("last streaming delta") { await bodyContains("delta-119") }
        let count = coordinator.builtSnapshotCount - baseline
        let retainedEarlierTurn = await bodyContains("Fixture answer 78")
        let retainedFirstDelta = await bodyContains("delta-0")
        guard count == 1, retainedEarlierTurn, retainedFirstDelta else {
            throw RPCError("Burst projected \(count) times; preceding turn: \(retainedEarlierTurn); first delta: \(retainedFirstDelta)")
        }
        for _ in 0..<100 { update(width: 102) }
        try await Task.sleep(for: .milliseconds(75))
        guard coordinator.builtSnapshotCount - baseline == 1 else { throw RPCError("Identical projections should stay idle") }

        store.isRunning = false
        store.botTransport = { _ in .object(["bots": .array([]), "rooms": .array([])]) }
        await store.refreshBotTeam()
        var publications = 0
        let subscription = store.objectWillChange.sink { publications += 1 }
        for _ in 0..<20 { await store.refreshBotTeam() }
        subscription.cancel()
        guard publications == 0 else { throw RPCError("Unchanged polls republished the workspace: \(publications)") }

        let report: [String: Any] = ["historyRows": 160, "streamingUpdates": 120, "newProjections": count,
                                     "inputWorkMilliseconds": mainThreadInputMS, "identicalUpdateCount": 100,
                                     "identicalBotPolls": 20, "unchangedBotPublications": publications]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }
}

import AppKit
import Combine
import PiKit
@testable import Plaude
@testable import PiriAssistant

/// The production Orb controller's hide port must be a no-op without an owned
/// toolbar/menu, including while a voice call blocks selection. No microphone.
@main struct CallUIQuiescenceChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let suite = "local.plaude.call-quiescence." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = URL(fileURLWithPath: "Artifacts/cuet-duet")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("unused-quiescence-index.json"))
        defer { store.shutdown() }
        let controller = PiriController(settings: .shared)
        let monitor = PiriSelectionGestures(controller: controller, openSettings: {})
        monitor.host = CuetSelectionHost(owner: { nil }, actions: { _ in preconditionFailure("Blocked selection") },
            review: { _, _, _ in preconditionFailure("Blocked region") }, menuWindow: { _ in nil },
            closeMenu: { window in
                if let menu = store.referenceMenu, menu.sourceView?.window === window { menu.closePresentation?() }
            })
        defer { monitor.stop() }
        store.nativeMenuDepth = 3
        var updates = 0
        let subscription = store.objectWillChange.sink { updates += 1; precondition(updates < 100, "Selection hide re-entered AppStore indefinitely") }
        defer { subscription.cancel() }
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<100 { monitor.stop(); monitor.refreshOwner() }
        try await Task.sleep(for: .milliseconds(250))
        precondition(updates == 0 && store.nativeMenuDepth == 3 && store.referenceMenu == nil, "Unowned/nil selection menu wrote to AppStore")
        let detachedMainSource = NSView()
        let foreignMenu = ReferenceMenuRequest(kind: "main-selection-fixture", screenAnchor: .zero, rowID: nil, sourceView: detachedMainSource, returnResponder: nil)
        store.referenceMenu = foreignMenu
        let beforeForeign = updates
        for _ in 0..<20 { monitor.stop(); monitor.refreshOwner() }
        try await Task.sleep(for: .milliseconds(50))
        precondition(store.referenceMenu === foreignMenu && store.nativeMenuDepth == 3 && updates == beforeForeign, "Global selection dismissed a main-interface menu with no window")
        let report: [String: Any] = ["passed": true, "scope": "Shared Cuet selection host blocked by call, with no toolbar ever created", "repeatedDismissAndConfigure": 100, "idleAppStorePublications": beforeForeign-1, "mainInterfaceMenuPreserved": true, "foreignMenuDepthPreserved": true, "elapsedMS": (ProcessInfo.processInfo.systemUptime-start)*1000]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("ui-quiescence.json"))
        print("PASS: 100 hidden selection refreshes publish zero AppStore changes; no nil-menu feedback loop")
    }
}

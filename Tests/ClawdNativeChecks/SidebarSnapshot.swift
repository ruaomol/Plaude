import AppKit
import PiKit
import WebKit
@testable import Plaude

@main struct SidebarSnapshotChecks {
    @MainActor static func main() throws {
        let key = "local.plaude.sidebar-snapshot." + UUID().uuidString
        let defaults = UserDefaults(suiteName: key)!
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(key, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: key)
            try? FileManager.default.removeItem(at: directory)
        }
        let index = directory.appendingPathComponent("index.json")
        let sessions = (0..<400).map { number in
            SessionSummary(id: "session-\(number)", title: "Fixture session \(number)", cwd: directory.path, updatedAt: "2026-11-18T01:00:00Z")
        }
        let records = Dictionary(uniqueKeysWithValues: sessions.enumerated().map { number, session in
            (session.id, SessionMetadata(mode: number.isMultiple(of: 2) ? .code : .chat, cwd: session.cwd))
        })
        try JSONEncoder().encode(records).write(to: index)
        defaults.set(true, forKey: "independentRuntimeV1")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        store.isConnected = true
        store.sessions = sessions
        store.mode = .chat
        let sidebar = SidebarWebSurface.Coordinator(store: store, role: "sidebar")
        let chat = sidebar.snapshot()
        let chatRows = chat["sessions"] as? [[String: Any]] ?? []
        precondition(chatRows.count == sessions.count)
        precondition(chatRows.allSatisfy { $0["opened"] == nil && ($0["project"] as? String ?? "").isEmpty })
        store.setSidebarSetting("group", value: "project")
        let projectGrouped = sidebar.snapshot()["sessions"] as? [[String: Any]] ?? []
        precondition(projectGrouped.filter { !($0["project"] as? String ?? "").isEmpty }.count == sessions.count / 2)

        store.mode = .code
        store.registerWorkspaceSession(sessions[0].id)
        let code = sidebar.snapshot()
        precondition((code["projects"] as? [[String: String]])?.first?["path"] == SessionProjectPath.canonical(directory.path))
        precondition((code["sessions"] as? [[String: Any]])?.count == sessions.count)
        precondition(code["sections"] as? [String] == [])
        precondition(code["botCoworkers"] == nil)

        let elapsedAt = ProcessInfo.processInfo.systemUptime
        var scalarSize = 0
        let sceneRoles = ["approvalTrigger", "settingsNavigation", "accountDocument", "popup"]
        let coordinators = sceneRoles.map { SidebarWebSurface.Coordinator(store: store, role: $0) }
        let iterations = 100
        for _ in 0..<iterations {
            for coordinator in coordinators {
                let snapshot = coordinator.snapshot()
                precondition(snapshot["sessions"] == nil && snapshot["projects"] == nil && snapshot["botCoworkers"] == nil)
                scalarSize += try JSONSerialization.data(withJSONObject: snapshot, options: .sortedKeys).count
            }
        }
        let scalarMilliseconds = (ProcessInfo.processInfo.systemUptime - elapsedAt) * 1000
        precondition(coordinators[0].snapshot()["busy"] as? Bool == false)
        precondition(coordinators[1].snapshot()["settingsPage"] as? String == store.settingsDestination)
        precondition(coordinators[2].snapshot()["document"] == nil)
        store.openAccountSheet("shortcuts")
        precondition(coordinators[2].snapshot()["document"] as? String == "shortcuts")
        store.accountSheet = nil

        // A row menu still receives the native tab membership and project.
        // Construct the window solely for coordinate conversion and never show it.
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 20, y: 20, width: 500, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let web = WKWebView(frame: window.contentView!.bounds)
        window.contentView = web
        let popup = coordinators[3]
        popup.sidebar = web
        let menu = ReferenceMenuRequest(kind: "row", screenAnchor: CGRect(x: 30, y: 40, width: 20, height: 20),
                                        rowID: sessions[0].id, sourceView: web, returnResponder: nil)
        store.referenceMenu = menu
        let rowMenu = popup.snapshot()
        let menuRow = rowMenu["row"] as? [String: Any]
        precondition(rowMenu["popupID"] as? String == menu.id.uuidString)
        precondition(rowMenu["sessions"] == nil)
        precondition(menuRow?["id"] as? String == sessions[0].id && menuRow?["opened"] as? Bool == true)
        precondition(menuRow?["project"] as? String == SessionProjectPath.canonical(directory.path))
        menu.externalPresentation = true
        precondition(popup.snapshot()["popup"] == nil)
        store.referenceMenu = nil

        store.mode = .bot
        let bot = sidebar.snapshot()
        precondition(bot["sessions"] == nil && bot["projects"] == nil)
        precondition((bot["botCoworkers"] as? [[String: Any]])?.isEmpty == true)
        precondition((bot["botRooms"] as? [[String: Any]])?.isEmpty == true)

        var queue = SidebarSnapshotQueue()
        precondition(!queue.canProject(force: true))
        queue.documentReady()
        precondition(queue.canProject(force: true))
        let oldGeneration = queue.beginSend()
        for _ in 0..<500 { precondition(!queue.canProject(force: false)) }
        precondition(!queue.canProject(force: true))
        precondition(queue.completeSend() == true)
        precondition(queue.canProject(force: false))
        _ = queue.beginSend()
        precondition(!queue.canProject(force: false))
        queue.beginDocument()
        precondition(queue.generation != oldGeneration && !queue.canProject(force: false))
        queue.documentReady()
        precondition(queue.canProject(force: false))
        _ = queue.beginSend()
        precondition(queue.completeSend() == nil)

        let report: [String: Any] = [
            "source": "Production sidebar snapshot and queue with 400 synthetic catalog rows, no visible window or model",
            "secondarySceneProjections": iterations * sceneRoles.count,
            "baselineSecondaryHistoryRows": iterations * (sceneRoles.count - 1) * sessions.count,
            "currentSecondaryHistoryRows": 0,
            "scalarTotalBytes": scalarSize,
            "scalarWallMilliseconds": scalarMilliseconds,
            "queuedInvalidations": 501,
            "followUpProjections": 1,
        ]
        print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: .sortedKeys), as: UTF8.self))
    }
}

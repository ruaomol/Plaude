import SwiftUI
import AppKit
import PiKit

struct CodeFilesPanel: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var state: WorkspaceState
    var detached = false
    var workspaceRoot: String?
    var dismissPanel: (() -> Void)? = nil
    private var root: String { workspaceRoot ?? store.workspace }
    @ViewState private var query = ""
    private var snapshot: [String: Any] {
        ["scene": "files", "workspaceRoot": root, "locale": store.interfaceLocale, "sessionID": store.sessionID ?? "", "files": state.browserRows,
         "selectedPath": store.previewFile?.url.path ?? "", "detached": detached || dismissPanel != nil, "expanded": store.codeExpandedPane == "files",
         "searching": state.searchingFiles, "truncated": state.fileResultsTruncated]
    }
    var body: some View {
        CodePanelWebSurface(snapshot: snapshot) { action, value in
            switch action {
            case "close":
                if let dismissPanel { dismissPanel() }
                else if detached { CodePanelWindowController.shared.close("files", workspace: root) }
                else { store.showInspector = false }
            case "expand": if dismissPanel == nil { store.codeExpandedPane = store.codeExpandedPane == "files" ? nil : "files" }
            case "detach": if dismissPanel == nil { CodePanelWindowController.shared.openFiles(store: store) }
            case "query": query = value; Task { await state.searchFiles(value, root: root) }
            case "directory": Task { await state.toggleDirectory(value, root: root) }
            case "refresh": Task { await state.refresh(root: root); await state.searchFiles(query, root: root) }
            case "folder": NSWorkspace.shared.open(URL(fileURLWithPath: root))
            case "open", "reveal":
                guard let url = state.scopedBrowserFile(value, root: root) else { return }
                if action == "reveal" { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                else if let file = LocalArtifact(url: url) { store.previewFile = file }
            case "copy":
                let paths = value.split(separator: "\n").map(String.init)
                guard paths.allSatisfy({ state.scopedBrowserFile($0, root: root) != nil }) else { return }
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string)
            case "error": store.error = "Code 文件面板：" + value
            default: break
            }
        }
    }
}
enum CodePanelPreferences {
    static func disclosures(_ scope: String) -> [String: Bool] { UserDefaults.standard.dictionary(forKey: "codePanel." + scope) as? [String: Bool] ?? [:] }
    static func remember(_ value: String, scope: String) {
        guard let data = value.data(using: .utf8), let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = row["name"] as? String, let open = row["open"] as? Bool, ["environment", "context", "changes", "progress", "folder"].contains(name) else { return }
        var saved = disclosures(scope); saved[name] = open; UserDefaults.standard.set(saved, forKey: "codePanel." + scope)
    }
}
struct CodeSavedEnvironment: Codable, Identifiable {
    var id: String
    var name: String
    var workspace: String
    var additionalFolders: [String]
    var useWorktree: Bool
}
@MainActor enum CodeEnvironmentArchive {
    static var environments: [CodeSavedEnvironment] {
        guard let data = UserDefaults.standard.data(forKey: "code.savedEnvironments"), let rows = try? JSONDecoder().decode([CodeSavedEnvironment].self, from: data) else { return [] }
        return rows
    }
    static func save(store: AppStore) {
        let workspace = store.workspace, folders = store.codeAdditionalFolders, worktree = store.codeUseWorktree
        store.presentConfirmation(.init(title: "保存环境", message: "下次新建 Code 会话时可直接使用此工作文件夹和附加文件夹。", confirmLabel: "保存", field: .init(label: "环境名称", value: store.workspaceName, maximum: 80)) { name in
            var rows = environments
            let existing = rows.first(where: { $0.name == name })?.id ?? UUID().uuidString
            rows.removeAll { $0.id == existing }
            rows.append(CodeSavedEnvironment(id: existing, name: name, workspace: workspace, additionalFolders: folders, useWorktree: worktree))
            UserDefaults.standard.set(try JSONEncoder().encode(rows), forKey: "code.savedEnvironments")
            store.showCodeEnvironment = false
        })
    }
    static func apply(_ id: String, store: AppStore) {
        guard !store.busy, let environment = environments.first(where: { $0.id == id }) else { return }
        store.useWorkspace(environment.workspace)
        guard store.workspace == environment.workspace else { return }
        store.codeAdditionalFolders = environment.additionalFolders.filter(PiRuntime.isExistingDirectory)
        store.codeUseWorktree = environment.useWorktree
    }
}
@MainActor final class CodePanelWindowController: NSObject, NSWindowDelegate {
    static let shared = CodePanelWindowController()
    private var windows: [String: NSWindow] = [:]
    private var restore: [String: () -> Void] = [:]
    private func key(_ kind: String, _ workspace: String) -> String { kind + ":" + workspace }
    func openFiles(store: AppStore) { open("files", store: store) }
    func openChanges(store: AppStore) { open("changes", store: store) }
    func openTerminal(store: AppStore) { open("terminal", store: store) }
    private func open(_ kind: String, store: AppStore) {
        let workspace = store.workspace, identity = key(kind, workspace), state = WorkspaceState()
        if let window = windows[identity] { window.makeKeyAndOrderFront(nil); return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: kind == "changes" ? 760 : 600, height: 680), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = (kind == "changes" ? "Changes" : kind == "terminal" ? "Terminal" : "Files") + " · " + store.workspaceName
        window.identifier = NSUserInterfaceItemIdentifier(identity)
        window.minSize = NSSize(width: 340, height: 260); window.setFrameAutosaveName("code-" + kind + "-window")
        if kind == "changes" { window.contentView = NSHostingView(rootView: CodeChangesPanel(state: state, detached: true, workspaceRoot: workspace).environmentObject(store)) }
        else if kind == "terminal" { window.contentView = NSHostingView(rootView: CodeShellPanel(session: store.codeShells.session(workspace), detached: true).environmentObject(store)) }
        else { window.contentView = NSHostingView(rootView: CodeFilesPanel(state: state, detached: true, workspaceRoot: workspace).environmentObject(store)) }
        window.isReleasedWhenClosed = false; window.delegate = self
        windows[identity] = window
        restore[identity] = { [weak store] in
            guard let store, store.workspace == workspace else { return }
            if kind == "changes" { store.showCodeChanges = true } else if kind == "terminal" { store.showCodeTerminal = true } else { store.showInspector = true }
        }
        if kind == "changes" { store.showCodeChanges = false } else if kind == "terminal" { store.showCodeTerminal = false } else { store.showInspector = false }
        store.codeExpandedPane = nil
        window.center(); window.makeKeyAndOrderFront(nil)
        Task { await state.refresh(root: workspace) }
    }
    func close(_ kind: String, workspace: String) { windows[key(kind, workspace)]?.close() }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let identity = window.identifier?.rawValue else { return }
        windows.removeValue(forKey: identity); restore.removeValue(forKey: identity)?()
    }
}

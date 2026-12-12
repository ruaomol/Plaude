import SwiftUI
import AppKit
import PiKit

/// Git is native; patch parsing, file headers and diff painting are the pinned
/// desktop implementation inside the same offline WebKit surface as Files.
struct CodeChangesPanel: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var state: WorkspaceState
    var detached = false
    var workspaceRoot: String?
    var dismissPanel: (() -> Void)? = nil
    @ViewState private var patches: [String: String] = [:]
    @ViewState private var patchErrors: [String: String] = [:]
    private var root: String { workspaceRoot ?? store.workspace }
    private var snapshot: [String: Any] {
        ["scene": "changes", "locale": store.interfaceLocale, "sessionID": store.sessionID ?? "", "branch": state.branch,
         "git": state.isGit, "additions": state.additions, "deletions": state.deletions, "failure": state.failure ?? "",
         "detached": detached || dismissPanel != nil, "expanded": store.codeExpandedPane == "changes", "patches": patches, "patchErrors": patchErrors,
         "changes": state.changes.map { file -> [String: Any] in
             ["path": file.path, "previousPath": file.previousPath ?? "", "revision": file.revision, "additions": file.additions,
              "deletions": file.deletions, "binary": file.binary, "removed": file.status.contains("D")]
         }]
    }
    var body: some View {
        CodePanelWebSurface(snapshot: snapshot) { action, value in
            switch action {
            case "close":
                if let dismissPanel { dismissPanel() }
                else if detached { CodePanelWindowController.shared.close("changes", workspace: root) }
                else { store.showCodeChanges = false }
            case "expand": if dismissPanel == nil { store.codeExpandedPane = store.codeExpandedPane == "changes" ? nil : "changes" }
            case "detach": if dismissPanel == nil { CodePanelWindowController.shared.openChanges(store: store) }
            case "refresh": Task { await state.refresh(root: root) }
            case "folder": NSWorkspace.shared.open(URL(fileURLWithPath: root))
            case "openChanged":
                guard let change = state.changes.first(where: { $0.path == value }), !change.status.contains("D"), let url = try? GitRepository.scopedFile(value, root: root) else { return }
                if let artifact = LocalArtifact(url: url) { store.previewFile = artifact }
            case "patch":
                guard let data = value.data(using: .utf8), let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let path = request["path"] as? String, let file = state.changes.first(where: { $0.path == path }), !file.binary else { return }
                let whitespace = request["whitespace"] as? Bool ?? false, capturedRoot = root
                let key = file.path + ":" + file.revision + ":" + String(whitespace)
                Task {
                    do {
                        let text = try await Task.detached { try GitRepository.patch(file, root: capturedRoot, ignoreWhitespace: whitespace) }.value
                        guard root == capturedRoot, state.changes.contains(where: { $0.path == file.path && $0.revision == file.revision }) else { return }
                        patches[key] = text
                    } catch { patchErrors[key] = error.localizedDescription }
                }
            case "error": store.error = "Code 差异面板：" + value
            default: break
            }
        }.onChange(of: root) { _, _ in patches = [:]; patchErrors = [:] }
            .onChange(of: state.changes.map { $0.path + ":" + $0.revision }) { _, _ in
                let prefixes = state.changes.map { $0.path + ":" + $0.revision + ":" }
                patches = patches.filter { key, _ in prefixes.contains(where: { key.hasPrefix($0) }) }
                patchErrors = patchErrors.filter { key, _ in prefixes.contains(where: { key.hasPrefix($0) }) }
            }
    }
}

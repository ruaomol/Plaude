import SwiftUI
import AppKit
import PiKit

/// 5.11492.5's actual rail card, sorting, disclosure and progress components.
/// Native files, usage and commands enter only through this session projection.
struct CodeSessionRail: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var state: WorkspaceState
    let presented: Bool
    @ViewState private var outputs: [LocalArtifact] = []
    @ViewState private var skills: [String] = []
    @ViewState private var connectors: [JSON] = []
    private struct Revision: Equatable { var session: String?; var workspace: String; var items: [TranscriptItem] }
    private var revision: Revision { .init(session: store.sessionID, workspace: store.workspace, items: store.transcript.items.filter { $0.kind == .tool || $0.kind == .user }) }
    private var snapshot: [String: Any] {
        let report = store.lastContextReport.map(ContextUsageSnapshot.init)
        return ["scene": "rail", "sessionID": store.sessionID ?? "", "locale": store.interfaceLocale, "presented": presented,
            "workspaceName": store.workspaceName, "workspacePath": store.workspace.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~"),
            "additionalFolders": store.codeAdditionalFolders, "branch": state.branch, "git": state.isGit,
            "busy": store.busy, "running": store.isRunning, "changedFiles": state.changes.count,
            "additions": state.additions, "deletions": state.deletions,
            "used": report?.used ?? store.transcript.usedTokens, "maximum": report?.maximum ?? store.transcript.contextSize,
            "categories": report?.categories.map { ["id": $0.id, "label": $0.label, "tokens": $0.tokens] as [String: Any] } ?? [],
            "plan": store.transcript.plan.map { ["content": $0["content"].string, "status": $0["status"].string, "activeForm": $0["activeForm"].string] },
            "outputs": outputs.map { ["id": $0.id, "title": $0.presentationTitle, "path": $0.url.path, "kind": $0.url.pathExtension.uppercased()] },
            "skills": skills, "connectors": connectors.map { ["id": $0["id"].string, "name": $0["name"].string, "status": $0["status"].string] },
            "railPreferences": store.codeRailPreferences.projection]
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(store.codeProvider == .codex ? "环境与上下文" : "会话栏")
                    .font(Theme.sans(14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                if store.codePaneSessionIDs.count <= 1 {
                    let expanded = store.codeExpandedPane == "environment"
                    Button { store.codeExpandedPane = expanded ? nil : "environment" } label: {
                        CDSIcon(symbol: expanded ? "Collapse" : "Expand", size: 13).frame(width: 26, height: 26)
                    }
                    .buttonStyle(SidebarButtonStyle())
                    .foregroundStyle(Theme.secondary)
                    .help(expanded ? "还原大小" : "展开")
                    .accessibilityLabel(expanded ? "还原大小" : "展开")
                }
                Button {
                    if store.codeExpandedPane == "environment" { store.codeExpandedPane = nil }
                    store.showCodeEnvironment = false
                } label: {
                    CDSIcon(symbol: "X", size: 13).frame(width: 26, height: 26)
                }
                .buttonStyle(SidebarButtonStyle())
                .foregroundStyle(Theme.secondary)
                .help("关闭")
                .accessibilityLabel("关闭")
            }
            .padding(.leading, 19).padding(.trailing, 12)
            .frame(height: 46)
            .background(Theme.canvas)
            piBody
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
        }
    }
    @ViewBuilder private var piBody: some View {
        let owner = store.sessionID ?? "", profile = store.profile
        CodePanelWebSurface(snapshot: snapshot, onAction: { action, value in
            guard store.profile == profile, store.sessionID == owner, store.mode == .code, store.showCodeEnvironment else { return }
            switch action {
            case "railPreference": store.updateCodeRailPreferences(value, session: owner)
            case "folder": NSWorkspace.shared.open(URL(fileURLWithPath: store.workspace))
            case "output": if let file = outputs.first(where: { $0.id == value }), FileManager.default.fileExists(atPath: file.url.path) { store.previewFile = file }
            case "changes": store.showCodeChanges.toggle()
            case "commit": guard !store.busy else { return }; store.draft = "请先审查当前工作区的改动，概括变更后创建合适的 Git 提交。"; store.composerFocusRevision += 1
            case "saveEnvironment": CodeEnvironmentArchive.save(store: store)
            case "compact": Task { do { try await store.compactContext() } catch { store.error = error.localizedDescription } }
            case "connectors": store.customizationDestination = "连接器"; store.page = .customize
            case "error": store.error = "Code 会话栏：" + value
            default: break
            }
        }, desktopReference: true)
        .task(id: revision) {
            let observed = TaskActivitySnapshot(items: store.transcript.items, workspace: store.workspace, attachments: [])
            outputs = observed.outputs.sorted { $0.modifiedAt < $1.modifiedAt }; skills = observed.skills
        }
        .task(id: store.sessionID) {
            guard let id = store.sessionID else { return }
            if let report = try? await store.client.contextReport(sessionID: id), !Task.isCancelled, store.sessionID == id { store.rememberContextReport(report, session: id) }
        }
        .task(id: "\(store.profile):\(store.skillsRevision)") {
            let profile = store.profile
            connectors = []
            if let result = try? await DesktopBridge.call("customizations", fields: ["profile": .string(profile), "action": .string("connectors"), "cachedOnly": .bool(true)]),
               !Task.isCancelled, store.profile == profile { connectors = result["items"].array }
        }
        .accessibilityIdentifier("code.session-rail")
        .id(profile)
    }
}

struct CodeSideChatPanel: View {
    @EnvironmentObject var store: AppStore
    private var snapshot: [String: Any] {
        let side = store.codeSideChat
        return ["scene": "sideChat", "sessionID": store.sessionID ?? "", "locale": store.interfaceLocale, "connected": store.isConnected,
            "sideChat": ["presented": side.isPresented, "draft": side.draft, "pending": side.pending?.uuidString ?? "", "entries": side.entries.map { entry -> [String: Any] in
                var row: [String: Any] = ["id": entry.id.uuidString, "question": entry.question]
                if let answer = entry.answer { row["answer"] = answer }
                if let failure = entry.failure { row["failure"] = failure }
                return row
            }]]
    }
    var body: some View {
        let owner = store.sessionID ?? "", profile = store.profile
        CodePanelWebSurface(snapshot: snapshot, onAction: { action, value in
            guard store.profile == profile, store.sessionID == owner, store.mode == .code, store.codeSideChat.isPresented else { return }
            switch action {
            case "sideChatDraft": store.updateCodeSideChatDraft(value)
            case "sideChatSend": Task { await store.askCodeSideChat() }
            case "sideChatClose": store.hideCodeSideChat()
            case "link": if let url = URL(string: value), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
            case "copyText": if value.utf8.count <= 2 * 1024 * 1024 { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string) }
            case "error": store.error = "Code 侧聊：" + value
            default: break
            }
        }, desktopReference: true).id(profile + ":" + owner)
        .accessibilityIdentifier("code.side-chat")
    }
}

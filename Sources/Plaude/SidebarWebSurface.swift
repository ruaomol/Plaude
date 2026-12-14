import SwiftUI
import WebKit
import Combine
import PiKit

final class SidebarProjectionWebView: FileDropWebView {
    var railWidth: CGFloat?
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        let top = isFlipped ? local.y : bounds.height - local.y
        if let railWidth, local.x >= railWidth && top >= 46 { return nil }
        return super.hitTest(point)
    }
}

/// Presentation only: project the native spring's current width into WebKit.
/// It never republishes a session snapshot or starts a second animation clock.
@MainActor final class SidebarRailGeometry {
    private weak var web: SidebarProjectionWebView?
    private var ready = false
    private var inFlight = false
    private var generation: UInt64 = 0
    private var railWidth: CGFloat = 288, chromeWidth: CGFloat = 288
    private var sent: (rail: CGFloat, chrome: CGFloat)?
    func attach(_ view: WKWebView) {
        web = view as? SidebarProjectionWebView; ready = false; sent = nil; inFlight = false; generation &+= 1
        web?.railWidth = railWidth
    }
    func detach(_ view: WKWebView?) {
        if web === view { web = nil; ready = false; sent = nil; inFlight = false; generation &+= 1 }
    }
    func setReady(_ view: WKWebView?) {
        guard web === view else { return }
        ready = true; flush()
    }
    func suspend(_ view: WKWebView) {
        if web === view { ready = false; sent = nil; inFlight = false; generation &+= 1 }
    }
    func project(rail: CGFloat, chrome: CGFloat) {
        guard rail.isFinite, chrome.isFinite, chrome > 0 else { return }
        chromeWidth = chrome; railWidth = min(chrome, max(0, rail))
        web?.railWidth = railWidth
        flush()
    }
    private func flush() {
        guard ready, !inFlight, let web else { return }
        if let sent, abs(sent.rail - railWidth) < 0.05, abs(sent.chrome - chromeWidth) < 0.05 { return }
        sent = (railWidth, chromeWidth)
        inFlight = true
        let owner = generation
        web.evaluateJavaScript("window.plaudeSidebarGeometry({railWidth:\(railWidth),chromeWidth:\(chromeWidth)})") { [weak self, weak web] _, error in
            guard let self, self.generation == owner, self.web === web else { return }
            self.inFlight = false
            if error != nil { self.sent = nil }
            else { self.flush() }
        }
    }
}

/// The shipped Claude row/menu renderer, backed by Plaude's session owner.
/// CDS portals share the entire main window, including native control anchors.
struct SidebarWebSurface: NSViewRepresentable {
    var role = "sidebar"
    var filter = ""
    var permissionSession:String?
    var onHeight: ((CGFloat) -> Void)?
    var onPreviewPointer: ((Bool) -> Void)?
    var onContentReady: ((Bool) -> Void)?
    var onContentFailure: (() -> Void)?
    var railGeometry: SidebarRailGeometry?
    var onApprovalTriggerWidth: ((CGFloat) -> Void)?
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.plaudeReduceMotion) private var reduceMotion

    func makeCoordinator() -> Coordinator { Coordinator(store: store, role: role, railGeometry: railGeometry) }
    func makeNSView(context: Context) -> WKWebView {
        let view = context.coordinator.makeWebView()
        context.coordinator.sidebar = view
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.onHeight = onHeight
        context.coordinator.onPreviewPointer = onPreviewPointer
        context.coordinator.contentReadiness.onChange = onContentReady
        context.coordinator.onContentFailure = onContentFailure
        context.coordinator.onApprovalTriggerWidth = onApprovalTriggerWidth
        context.coordinator.update(store: store, dark: colorScheme == .dark, reduced: reduceMotion, filter: filter,permissionSession:permissionSession)
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.invalidate()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "sidebar")
        view.stopLoading(); view.navigationDelegate = nil
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKURLSchemeHandler {
        weak var sidebar: WKWebView?
        var onHeight: ((CGFloat) -> Void)?
        var onPreviewPointer: ((Bool) -> Void)?
        var onApprovalTriggerWidth: ((CGFloat) -> Void)?
        var onContentFailure: (() -> Void)?
        let contentReadiness = BotSurfaceReadiness()
        private var store: AppStore
        private let role: String
        private let railGeometry: SidebarRailGeometry?
        private var filter = ""
        private var permissionSession:String?
        private var detachedMenu:ReferenceDetachedMenu?
        private let botPreview = BotRailPreviewSurface()
        private let botPreviewDocument = UUID().uuidString
        private var dark = false, reduced = false
        private var disposed = false
        private var observations: [NSObjectProtocol] = []
        private var lastSnapshot: Data?
        private var snapshotQueue = SidebarSnapshotQueue()
        private var presentedMenuID: UUID?
        private var activityFiles: [String:LocalArtifact] = [:]
        private var activitySources = Set<String>()
        private struct ActivityRevision: Equatable {
            let session: String?, workspace: String, items: [TranscriptItem], attachments: [String], artifacts: [String]
        }
        private var activityRevision: ActivityRevision?
        private var activityProjection: [String:Any] = [:]
        private var pending: Task<Void, Never>?
        private var roomFirstPaintDeadline: Task<Void, Never>?
        private var failedRoomToken: String?
        private var roomNavigation: WKNavigation?
        private let roomVideoCards = TranscriptVideoCards()
        private var videoPreviewObservation: AnyCancellable?
        private var roomVideoScope: String? {
            guard role == "botRoom", store.mode == .bot, store.page == .conversation,
                  let room = store.activeBotRoom else { return nil }
            return [store.profile, room.id, room.revision, contentReadiness.token].joined(separator: "|")
        }
        private var permissionProvider: CodeProvider? {
            switch role {
            case "codexPermission": .codex
            case "antigravityPermission": .antigravity
            default: nil
            }
        }
        private var surfaceURL: URL { URL(string: "plaude-chat://surface/" + (role == "botRoom" ? "bot-room.html" : permissionProvider != nil || ["confirmation","permission","botPermission"].contains(role) ? "decisions.html" : ["activity", "question"].contains(role) ? "controls.html" : "sidebar.html"))! }
        private func providerPermission(_ provider: CodeProvider) -> JSON? {
            guard store.mode == .code, let session = permissionSession, store.sessionID == session,
                  store.codeConversationSnapshot().codeProvider == provider else { return nil }
            let requests = provider == .codex ? store.codexApprovalRequests(for: session) : store.antigravityApprovalRequests(for: session)
            return requests.first(where: { $0["id"].string == filter })
        }
        private let base = Bundle.main.resourceURL?.appendingPathComponent("ChatSurface")
        private let reference: URL = {
            if let bundled = Bundle.main.resourceURL?.appendingPathComponent("ChatReference"), FileManager.default.fileExists(atPath: bundled.path) { return bundled }
            return PlaudeEdition.resourceRoot.appendingPathComponent(".build/ChatReference")
        }()

        private lazy var referenceModules: Set<String> = {
            guard let data = try? Data(contentsOf:reference.appendingPathComponent("lazy-modules.json")),
                  let names = try? JSONDecoder().decode([String].self,from:data) else { return [] }
            return Set(names)
        }()

        init(store: AppStore, role: String, railGeometry: SidebarRailGeometry? = nil) {
            self.store = store; self.role = role; self.railGeometry = railGeometry
            super.init()
            if role == "botRoom" {
                videoPreviewObservation = store.videoLinkPreviews.$revision.dropFirst().sink { [weak self] _ in self?.schedulePublish() }
            }
        }
        func makeWebView() -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = ReferenceWebRuntime.navigationDataStore
            configuration.setURLSchemeHandler(self, forURLScheme: "plaude-chat")
            configuration.userContentController.add(self, name: "sidebar")
            if role == "sidebar", railGeometry != nil {
                configuration.userContentController.addUserScript(WKUserScript(
                    source: "document.documentElement.dataset.nativeSidebar = 'true'",
                    injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            let view = SidebarProjectionWebView(frame: .zero, configuration: configuration)
            view.railWidth = role == "sidebar" && store.mode == .bot ? 88 : nil
            railGeometry?.attach(view)
            if role == "popup" { view.isHidden = true }
            view.setValue(false, forKey: "drawsBackground")
            view.navigationDelegate = self
            view.load(URLRequest(url: surfaceURL))
            return view
        }
        func invalidate() {
            if permissionProvider == .antigravity, let web = sidebar, let window = web.window,
               let responder = window.firstResponder as? NSView, responder.isDescendant(of: web),
               let session = permissionSession {
                Task { @MainActor [weak store] in
                    guard let store, store.mode == .code, store.sessionID == session,
                          store.antigravityApprovalRequests(for: session).isEmpty else { return }
                    store.composerFocusRevision += 1
                }
            }
            disposed = true; videoPreviewObservation?.cancel(); botPreview.close(); contentReadiness.onChange = nil; onContentFailure = nil; roomFirstPaintDeadline?.cancel(); railGeometry?.detach(sidebar);detachedMenu?.dismiss();detachedMenu=nil; pending?.cancel(); snapshotQueue.beginDocument(); observations.forEach(NotificationCenter.default.removeObserver); observations = []
        }
        func update(store: AppStore, dark: Bool, reduced: Bool, filter: String,permissionSession:String?=nil) {
            if self.dark != dark || self.reduced != reduced { botPreview.close() }
            self.store = store; self.dark = dark; self.reduced = reduced; self.filter = filter
            if role == "botRoom" {
                let previous = contentReadiness.token
                contentReadiness.update(scope: store.profile + "|" + (store.botRoomID ?? ""))
                if contentReadiness.token != previous { watchRoomFirstPaint() }
            }
            if railGeometry == nil { (sidebar as? SidebarProjectionWebView)?.railWidth = role == "sidebar" && store.mode == .bot ? 88 : nil }
            self.permissionSession=permissionSession
            botPreview.refreshValidity()
            schedulePublish()
        }
        private func schedulePublish() {
            guard !disposed, pending == nil else { return }
            pending = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, let self else { return }
                self.pending = nil; self.publish()
            }
        }
        func snapshot() -> [String: Any] {
            if role == "botRailPreview" {
                let target = filter.split(separator: "|", maxSplits: 1).map(String.init)
                guard target.count == 2, store.mode == .bot,
                      var preview = store.botRailPreview(kind: target[0], id: target[1]) else {
                    return ["scene": role, "preview": NSNull(), "locale": store.interfaceLocale]
                }
                if target[0] == "coworker", let bot = store.activeCoworkers.first(where: { $0.id == target[1] }) {
                    preview["avatarShape"] = bot.avatarShape; preview["avatarColor"] = bot.avatarColor
                    preview["state"] = store.botAvatarState(bot)
                    preview["working"] = store.botIsWorking(bot); preview["unread"] = store.navigationActivity(bot.sessionID).unread
                } else if let room = store.botRooms.first(where: { $0.id == target[1] }) {
                    preview["members"] = store.botRoomMembers(room).map { ["id": $0.id, "avatarShape": $0.avatarShape, "avatarColor": $0.avatarColor] }
                    preview["working"] = store.botRoomIsWorking(room)
                }
                return ["scene": role, "preview": preview, "requestID": permissionSession ?? "", "dark": dark,
                        "reducedMotion": reduced, "locale": store.interfaceLocale]
            }
            if role == "botRoom" {
                var snapshot = store.botRoomSurfaceSnapshot()
                if let scope = roomVideoScope, let items = snapshot["items"] as? [[String: Any]] {
                    let videos = roomVideoCards.update(scope: scope, messages: items.compactMap { row in
                        guard row["human"] as? Bool == true, let id = row["id"] as? String,
                              let text = row["text"] as? String else { return nil }
                        return .init(id: id, text: text)
                    }, previews: store.videoLinkPreviews)
                    snapshot["items"] = items.map { row in
                        guard let id = row["id"] as? String, let video = videos[id] else { return row }
                        return row.merging(["videoLinks": video.wire]) { _, new in new }
                    }
                }
                return snapshot.merging(["scene": role, "profile":store.profile, "roomRevision":store.activeBotRoom?.revision ?? "", "dark": dark, "reducedMotion": reduced, "locale": store.interfaceLocale, "renderToken": contentReadiness.token]) { _, new in new }
            }
            if role == "botPermission" {
                var control: [String: Any] = ["scene": "permission", "presentation": "bot", "dark": dark, "reducedMotion": reduced, "locale": store.interfaceLocale]
                if store.botRoomID == permissionSession, let action = store.botRoomApprovalActions.first(where: { store.botRoomApprovalKey($0) == filter }) {
                    let approval = action["approval"]
                    control["permission"] = ["id": action["request_id"].string, "title": approval["description"].string.isEmpty ? "同事需要你的批准" : approval["description"].string,
                        "symbol": "CommandLine", "command": approval["command"].string, "context": "",
                        "options": approval["choices"].array.map { choice in ["id": choice.string, "label": choice.string == "once" ? "允许一次" : "拒绝", "kind": choice.string == "once" ? "allow_once" : "reject_once"] }]
                }
                return control
            }
            if let provider = permissionProvider {
                var control: [String: Any] = ["scene": "providerPermission", "provider": provider.rawValue, "dark": dark, "reducedMotion": reduced, "locale": store.interfaceLocale]
                if let request = providerPermission(provider), let data = try? JSONEncoder().encode(request) {
                    control["permission"] = try? JSONSerialization.jsonObject(with: data)
                }
                return control
            }
            if role == "confirmation" || role == "permission" {
                var control:[String:Any] = ["scene":role,"dark":dark,"reducedMotion":reduced,"locale":store.interfaceLocale]
                if role == "permission" { control["presentation"] = permissionSession == nil ? store.mode == .bot ? "bot":"standard":"call" }
                if role == "permission",let request=store.permissionRequest(id:filter,session:permissionSession) {
                    let prompt=PermissionPrompt(request.params)
                    var payload:[String:Any] = ["id":request.id.uuidString,"options":prompt.options.map{["id":$0.id,"label":$0.label,"kind":$0.kind]}]
                    if permissionSession != nil {
                        let action=InterfaceLanguage.text(prompt.callAction,locale:store.interfaceLocale)
                        payload["callLabel"]=action
                    } else {
                        payload.merge(["title":prompt.title,"symbol":prompt.symbol,"command":prompt.command,"path":prompt.path,"context":prompt.context]) { _,new in new }
                    }
                    control["permission"]=payload
                } else if role == "confirmation" {
                    control["confirmation"]=NSNull()
                    if let request=store.confirmation,request.host == filter {
                        var payload:[String:Any] = ["id":request.id.uuidString,"title":request.title,"message":request.message,"detail":request.detail,"confirmLabel":request.confirmLabel,"destructive":request.destructive]
                        if let error=store.confirmationError { payload["error"]=error }
                        if let field=request.field { payload["field"] = ["label":field.label,"value":field.value,"maximum":field.maximum] }
                        if let bot=request.bot { payload["bot"] = ["name":bot.name,"avatarShape":bot.avatarShape,"avatarColor":bot.avatarColor] }
                        control["confirmation"]=payload
                    } else if filter == "main",!store.sessionDeletion.isEmpty {
                        let count=store.sessionDeletion.count,task=store.sessionDeletion.first.flatMap{store.sessionRecords[$0.id]?.mode} == .code
                        control["confirmation"] = ["id":store.sessionDeletion.map(\.id).joined(separator:","),"title":count>1 ? InterfaceLanguage.format("删除 %d 段对话？",count):InterfaceLanguage.text(task ? "删除任务":"删除对话"),"message":InterfaceLanguage.text(task ? "确定要删除此任务吗？":"确定要删除这段对话吗？"),"confirmLabel":"删除","destructive":true,"deletion":true,"error":store.error ?? ""] as [String:Any]
                    }
                }
                return control
            }
            if role == "question" {
                let rawQuestion = store.companionQuestionPayload(permissionSession)
                let question = rawQuestion.flatMap { try? JSONSerialization.jsonObject(with:JSONEncoder().encode($0)) } ?? NSNull()
                let provider: String
                if let explicit = rawQuestion?["provider"].string, !explicit.isEmpty {
                    provider = explicit
                } else if permissionSession == nil, store.mode == .code {
                    provider = store.codeProvider.rawValue
                } else {
                    provider = "pi"
                }
                let surfaceStyle: String
                if permissionSession == nil, store.mode == .bot, store.activeBot != nil {
                    surfaceStyle = "bot"
                } else if provider == "codex" {
                    surfaceStyle = "codex"
                } else if provider == "antigravity" {
                    surfaceStyle = "antigravity"
                } else if permissionSession == nil, store.mode == .code {
                    surfaceStyle = "claude-code"
                } else {
                    surfaceStyle = "claude"
                }
                var payload: [String: Any] = ["scene":role,"question":question,"maxOptionsHeight":Double(filter) ?? 320,"dark":dark,"reducedMotion":reduced,"locale":store.interfaceLocale,"provider":provider,"surfaceStyle":surfaceStyle]
                if permissionSession == nil, store.mode == .bot, let bot = store.activeBot {
                    payload["presentation"] = "bot"
                    payload["bot"] = ["name":bot.name,"avatarShape":bot.avatarShape,"avatarColor":bot.avatarColor]
                }
                return payload
            }
            if role == "activity" {
                let revision = ActivityRevision(session:store.sessionID,workspace:store.workspace,
                    items:store.transcript.items.filter { $0.kind == .tool || $0.kind == .user },
                    attachments:store.attachments.map(\.id),artifacts:store.artifactLibrary.map(\.revision))
                if activityRevision != revision {
                    activityRevision = revision
                    let observed = TaskActivitySnapshot(items:store.transcript.items,workspace:store.workspace,attachments:store.attachments.map(\.url))
                    let outputs = observed.outputs.reduce(into:[String:LocalArtifact]()) { $0[$1.id] = $1 }.values.sorted { $0.modifiedAt < $1.modifiedAt }
                    let outputIDs = Set(outputs.map(\.id))
                    let references = observed.references.filter { !outputIDs.contains($0.id) }
                    activityFiles = Dictionary((outputs + references).map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
                    activitySources = Set(observed.sources.map(\.absoluteString))
                    func file(_ file: LocalArtifact) -> [String:Any] {
                        ["filePath":file.id,"fileName":file.name,"title":file.presentationTitle]
                    }
                    activityProjection = ["outputs":outputs.map(file),"references":references.map(file),
                        "sources":observed.sources.map(\.absoluteString),
                        "tools":observed.tools.map { ["name":$0.name,"title":$0.title,"count":$0.count,"symbol":$0.name.contains("memory") ? "Memory" : $0.name.contains("skill") ? "Scroll" : "Tool"] }]
                }
                var activity = activityProjection
                activity["plan"] = store.transcript.plan.map { ["content":$0["content"].string,"status":$0["status"].string] }
                activity["expanded"] = Dictionary(uniqueKeysWithValues:["progress","folder","context"].map { key in
                    (key,UserDefaults.standard.object(forKey:"chatActivity."+key) as? Bool ?? true)
                })
                activity["selectedPath"] = store.previewFile?.id ?? ""
                return ["scene":role,"dark":dark,"reducedMotion":reduced,"locale":store.interfaceLocale,"activity":activity]
            }
            var result: [String: Any] = ["scene": role, "dark": dark, "reducedMotion": reduced, "locale": store.interfaceLocale]
            switch role {
            case "settingsNavigation":
                result["settingsPage"] = store.settingsDestination
                result["settingsQuery"] = filter
            case "accountDocument":
                result["document"] = store.accountSheet
            case "approvalTrigger":
                result["menuID"] = store.referenceMenu.map { $0.rowID ?? $0.kind } ?? ""
                result["busy"] = store.busy
                result["planning"] = store.planning
                result["approvalMode"] = store.isConnected ? store.displayedPiApprovalMode.rawValue : ""
                result["codexMode"] = store.codexMode
                result["codexApprovalPreset"] = store.codexApprovalPreset
                result["codexPermissionDisabled"] = !store.canChangeCodexPermission
                result["antigravityMode"] = store.antigravityMode
                if store.antigravityMode { projectAntigravityPermissions(into: &result) }
            case "popup":
                projectPopup(into: &result)
            case "sidebar":
                projectSidebar(into: &result)
            default:
                break
            }
            return result
        }

        private var modeName: String { store.mode.rawValue.lowercased() }
        private func projectAntigravityPermissions(into result: inout [String: Any]) {
            result["antigravityPreset"] = store.antigravityPermissionPreset.rawValue
            result["antigravityDefaultPreset"] = AntigravityPermissionPreset.standard.rawValue
            result["antigravityPermissionDisabled"] = !store.canChangeAntigravityPermission
            let automatic = store.antigravityAutoPermissionAvailable
            result["antigravityPresets"] = AntigravityPermissionPreset.allCases.map { preset -> [String: Any] in
                let enabled = preset != .auto || automatic == true
                var option: [String: Any] = ["id": preset.rawValue, "preset": preset.rawValue, "enabled": enabled]
                if !enabled {
                    let reason = automatic == nil && store.antigravityCatalogLoading
                        ? "正在读取 Antigravity 权限模式…" : "当前 Antigravity 会话未提供自动模式。"
                    option["reason"] = InterfaceLanguage.text(reason, locale: store.interfaceLocale)
                }
                return option
            }
        }
        private var presentedPopup: ReferenceMenuRequest? {
            guard let menu = store.referenceMenu, !menu.externalPresentation || menu.id.uuidString == filter else { return nil }
            return menu
        }
        private var projectRows: [[String: String]] {
            store.navigationProjects.map { ["path": $0, "name": URL(fileURLWithPath: $0).lastPathComponent] }
        }
        private func historyRow(_ session: SessionSummary, record: SessionMetadata?, includingProject: Bool) -> [String: Any] {
            let activity = store.navigationActivity(session.id)
            let codex = session.id.hasPrefix("codex:")
            let mode = record?.mode ?? (codex ? .code : .chat)
            let project: String
            if !includingProject || mode != .code {
                project = ""
            } else if codex {
                project = store.isProjectSectionHidden(session.cwd) ? "" : SessionProjectPath.canonical(session.cwd)
            } else {
                project = store.navigationProjectPath(session)
            }
            let parent = record?.callParentID ?? ""
            return [
                "id": session.id, "title": session.title,
                "type": record?.isVoiceCallHistory == true ? "call" : record?.isCompanionHistory == true ? "companion" : !parent.isEmpty ? "task" : mode.rawValue.lowercased(),
                "callParentID": parent, "workParentID": record?.workParentID ?? "",
                "updatedAt": session.updatedAt, "createdAt": record?.createdAt ?? 0,
                "pinned": record?.pinned == true, "archived": record?.archived == true, "unread": record?.unread == true,
                "group": record?.group ?? "", "project": project,
                "projectName": project.isEmpty ? "" : URL(fileURLWithPath: project).lastPathComponent,
                "running": activity.running, "awaiting": activity.awaiting
            ]
        }
        private func projectPopup(into result: inout [String: Any]) {
            guard let menu = presentedPopup, let view = sidebar, let window = view.window else { return }
            let local = view.convert(window.convertFromScreen(menu.screenAnchor), from: nil)
            let rect = view.isFlipped ? local : NSRect(x: local.minX, y: view.bounds.height - local.maxY, width: local.width, height: local.height)
            result["mode"] = modeName
            result["profile"] = store.profile
            result["popup"] = menu.kind
            result["popupID"] = menu.id.uuidString
            result["anchor"] = ["x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height]
            switch menu.kind {
            case "custom":
                result["menuLabel"] = menu.label
                result["menuItems"] = menu.items.map(\.payload)
                result["menuWidth"] = menu.minimumWidth
                result["menuSide"] = menu.preferredSide.rawValue
            case "approval":
                result["busy"] = store.busy
                result["planning"] = store.planning
                result["approvalMode"] = store.isConnected ? store.displayedPiApprovalMode.rawValue : ""
                result["codexMode"] = store.codexMode
                result["codexApprovalPreset"] = store.codexApprovalPreset
                result["codexPermissionDisabled"] = !store.canChangeCodexPermission
                result["antigravityMode"] = store.antigravityMode
                if store.antigravityMode { projectAntigravityPermissions(into: &result) }
                result["connected"] = store.isConnected
                result["approvalError"] = store.approvalError ?? ""
            case "filter":
                result["settings"] = store.sidebarSettings()
            case "row":
                if let id = menu.rowID, let session = store.sidebarHistorySessions.first(where: { $0.id == id }) {
                    let record = store.sessionRecords[id]
                    let canMove = store.mode == .code && record?.mode == .code && record?.callParentID?.isEmpty != false
                    var row = historyRow(session, record: record, includingProject: canMove)
                    row["opened"] = store.isWorkspaceSessionOpen(id)
                    result["row"] = row
                    if canMove {
                        result["projects"] = projectRows
                        result["sections"] = store.sessionSections
                    }
                }
            case "section":
                result["sectionName"] = menu.rowID ?? ""
            case "project":
                result["projectPath"] = menu.rowID ?? ""
            default:
                break
            }
        }
        private func projectSidebar(into result: inout [String: Any]) {
            let page: String
            switch store.page {
            case .projects: page = "projects"
            case .artifacts: page = "artifacts"
            case .scheduled: page = "scheduled"
            case .customize: page = "customize"
            case .botTeam: page = "botTeam"
            case .botHome: page = "botHome"
            case .botTasks: page = "botTasks"
            case .sessions: page = "sessions"
            case .conversation: page = store.sessionID == nil ? "new" : "conversation"
            }
            result["mode"] = modeName
            result["codeProvider"] = store.mode == .code ? store.codeProvider.rawValue : "pi"
            result["page"] = page
            result["selectedID"] = store.sessionID ?? ""
            result["profile"] = store.profile
            result["disabled"] = store.isLoading || store.isSubmitting || store.isConnecting || !store.isConnected || store.hasBlockingDialog
            result["menuID"] = store.referenceMenu.map { $0.rowID ?? $0.kind } ?? ""
            result["command"] = store.sidebarCommand
            if store.mode == .duet { return }
            if store.mode == .bot {
                projectBotSidebar(into: &result)
                return
            }
            let remoteActive = false
            result["mobileRemote"] = ["active": remoteActive, "expanded": store.showMobileRemote]
            let settings = store.sidebarSettings()
            let group = settings["group"] as? String
            let projectGrouping = group == "project" || store.mode == .code && group?.isEmpty != false
            let records = store.sessionRecords
            result["sessions"] = store.sidebarHistorySessions.map { historyRow($0, record: records[$0.id], includingProject: projectGrouping) }
            result["settings"] = settings
            result["loading"] = store.isStarting || store.isConnecting || store.isLoadingSessionCatalog
            result["newDisabled"] = !store.canCreateConversation || store.hasBlockingDialog
            result["hasMore"] = store.nextCursor != nil
            result["busy"] = store.busy
            if store.mode == .code {
                result["sections"] = store.sessionSections
                if projectGrouping {
                    result["projects"] = projectRows
                    result["projectExpansion"] = store.navigationGroupExpansion
                }
            }
        }
        private func projectBotSidebar(into result: inout [String: Any]) {
            result["botPreviewDocument"] = botPreviewDocument
            result["botRoomID"] = store.botRoomID ?? ""
            result["duetDisabled"] = !store.canCreateConversation
            result["botCoworkers"] = store.activeCoworkers.map {
                ["id": $0.id, "name": $0.name, "role": $0.role, "sessionID": $0.sessionID, "revision": $0.revision,
                 "pinned": $0.pinned, "unread": store.navigationActivity($0.sessionID).unread, "working": store.botIsWorking($0),
                 "avatarShape": $0.avatarShape, "avatarColor": $0.avatarColor, "state": store.botAvatarState($0)] as [String: Any]
            }
            result["botRooms"] = store.botRooms.map { room in
                ["id": room.id, "name": room.name, "revision": room.revision, "count": room.memberIDs.count,
                 "working": store.botRoomIsWorking(room),
                 "members": store.botRoomMembers(room).map { ["id": $0.id, "avatarShape": $0.avatarShape, "avatarColor": $0.avatarColor] }] as [String: Any]
            }
        }
        private func publish(force: Bool = false) {
            guard !disposed, let sidebar else { return }
            // SwiftUI opacity alone leaves an empty WK scroll region in the
            // AppKit accessibility tree. Hide the idle view itself, retaining
            // its process and loaded renderer for the next real popup.
            if role == "popup" { sidebar.isHidden = presentedPopup == nil }
            guard snapshotQueue.canProject(force: force) else { return }
            let value = snapshot()
            guard let data = try? JSONSerialization.data(withJSONObject: value, options: .sortedKeys) else {
                if role == "botRoom" { failRoomRenderer("Unable to encode the room snapshot") }
                return
            }
            guard force || data != lastSnapshot else { return }
            if role == "popup", presentedMenuID?.uuidString != value["popupID"] as? String {
                presentedMenuID = (value["popupID"] as? String).flatMap(UUID.init(uuidString:))
                if presentedMenuID != nil { sidebar.window?.makeFirstResponder(sidebar) }
            }
            lastSnapshot = data
            send(value, to: sidebar, generation: snapshotQueue.beginSend())
        }
        private func send(_ value: [String: Any], to view: WKWebView, generation: UInt64) {
            Task { @MainActor [weak self, weak view] in
                guard let self, let view, self.snapshotQueue.generation == generation, self.sidebar === view else { return }
                do { _ = try await view.callAsyncJavaScript("window.plaudeSidebarUpdate(snapshot)", arguments: ["snapshot": value], in: nil, contentWorld: .page) }
                catch {
                    if self.snapshotQueue.generation == generation, self.sidebar === view {
                        if self.role == "botRoom" {
                            if value["renderToken"] as? String == self.contentReadiness.token {
                                self.failRoomRenderer(error.localizedDescription)
                            }
                        } else { self.store.error = "侧栏呈现更新失败：" + error.localizedDescription }
                    }
                }
                guard self.snapshotQueue.generation == generation, self.sidebar === view else { return }
                if let force = self.snapshotQueue.completeSend() { self.publish(force: force) }
            }
        }
        private func command(_ value: [String: Any]) {
            store.sidebarCommand = value.compactMapValues { $0 as? String }.merging(["eventID":UUID().uuidString]) { _, next in next }
        }
        private func handleBotRailPreview(_ id: String, body: [String: Any]) {
            guard role == "sidebar", store.mode == .bot, !store.hasBlockingDialog, store.referenceMenu == nil,
                  body["document"] as? String == botPreviewDocument, body["ownerProfile"] as? String == store.profile,
                  let kind = body["kind"] as? String, ["coworker", "room"].contains(kind),
                  let revision = body["revision"] as? String, let request = body["requestID"] as? String,
                  UUID(uuidString: request) != nil, let source = sidebar else { return }
            guard body["open"] as? Bool == true else {
                if botPreview.requestID == request { botPreview.requestClose() }; return
            }
            let owner = store.profile, page = store.page, selected = store.sessionID, room = store.botRoomID
            let isCurrent: () -> Bool = { [weak self, weak source] in
                guard let self, let source, !self.disposed, self.sidebar === source, source.window?.isVisible == true,
                      !source.isHiddenOrHasHiddenAncestor, self.store.sidebarVisible, self.store.mode == .bot, self.store.profile == owner,
                      self.store.page == page, self.store.sessionID == selected, self.store.botRoomID == room,
                      !self.store.hasBlockingDialog, self.store.referenceMenu == nil else { return false }
                if kind == "coworker" { return self.store.activeCoworkers.contains { $0.id == id && $0.revision == revision } }
                return self.store.botRooms.contains { $0.id == id && $0.revision == revision }
            }
            guard isCurrent(), let rect = body["anchor"] as? [String: Double],
                  ["x", "y", "width", "height"].allSatisfy({ rect[$0]?.isFinite == true }) else { return }
            let css = CGRect(x: rect["x"]!, y: rect["y"]!, width: rect["width"]!, height: rect["height"]!)
            guard css.width > 0, css.height > 0, css.maxX <= 89, source.bounds.insetBy(dx: -1, dy: -1).contains(css), let window = source.window else { return }
            if botPreview.requestID == request { return }
            let local = source.isFlipped ? css : CGRect(x: css.minX, y: source.bounds.height - css.maxY, width: css.width, height: css.height)
            let anchor = window.convertToScreen(source.convert(local, to: nil))
            let reflect: (Bool) -> Void = { [weak source] open in
                Task { @MainActor in
                    _ = try? await source?.callAsyncJavaScript("window.plaudeBotRailPreviewOpen?.(requestID,open)", arguments: ["requestID": request, "open": open], in: nil, contentWorld: .page)
                }
            }
            botPreview.show(store: store, kind: kind, id: id, requestID: request, anchor: anchor, source: source,
                dark: dark, reduced: reduced, valid: isCurrent, pointer: reflect, dismiss: { [weak self] in
                    self?.store.cancelBotRailPreview(requestID: request); reflect(false)
                })
            Task { [weak self] in
                guard let self else { return }
                await self.store.loadBotRailPreview(kind: kind, id: id, revision: revision, requestID: request)
                guard self.botPreview.requestID == request else { return }
                self.botPreview.refreshValidity()
            }
        }
        private func controlResult(token:String,success:Bool,error:String="") {
            Task { [weak self] in
                _=try? await self?.sidebar?.callAsyncJavaScript("window.plaudeControlResult(result)",arguments:["result":["token":token,"success":success,"error":InterfaceLanguage.text(error)]],in:nil,contentWorld:.page)
            }
        }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !disposed, message.webView === sidebar, message.frameInfo.isMainFrame, message.frameInfo.request.url == surfaceURL,
                  let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
            let value = body["value"] as? String ?? ""
            if role == "botRailPreview", !["ready", "height", "botPreviewPointer", "rendererError"].contains(action) { return }
            if role == "sidebar", !["botRailPreview", "ready", "height", "rendererError", "commandHandled"].contains(action) { botPreview.close() }
            if action == "rendererError", role == "botRoom" {
                guard body["roomID"] as? String == store.botRoomID,
                      body["profile"] as? String == store.profile,
                      body["renderToken"] as? String == contentReadiness.token else { return }
                failRoomRenderer(value); return
            }
            if role == "botRoom", !["ready", "rendered", "rendererError"].contains(action) {
                guard let room = store.activeBotRoom, body["profile"] as? String == store.profile, body["roomID"] as? String == room.id,
                      body["roomRevision"] as? String == room.revision,
                      body["renderToken"] as? String == contentReadiness.token else { return }
            }
            if action.hasPrefix("section") {
                guard store.mode == .code, body["ownerProfile"] as? String == store.profile else { return }
            }
            if action == "ready" {
                snapshotQueue.documentReady()
                railGeometry?.setReady(sidebar)
                if role == "accountDocument" { sidebar?.window?.makeFirstResponder(sidebar) }
                if role == "popup", observations.isEmpty {
                    observations.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.closePopup() } })
                }
                publish(force: true); return
            }
            if action == "rendered", role == "botRoom" {
                guard body["roomID"] as? String == store.botRoomID,
                      body["profile"] as? String == store.profile, value == contentReadiness.token else { return }
                roomFirstPaintDeadline?.cancel()
                contentReadiness.receive(value); return
            }
            switch action {
            case "viewportPosition":
                guard role == "botRoom", let top = body["top"] as? Double, let pinned = body["pinned"] as? Bool else { return }
                store.saveBotRoomViewport(top: top, pinned: pinned)
            case "link":
                guard roomVideoScope != nil, sidebar?.isHiddenOrHasHiddenAncestor == false,
                      sidebar?.visibleRect.isEmpty == false, let eventID = body["eventID"] as? String,
                      store.botRoomOwnsMessage(eventID), value.utf8.count <= 8192,
                      let url = URL(string: value), ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
                NSWorkspace.shared.open(url)
            case "openVideoLink", "loadVideoLink":
                guard let scope = roomVideoScope, roomVideoCards.owns(scope),
                      sidebar?.isHiddenOrHasHiddenAncestor == false, sidebar?.visibleRect.isEmpty == false,
                      let id = body["videoID"] as? String, let owner = body["videoOwner"] as? String,
                      let link = roomVideoCards.link(row: value, id: id, owner: owner),
                      store.botRoomHasVideoLink(link, eventID: value) else { return }
                if action == "openVideoLink" { NSWorkspace.shared.open(link.url) }
                else {
                    let previews = store.videoLinkPreviews
                    Task { await previews.load(link) }
                }
            case "botRailPreview": handleBotRailPreview(value, body: body)
            case "botPreviewPointer":
                guard role == "botRailPreview", value == permissionSession else { return }
                onPreviewPointer?(body["inside"] as? Bool == true)
            case "activityToggle":
                guard role == "activity", ["progress","folder","context"].contains(value) else { return }
                let key = "chatActivity." + value
                UserDefaults.standard.set(!(UserDefaults.standard.object(forKey:key) as? Bool ?? true),forKey:key)
                publish(force:true)
            case "activityFile":
                guard role == "activity", let file = activityFiles[value] else { return }
                store.showChatActivity = false; store.previewFile = file
            case "activityFolder":
                guard role == "activity" else { return }
                NSWorkspace.shared.open(URL(fileURLWithPath:store.workspace))
            case "activitySource":
                guard role == "activity", activitySources.contains(value), let url = URL(string:value) else { return }
                NSWorkspace.shared.open(url)
            case "setLanguage": if role == "accountDocument" { store.setInterfaceLocale(value) }
            case "commandHandled": if store.sidebarCommand["eventID"] == value { store.sidebarCommand = [:] }
            case "rendererError": store.error = "界面组件加载失败：" + String(value.prefix(1000))
            case "approvalTriggerWidth":
                guard role == "approvalTrigger", !store.codexMode, !store.antigravityMode,
                      let width = body["width"] as? Double, (1...256).contains(width) else { return }
                onApprovalTriggerWidth?(width)
            case "height":
                if role == "botRailPreview", value == permissionSession, let height = body["height"] as? Double, height.isFinite {
                    onHeight?(max(60, min(300, height))); return
                }
                if permissionProvider != nil || ["permission", "botPermission", "question"].contains(role), let height = Double(value), height.isFinite {
                    let permission = role != "question"
                    let compact = role == "botPermission" || role == "permission" && (permissionSession != nil || store.mode == .bot)
                    onHeight?(max(compact ? 28 : 80, min(permission ? 4096 : 600, height)))
                }
            case "decisionFocus":
                guard role == "confirmation",store.confirmation?.id.uuidString == value && store.confirmation?.host == filter || filter == "main" && store.sessionDeletion.map(\.id).joined(separator:",") == value else { return }
                sidebar?.window?.makeFirstResponder(sidebar)
            case "providerPermissionFocus":
                guard permissionProvider == .antigravity, providerPermission(.antigravity)?["id"].string == value,
                      let web = sidebar, !web.isHiddenOrHasHiddenAncestor, let window = web.window, window.isKeyWindow else { return }
                if let editor = window.firstResponder as? NSTextView,
                   editor.hasMarkedText() || !editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
                guard window.makeFirstResponder(web) else { return }
                web.evaluateJavaScript("document.querySelector('[data-antigravity-approval]')?.focus({preventScroll:true})")
            case "providerPermission":
                guard let provider = permissionProvider, message.frameInfo.request.url == surfaceURL,
                      let token = body["token"] as? String, UUID(uuidString: token) != nil,
                      let id = body["id"] as? String, id == filter, value.utf8.count <= 512 else { return }
                guard let sidebar, !sidebar.isHiddenOrHasHiddenAncestor,
                      let session = permissionSession, let request = providerPermission(provider),
                      request["options"].array.contains(where: { $0["id"].string == value }) else {
                    controlResult(token: token, success: false, error: InterfaceLanguage.text("权限请求已更新，请重试。", locale: store.interfaceLocale))
                    return
                }
                Task { @MainActor [weak self] in
                    guard let self, !disposed else { return }
                    do {
                        if provider == .codex {
                            try await store.respondToCodexApproval(session: session, requestID: id, optionID: value)
                        } else {
                            try await store.respondToAntigravityApproval(session: session, requestID: id, optionID: value)
                        }
                        controlResult(token: token, success: true)
                    } catch { controlResult(token: token, success: false, error: error.localizedDescription) }
                }
            case "permission":
                if role == "botPermission" {
                    guard let token = body["token"] as? String,
                          store.botRoomID == permissionSession, ["once", "deny"].contains(value),
                          let action = store.botRoomApprovalActions.first(where: { store.botRoomApprovalKey($0) == filter }),
                          body["id"] as? String == action["request_id"].string else { return }
                    Task { [weak self] in
                        guard let self else { return }
                        let success = await self.store.answerBotRoomApproval(action, allow: value == "once")
                        self.controlResult(token: token, success: success, error: self.store.botError ?? "操作未完成，请重试。")
                    }
                    return
                }
                guard role == "permission",let token=body["token"] as? String else { return }
                guard body["id"] as? String == filter,let request=store.permissionRequest(id:filter,session:permissionSession),
                      value.isEmpty || request.params["options"].array.contains(where:{$0["optionId"].string == value}) else {
                    controlResult(token:token,success:false,error:"权限请求已更新，请重试。");return
                }
                var failure:String?
                let success:Bool
                if let session=permissionSession {
                    success=store.resolveFromCompanion(session:session,requestID:request.id,optionID:value.isEmpty ? nil:value,onFailure:{failure=$0})
                } else { success=store.resolve(request,optionID:value.isEmpty ? nil:value,onFailure:{failure=$0}) }
                controlResult(token:token,success:success,error:failure ?? "操作未完成，请重试。")
            case "permissionMenu": openPermissionMenu(body)
            case "deleteCancel":
                if role == "confirmation",filter == "main",value == store.sessionDeletion.map(\.id).joined(separator:",") { store.cancelSessionDeletion() }
            case "confirmationCancel":
                if role == "confirmation",store.confirmation?.host == filter { store.cancelConfirmation(id:value) }
            case "confirmationConfirm":
                guard role == "confirmation",store.confirmation?.host == filter,let token=body["token"] as? String else { return }
                let text=body["text"] as? String ?? ""
                Task { [weak self] in
                    guard let self else { return }
                    let success=await self.store.confirmAction(id:value,value:text)
                    self.controlResult(token:token,success:success,error:self.store.confirmationError ?? "操作未完成，请重试。")
                }
            case "deleteConfirm":
                guard role == "confirmation",filter == "main",!store.sessionDeletionPending,!store.sessionDeletion.isEmpty,
                      value == store.sessionDeletion.map(\.id).joined(separator:","),let token=body["token"] as? String else { return }
                Task { [weak self] in
                    guard let self else { return }
                    let success=await self.store.confirmSessionDeletion()
                    self.controlResult(token:token,success:success,error:self.store.error ?? "操作未完成，请重试。")
                }
            case "questionAnswers":
                guard role == "question", let token = body["token"] as? String else { return }
                let expectedSession = permissionSession ?? store.sessionID
                let providedSession = body["sessionID"] as? String
                let requestID = body["requestID"] as? String
                let replies: [JSON]? = (body["replies"]).flatMap { raw in
                    guard let data = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
                    return try? JSONDecoder().decode([JSON].self, from: data)
                }
                Task { @MainActor [weak self] in
                    guard let self, !self.disposed else { return }
                    var success = false
                    if providedSession == expectedSession, let requestID, let replies {
                        success = await self.store.answerQuestionDockBatch(session: self.permissionSession, requestID: requestID, itemID: value, replies: replies)
                    }
                    _ = try? await self.sidebar?.callAsyncJavaScript("window.plaudeControlResult(result)",arguments:["result":["token":token,"success":success,"error":self.store.error ?? "回答未能提交，请重试。"]],in:nil,contentWorld:.page)
                }
            case "questionDraft":
                guard role == "question",let session=body["sessionID"] as? String,let request=body["requestID"] as? String,
                      let raw=body["draft"],let data=try? JSONSerialization.data(withJSONObject:raw),let draft=try? JSONDecoder().decode(JSON.self,from:data) else { return }
                store.saveQuestionDraft(itemID:value,session:session,requestID:request,draft:draft)
            case "close":
                guard role != "popup" || body["menuID"] as? String == store.referenceMenu?.id.uuidString else { return }
                closePopup()
            case "customMenuAction":
                guard role == "popup",let menu=store.referenceMenu,menu.kind == "custom",body["menuID"] as? String == menu.id.uuidString,
                      menu.items.contains(where:{$0.id == value && $0.enabled && !$0.separator && !$0.heading}) else { return }
                menu.wasSelected=true;closePopup();store.playInterfaceCue(.menuSelect);menu.onSelect?(value)
            case "popup": openPopup(value, body: body)
            case "mode":
                guard role == "sidebar", !store.hasBlockingDialog, store.isConnected,
                      !store.isLoading, !store.isSubmitting, !store.isConnecting else { return }
                guard let target = WorkspaceMode.allCases.first(where: { $0.rawValue.lowercased() == value }) else { return }
                if target == .duet {
                    guard store.mode == .bot, body["originMode"] as? String == modeName, body["ownerProfile"] as? String == store.profile,
                          body["originRoom"] as? String == (store.botRoomID ?? ""),
                          body["origin"] as? String == (store.sessionID ?? ""), store.canCreateConversation,
                          store.sidebarVisible || store.sidebarPreview else { return }
                }
                closePopup(); store.switchMode(target)
            case "botOpen":
                guard role == "sidebar", store.mode == .bot, store.activeCoworkers.contains(where: { $0.id == value }) else { return }
                Task { await store.openBot(value, userInitiated: true) }
            case "botContextMenu":
                guard role == "sidebar", store.mode == .bot, let sidebar,
                      let kind = body["kind"] as? String, ["coworker", "room"].contains(kind),
                      let rect = body["anchor"] as? [String: Double], ["x", "y", "width", "height"].allSatisfy({ rect[$0]?.isFinite == true }) else { return }
                let css = CGRect(x: rect["x"]!, y: rect["y"]!, width: rect["width"]!, height: rect["height"]!)
                guard css.width > 0, css.height > 0, sidebar.bounds.insetBy(dx: -1, dy: -1).contains(css) else { return }
                let local = sidebar.isFlipped ? css : CGRect(x: css.minX, y: sidebar.bounds.height - css.maxY, width: css.width, height: css.height)
                closePopup(); store.openBotContextMenu(id: value, room: kind == "room", anchor: local, source: sidebar)
            case "botRailMenu":
                guard role == "sidebar", store.mode == .bot, let sidebar, ["create", "browse"].contains(value),
                      let rect = body["anchor"] as? [String: Double], ["x", "y", "width", "height"].allSatisfy({ rect[$0]?.isFinite == true }) else { return }
                let css = CGRect(x: rect["x"]!, y: rect["y"]!, width: rect["width"]!, height: rect["height"]!)
                guard css.width > 0, css.height > 0, sidebar.bounds.insetBy(dx: -1, dy: -1).contains(css) else { return }
                let local = sidebar.isFlipped ? css : CGRect(x: css.minX, y: sidebar.bounds.height - css.maxY, width: css.width, height: css.height)
                closePopup(); store.openBotRailMenu(value, anchor: local, source: sidebar)
            case "openBotConversation":
                guard role == "botRoom", store.mode == .bot,
                      body["roomID"] as? String == store.botRoomID,
                      store.activeBotRoom?.memberIDs.contains(value) == true else { return }
                store.showBotConversationPreview(value)
            case "botAttachment":
                guard role == "botRoom", let room = body["roomID"] as? String,
                      let event = body["eventID"] as? String, room == store.botRoomID else { return }
                Task { await store.openBotAttachment(eventID: event, attachmentID: value, roomID: room) }
            case "botRoomRetry":
                guard role=="botRoom",let room=store.activeBotRoom,
                      let event=body["eventID"] as? String,let task=body["taskID"] as? String,
                      let member=body["memberID"] as? String,let generation=body["executionGeneration"] as? Int else { return }
                Task { await store.retryBotRoomEvent(eventID:event,taskID:task,memberID:member,generation:generation,room:room) }
            case "botRoom":
                guard role == "sidebar", store.mode == .bot else { return }; store.openBotRoom(value, userInitiated: true)
            case "botCreate":
                guard role == "sidebar", store.mode == .bot, ["", "group"].contains(value),
                      value.isEmpty || store.botGroupCandidates.count >= 2 else { return }
                store.botEditor = value.isEmpty ? "new" : "group"
            case "account":
                closePopup()
                if value == "settings" { store.openSettings() }
                else if value == "pi" { store.openPiAbout() }
                else if ["language","shortcuts"].contains(value) { store.openAccountSheet(value) }
            case "mobileRemoteToggle":
                guard role == "sidebar", value == "mobile-remote", store.mode != .bot,
                      body["ownerProfile"] as? String == store.profile, store.sidebarVisible || store.sidebarPreview,
                      let source = sidebar as? SidebarProjectionWebView, source.window?.isVisible == true,
                      !source.isHiddenOrHasHiddenAncestor, !source.visibleRect.isEmpty,
                      let rect = body["anchor"] as? [String: Double],
                      let x = rect["x"], let y = rect["y"], let width = rect["width"], let height = rect["height"],
                      [x, y, width, height].allSatisfy(\.isFinite), width > 0, height > 0,
                      x >= 0, x + width <= (source.railWidth ?? source.bounds.width) + 1,
                      y >= source.bounds.height - 80, y + height <= source.bounds.height + 1 else { return }
                closePopup()
                let owner = store.profile, mode = store.mode
                store.showMobileRemotePairing { [weak self, weak source] in
                    guard let self, let source, !disposed, sidebar === source, !store.showMobileRemote,
                          store.profile == owner, store.mode == mode, store.sidebarVisible || store.sidebarPreview,
                          !source.isHiddenOrHasHiddenAncestor, source.window?.isVisible == true else { return }
                    source.window?.makeFirstResponder(source)
                    source.evaluateJavaScript("document.querySelector('.workspace-sidebar-pane:not([inert]) button[data-mobile-remote-toggle]')?.focus({preventScroll:true})")
                }
            case "accountClose": store.accountSheet = nil
            case "settingsPage": store.openSettings(value)
            case "approval":
                if let provider = body["provider"] as? String {
                    guard role == "popup", let menu = store.referenceMenu, menu.kind == "approval",
                          body["menuID"] as? String == menu.id.uuidString else { return }
                    guard store.mode == .code, let owner = menu.permissionOwner,
                          owner.provider == store.codeProvider, owner.provider.rawValue == provider,
                          owner.profile == store.profile, owner.session == store.sessionID, owner.workspace == SessionProjectPath.canonical(store.workspace) else {
                        closePopup()
                        return
                    }
                } else { return }
                if store.antigravityMode {
                    guard let preset = AntigravityPermissionPreset(rawValue: value) else { closePopup(); return }
                    closePopup()
                    store.selectAntigravityPermissionPreset(preset)
                    return
                }
                closePopup()
                if store.codexMode {
                    store.requestCodexApprovalPreset(value)
                } else if value == "plan" { store.selectPlanning() }
                else if let mode = ApprovalMode(rawValue: value) { store.selectApprovalMode(mode) }
            case "codexPermissionHelp":
                guard role == "popup", let menu = store.referenceMenu, menu.kind == "approval",
                      body["menuID"] as? String == menu.id.uuidString, store.codexMode,
                      let url = URL(string: "https://developers.openai.com/codex/concepts/sandboxing#how-you-control-it") else { return }
                closePopup()
                NSWorkspace.shared.open(url)
            case "reloadApproval": Task { await store.prepareApprovalPicker() }
            case "filter":
                store.setSidebarSetting(body["key"] as? String ?? "", value: value); publish(force: true)
            case "search":
                guard role == "sidebar", !store.hasBlockingDialog else { return }
                closePopup(); store.showSearch = true
            case "navigate":
                closePopup()
                switch value {
                case "new": if !store.hasBlockingDialog { store.requestNewConversation() }
                case "projects": store.page = .projects
                case "artifacts": store.page = .artifacts
                case "scheduled": store.page = .scheduled
                case "customize": store.page = .customize
                case "sessions": store.page = .sessions; store.dismissSidebarPreview()
                case "botHome": if store.mode == .bot { store.page = .botHome }
                case "botTeam": if store.mode == .bot { store.page = .botTeam }
                case "botTasks": if store.mode == .bot { store.page = .botTasks }
                default: break
                }
            case "open":
                guard !store.isLoading, !store.isSubmitting, store.isConnected,
                      let row = store.sidebarHistorySessions.first(where: { $0.id == value }) else { return }
                closePopup()
                if store.sessionRecords[value]?.historyMode == .bot, let room = store.sessionRecords[value]?.botRoomID, !room.isEmpty {
                    guard store.botRooms.contains(where: { $0.id == room }) else { return }
                    store.openBotRoom(room, userInitiated: true)
                } else if store.sessionRecords[value]?.historyMode == .bot, let bot = store.activeCoworkers.first(where: { $0.sessionID == value }) {
                    Task { await store.openBot(bot.id, userInitiated: true) }
                } else {
                    if store.page == .conversation, store.sessionID != row.id { store.playInterfaceCue(.workspaceTab) }
                    Task { await store.openSession(row) }
                }
            case "openSplit":
                guard store.mode == .code, store.sidebarHistorySessions.contains(where: { $0.id == value }) else { return }
                closePopup(); Task { await store.openCodeSplit(value) }
            case "loadMore": Task { await store.refreshSessions(loadMore: true) }
            case "projectExpansion": store.setNavigationGroup(value,expanded:body["expanded"] as? Bool ?? false)
            case "sectionCreate": closePopup(); store.createSessionSection(assigning: body["id"] as? String)
            case "sectionRename":
                guard let name = body["id"] as? String, let token = body["token"] as? String else { return }
                do { try store.renameSessionSection(name, to: value); command(["action":"renameResult","token":token]) }
                catch { command(["action":"renameResult","token":token,"error":error.localizedDescription]) }
            case "sectionRenameStart":
                guard store.sessionSections.contains(value) else { return }; closePopup(); command(["action":"renameSection","id":value])
            case "sectionRemove": closePopup(); store.removeSessionSection(value)
            case "sectionNew": closePopup(); store.newConversationInSection(value)
            case "sectionMove":
                guard let delta = body["delta"] as? Int, [-1,1].contains(delta) else { return }; closePopup(); store.moveSessionSection(value,delta:delta)
            case "sectionAssign":
                guard let id = body["id"] as? String, let row = store.sidebarHistorySessions.first(where: { $0.id == id }),
                      store.sessionRecords[id]?.mode == .code, store.sessionRecords[id]?.callParentID?.isEmpty != false,
                      value.isEmpty || store.sessionSections.contains(value) else { return }
                closePopup(); store.setSessionGroup(row,group:value.isEmpty ? nil:value)
            case "projectNew": store.newCodeConversation(in:value)
            case "addProject": if store.mode == .code { _ = store.chooseWorkspace() }
            case "projectReveal":
                if store.mode == .code, store.navigationProjects.contains(value) { NSWorkspace.shared.open(URL(fileURLWithPath:value)) }
            case "projectRemove":
                guard role == "popup", store.mode == .code, let menu = store.referenceMenu,
                      menu.kind == "project", menu.rowID == value, store.navigationProjects.contains(value) else { return }
                closePopup(); store.removeProjectSection(value)
            case "moveProject":
                guard store.mode == .code, let id = body["id"] as? String,
                      store.navigationProjects.contains(value) || value.isEmpty,
                      store.sessionRecords[id]?.mode == .code, !store.navigationActivity(id).running, !store.navigationActivity(id).awaiting else { return }
                closePopup(); Task { await store.performSessionLibraryAction("move",ids:[id],project:value.isEmpty ? PiRuntime.workspace.path : value) }
            case "rowAction":
                guard let id = body["id"] as? String, let row = store.sidebarHistorySessions.first(where: { $0.id == id }) else { return }
                // Bot lifecycle mutations belong to its native team controls,
                // not the default profile's CLI session-history commands.
                guard store.sessionRecords[id]?.historyMode != .bot || value == "unread" else { return }
                closePopup()
                switch value {
                case "workspace": store.registerWorkspaceSession(row.id)
                case "workspaceRemove": Task { await store.removeWorkspaceSession(row.id) }
                case "rename": command(["action":"rename", "id":id])
                case "pin": if !store.busy { store.toggleSessionPin(row) }
                case "unread": store.markSessionUnread(row)
                case "archive": store.toggleSessionArchive(row)
                case "delete": store.deleteSession(row)
                default: break
                }
            case "rename":
                guard let id = body["id"] as? String, let token = body["token"] as? String,
                      let row = store.sidebarHistorySessions.first(where: { $0.id == id }) else { return }
                guard store.sessionRecords[id]?.historyMode != .bot else {
                    command(["action":"renameResult", "token":token, "error":InterfaceLanguage.text("请在 Bot 中修改同事或群聊名称。",locale:store.interfaceLocale)]); return
                }
                Task {
                    do { try await store.renameSession(row, to: value); command(["action":"renameResult", "token":token]) }
                    catch { store.error = error.localizedDescription; command(["action":"renameResult", "token":token, "error":error.localizedDescription]) }
                }
            default: break
            }
        }
        private func openPopup(_ kind: String, body: [String: Any]) {
            guard ["filter","row","navigation","account","approval","section","project"].contains(kind), let sidebar, let window = sidebar.window,
                  let rect = body["anchor"] as? [String: Double] else { return }
            if kind == "section", !store.sessionSections.contains(body["id"] as? String ?? "") { return }
            if kind == "project", !store.navigationProjects.contains(body["id"] as? String ?? "") { return }
            closePopup()
            if kind == "account" { store.showAccountMenu = true }
            if kind == "approval" { store.showApprovalPicker = true; Task { await store.prepareApprovalPicker() } }
            let css = NSRect(x:rect["x"] ?? 0, y:rect["y"] ?? 0, width:rect["width"] ?? 0, height:rect["height"] ?? 0)
            let local = sidebar.isFlipped ? css : NSRect(x:css.minX, y:sidebar.bounds.height-css.maxY, width:css.width, height:css.height)
            let menu = ReferenceMenuRequest(kind:kind, screenAnchor:window.convertToScreen(sidebar.convert(local, to:nil)), rowID:body["id"] as? String, sourceView:sidebar, returnResponder:window.firstResponder)
            if kind == "approval" {
                menu.permissionOwner = (store.codeProvider, store.profile, SessionProjectPath.canonical(store.workspace), store.sessionID)
            }
            store.referenceMenu = menu
            store.nativeMenuDepth += 1
        }
        private func openPermissionMenu(_ body:[String:Any]) {
            guard role == "permission", let token = body["token"] as? String, UUID(uuidString: token) != nil else { return }
            let session = permissionSession
            let ownerSession = session ?? store.sessionID
            let profile = store.profile
            guard let sidebar, let window = sidebar.window, window.isKeyWindow, !sidebar.isHiddenOrHasHiddenAncestor,
                  body["id"] as? String == filter,
                  let request = store.permissionRequest(id: filter, session: session), let rect = body["anchor"] as? [String: Double],
                  ["x","y","width","height"].allSatisfy({rect[$0]?.isFinite == true}) else {
                controlResult(token: token, success: false, error: "权限请求已更新，请重试。"); return
            }
            let css=CGRect(x:rect["x"]!,y:rect["y"]!,width:rect["width"]!,height:rect["height"]!)
            guard css.width>0,css.height>0,sidebar.bounds.insetBy(dx:-1,dy:-1).contains(css) else {
                controlResult(token:token,success:false,error:"权限请求已更新，请重试。");return
            }
            let choices=PermissionPrompt(request.params).options
            let primary=choices.first { $0.kind == "allow_once" } ?? choices.first { $0.kind.hasPrefix("allow") }
            let deny=choices.first { $0.kind.hasPrefix("reject") }
            let policies=choices.filter { $0.id != primary?.id && $0.id != deny?.id }
            guard !policies.isEmpty else { controlResult(token:token,success:true);return }
            closePopup();detachedMenu?.dismiss()
            let local=sidebar.isFlipped ? css:CGRect(x:css.minX,y:sidebar.bounds.height-css.maxY,width:css.width,height:css.height)
            let menu=ReferenceMenuRequest(kind:"custom",screenAnchor:window.convertToScreen(sidebar.convert(local,to:nil)),rowID:nil,sourceView:sidebar,returnResponder:window.firstResponder)
            menu.externalPresentation=true;menu.label=InterfaceLanguage.text("更多权限选项");menu.minimumWidth=200
            menu.items=policies.map { ReferenceMenuItem(id:$0.id,title:$0.label,destructive:$0.kind.hasPrefix("reject")) }
            menu.onDismiss={ [weak self] in self?.controlResult(token:token,success:true) }
            menu.onSelect={ [weak self] option in
                guard let self else { return }
                guard self.store.profile == profile, self.permissionSession == session,
                      session != nil || self.store.sessionID == ownerSession,
                      self.store.permissionRequest(id: request.id.uuidString, session: session)?.id == request.id,
                      policies.contains(where: { $0.id == option }) else {
                    self.controlResult(token: token, success: false, error: "权限请求已更新，请重试。"); return
                }
                var failure: String?
                let success: Bool
                if let session {
                    success = self.store.resolveFromCompanion(session: session, requestID: request.id, optionID: option, onFailure: { failure = $0 })
                } else {
                    success = self.store.resolve(request, optionID: option, onFailure: { failure = $0 })
                }
                self.controlResult(token: token, success: success, error: failure ?? "操作未完成，请重试。")
            }
            store.referenceMenu=menu;store.nativeMenuDepth+=1
            detachedMenu=ReferenceDetachedMenu(store:store,request:menu,dark:dark,reduced:reduced)
        }
        private func closePopup() {
            guard let menu = store.referenceMenu else { return }
            store.referenceMenu = nil
            if menu.kind == "account" { store.showAccountMenu = false }
            if menu.kind == "approval" { store.showApprovalPicker = false }
            store.nativeMenuDepth = max(0,store.nativeMenuDepth-1)
            menu.didDismiss()
            DispatchQueue.main.async { [weak store] in
                guard let store, store.referenceMenu == nil, !store.showSettings, !store.showMobileRemote, store.accountSheet == nil, !store.hasBlockingDialog,
                      let view = menu.sourceView, let window = view.window, window.isKeyWindow else { return }
                window.makeFirstResponder(menu.returnResponder ?? view)
                (view as? WKWebView)?.evaluateJavaScript("window.plaudeSidebarRestoreFocus?.()", completionHandler:nil)
            }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            resetDocument(webView)
            webView.reload()
        }
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            if role == "botRoom" { roomNavigation = navigation }
            resetDocument(webView)
        }
        private func resetDocument(_ webView: WKWebView) {
            snapshotQueue.beginDocument()
            lastSnapshot = nil
            presentedMenuID = nil
            railGeometry?.suspend(webView)
            if role == "botRoom" { contentReadiness.reset(); watchRoomFirstPaint() }
        }
        private func watchRoomFirstPaint() {
            roomFirstPaintDeadline?.cancel()
            let token = contentReadiness.token
            roomFirstPaintDeadline = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                guard let self, self.contentReadiness.token == token else { return }
                self.failRoomRenderer("Timed out waiting for the room to render")
            }
        }
        private func failRoomRenderer(_ detail: String) {
            let token = contentReadiness.token
            guard !disposed, roomVideoScope != nil, failedRoomToken != token else { return }
            failedRoomToken = token
            roomFirstPaintDeadline?.cancel()
            store.logs = String((store.logs + "\nBot room renderer: " + String(detail.prefix(1000))).suffix(12000))
            contentReadiness.fail()
            onContentFailure?()
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard role == "botRoom", roomNavigation === navigation, (error as? URLError)?.code != .cancelled else { return }
            failRoomRenderer(error.localizedDescription)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url == surfaceURL ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let requested = task.request.url, requested.scheme == "plaude-chat" else { task.didFailWithError(URLError(.unsupportedURL)); return }
            if requested.host == "video-cover" {
                guard !disposed, webView === sidebar, let scope = roomVideoScope,
                      roomVideoCards.owns(scope), let bytes = roomVideoCards.cover(requested),
                      let response = HTTPURLResponse(url: requested, statusCode: 200, httpVersion: "HTTP/1.1",
                                                     headerFields: ["Content-Type": "image/jpeg", "Cache-Control": "no-store"]) else {
                    task.didFailWithError(URLError(.noPermissionsToReadFile)); return
                }
                task.didReceive(response); task.didReceive(bytes); task.didFinish(); return
            }
            guard let root = requested.host == "surface" ? base : requested.host == "reference" ? reference : nil else { task.didFailWithError(URLError(.unsupportedURL)); return }
            let url = root.appendingPathComponent(requested.path).standardizedFileURL.resolvingSymlinksInPath(), ext = url.pathExtension.lowercased()
            let allowed = requested.host == "surface" ? ["html","js","css"] : ["css","woff2","woff","ttf","png","svg","js","mjs"]
            if requested.host == "reference", ["js","mjs"].contains(ext),
               (!referenceModules.contains(url.lastPathComponent) || url.deletingLastPathComponent() != reference.appendingPathComponent("assets/v1").standardizedFileURL.resolvingSymlinksInPath()) {
                task.didFailWithError(URLError(.noPermissionsToReadFile)); return
            }
            guard url.path.hasPrefix(root.standardizedFileURL.resolvingSymlinksInPath().path + "/"), allowed.contains(ext),
                  let values = try? url.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey]), values.isRegularFile == true,
                  (values.fileSize ?? .max) < 32 * 1024 * 1024, let bytes = try? Data(contentsOf: url) else { task.didFailWithError(URLError(.noPermissionsToReadFile)); return }
            let mime = ["html":"text/html", "js":"text/javascript", "mjs":"text/javascript", "css":"text/css", "woff2":"font/woff2", "woff":"font/woff", "ttf":"font/ttf", "png":"image/png", "svg":"image/svg+xml"][ext] ?? "application/octet-stream"
            task.didReceive(HTTPURLResponse(url: requested, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":mime,"Access-Control-Allow-Origin":"*"])!)
            task.didReceive(bytes); task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }
}

final class ReferenceMenuRequest: Identifiable {
    let id = UUID()
    var kind: String
    var screenAnchor: CGRect
    var rowID: String?
    var permissionOwner: (provider: CodeProvider, profile: String, workspace: String, session: String?)?
    weak var sourceView: NSView?
    weak var returnResponder: NSResponder?
    var label = "更多选项"
    var items: [ReferenceMenuItem] = []
    var minimumWidth: CGFloat = 200
    var preferredSide: ReferenceMenuSide = .bottom
    var onSelect: ((String)->Void)?
    var externalPresentation=false
    var wasSelected=false
    var onDismiss:(()->Void)?
    var closePresentation:(()->Void)?
    private var dismissed=false
    func didDismiss() { guard !dismissed else { return };dismissed=true;if !wasSelected { onDismiss?() };onDismiss=nil }
    init(kind: String, screenAnchor: CGRect, rowID: String?, sourceView: NSView, returnResponder: NSResponder?) {
        self.kind = kind; self.screenAnchor = screenAnchor; self.rowID = rowID
        self.sourceView = sourceView; self.returnResponder = returnResponder
    }
}

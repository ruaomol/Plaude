import SwiftUI
import WebKit
import QuickLookThumbnailing
import UniformTypeIdentifiers
import CryptoKit
import Combine
import PiKit

/// Trusted transcript UI. Model HTML never executes here: Markdown disables raw
/// HTML, and artifact previews retain their separate opaque-origin sandbox.
struct ChatTranscriptSurface: NSViewRepresentable {
    var bottomInset: CGFloat = 0
    var dockTopInset: CGFloat = 0
    var conversationID: String?
    var sendMotionMode: WorkspaceMode?
    var botSurface = false
    var onContentReady: ((Bool) -> Void)?
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var preferences: InterfacePreferences
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @AppStorage("codeTranscriptMode") private var codeTranscriptMode = "thinking"

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, botSurface: botSurface, sendMotionMode: sendMotionMode)
    }
    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = ReferenceWebRuntime.dataStore
        configuration.setURLSchemeHandler(context.coordinator, forURLScheme: "plaude-chat")
        configuration.userContentController.add(context.coordinator, name: "chat")
        let view = FileDropWebView(frame: .zero, configuration: configuration)
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = context.coordinator
        context.coordinator.surfaceView = view
        view.load(URLRequest(url: context.coordinator.surfaceURL))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.contentReadiness.onChange = onContentReady
        (view as? FileDropWebView)?.fileDropSessionID = conversationID
        let hidden = conversationID == nil && ((store.mode == .chat || store.mode == .duet) && store.previewFile != nil || store.showsConversationHome && !(store.mode == .duet && store.dot.findOpen))
        view.isHidden = hidden
        view.setAccessibilityHidden(hidden)
        context.coordinator.updateSelectionVisibility(hidden: hidden)
        context.coordinator.update(store: store, preferences: preferences, dark: colorScheme == .dark, reducedMotion: reduceMotion, transcriptMode: codeTranscriptMode, bottomInset: bottomInset, dockTopInset: dockTopInset, conversationID: conversationID)
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.invalidate()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "chat")
        view.stopLoading(); view.navigationDelegate = nil
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler, WKURLSchemeHandler {
        let surfaceURL: URL
        private struct ProjectionRequest {
            let preferences: InterfacePreferences
            let dark: Bool, reducedMotion: Bool
            let transcriptMode: String
            let bottomInset: CGFloat, dockTopInset: CGFloat
            let conversationID: String?
        }
        private struct Revision: Equatable {
            let profile: String
            let session: String?, workspace: String, items: [TranscriptItem]
            let mode: String, codeProvider: String, transcriptMode: String, cancelling: Bool, usage: TokenUsage?
            let active: Bool, loading: Bool, focused: Bool, disabled: Bool, approval: Bool, dark: Bool, reduced: Bool
            let approvalToolIDs: [String]
            let font: String, size: CGFloat, preview: String?, locale: String
            let bottomInset: CGFloat, dockTopInset: CGFloat
            let started: Date?, completed: Date?
            let questions: [UserQuestionRequest], questionItems: [String], answers: [String: [String: String]]
            let artifacts: [String], completionTimes: [Double?], minute: Int
            let presentations: [String: JSON]
            let callTasks:[JSON]
            let botRoster: [BotCoworker], botLinks: [JSON]
            let dotColor: String?, dotFind: Bool, dotMascot: String?
            let botCallRevision: UInt64
            let editingID: String?, editText: String?, editError: String?
            let intelligentUI: [String: IntelligentUIRecord]
            let videoPreviewRevision: Int, videoDocument: String
            let antigravityImageRevision: Int
        }
        weak var surfaceView: WKWebView?
        private var store: AppStore
        private var ready = false
        private var sending = false
        private var session = ""
        private var scheduled: Task<Void, Never>?
        private var requestedConversationID: String?
        private var requestedProjection: ProjectionRequest?
        private var latestProjection: ProjectionRequest?
        private let videoCards = TranscriptVideoCards()
        private var videoPreviewObservation: AnyCancellable?
        #if DEBUG
        private(set) var builtSnapshotCount = 0
        #endif
        private var pendingSnapshot: [String: Any]?
        private var pendingVersion = 0, sentVersion = -1
        private var navigationGeneration = 0
        private var intelligentSurfaceID = UUID().uuidString
        let contentReadiness = BotSurfaceReadiness()
        private let botSurface: Bool
        private let sendMotionMode: WorkspaceMode?
        private var pendingRowData: [String:Data] = [:]
        private var sentRows: [String: Data] = [:]
        private struct Projection {
            let item: TranscriptItem, minute: Int, widget: JSON?, answers: [String:String]
            let videos: TranscriptVideoCards.Row?
            let row: [String:Any]
            let encoded: Data
        }
        private struct CachedScene {
            let signature: String, files: [String:LocalArtifact], fileIDs: [String:String], turnFiles: [String:[String]]
            let toolLocationIDs: [String: String]
            let attachments: [String:[[String:Any]]], blobs: [String:Data], metadata: [String:[String:Any]]
            let projections: [String:Projection]
        }
        private var projections: [String:Projection] = [:]
        private var sceneCache: [String:CachedScene] = [:]
        private var knownWebSessions = Set<String>()
        private var sceneOrder: [String] = []
        private var fileSignature = ""
        private var files: [String: LocalArtifact] = [:]
        private var fileIDs: [String: String] = [:]
        private var toolLocationIDs: [String: String] = [:]
        private var turnFiles: [String: [String]] = [:]
        private var attachmentFiles: [String: [[String: Any]]] = [:]
        private var antigravityImageResolutions: [String: AntigravityImageArtifacts.Resolution] = [:]
        private var blobs: [String: Data] = [:]
        private var fileMetadata: [String: [String: Any]] = [:]
        private var thumbnailTasks: [String: Task<Void, Never>] = [:]
        private let linkPreviews = LinkPreviewLoader()
        private var linkPreviewTask: Task<Void, Never>?
        private var linkPreviewID: String?
        private let selectionAssistant = SelectionAssistant()
        private var selectionSurfaceHidden = false
        private var menuTargets: [MenuTarget] = []
        private var disposed = false
        private var revision: Revision?
        private let base = Bundle.main.resourceURL?.appendingPathComponent("ChatSurface")
        private let reference: URL = {
            if let bundled = Bundle.main.resourceURL?.appendingPathComponent("ChatReference"), FileManager.default.fileExists(atPath: bundled.path) { return bundled }
            return PlaudeEdition.resourceRoot.appendingPathComponent(".build/ChatReference")
        }()
        private lazy var referenceModules: Set<String> = {
            guard let data = try? Data(contentsOf: reference.appendingPathComponent("lazy-modules.json")),
                  let names = try? JSONDecoder().decode([String].self, from: data) else { return [] }
            return Set(names)
        }()

        init(store: AppStore, botSurface: Bool = false, sendMotionMode: WorkspaceMode? = nil) {
            self.store = store
            self.botSurface = botSurface
            self.sendMotionMode = sendMotionMode
            surfaceURL = URL(string: "plaude-chat://surface/" + (botSurface ? "bot-chat.html" : "index.html"))!
            super.init()
            videoPreviewObservation = store.videoLinkPreviews.$revision.dropFirst().sink { [weak self] _ in
                guard let self else { return }
                requestedProjection = latestProjection
                enqueue()
            }
        }
        func invalidate() {
            disposed = true; scheduled?.cancel()
            contentReadiness.onChange = nil
            selectionAssistant.cancel()
            linkPreviewTask?.cancel()
            videoPreviewObservation?.cancel()
            thumbnailTasks.values.forEach { $0.cancel() }; thumbnailTasks = [:]
        }
        func updateSelectionVisibility(hidden: Bool) {
            defer { selectionSurfaceHidden = hidden }
            guard hidden, !selectionSurfaceHidden else { return }
            selectionAssistant.cancel()
            surfaceView?.evaluateJavaScript("window.plaudeDismissSelection?.()", completionHandler: nil)
        }
        func update(store: AppStore, preferences: InterfacePreferences, dark: Bool, reducedMotion: Bool, transcriptMode: String, bottomInset: CGFloat, dockTopInset: CGFloat, conversationID: String? = nil) {
            guard !disposed else { return }
            self.store = store
            requestedConversationID = conversationID
            if botSurface {
                let display = store.codeConversationSnapshot(conversationID)
                contentReadiness.update(scope: [store.profile, display.sessionID ?? "pending"].joined(separator: "|"), restoring: display.isLoading && display.transcript.items.isEmpty)
            }
            // Consume the latest inputs at the existing WebKit publication
            // boundary. Building and discarding a full projection on every
            // SwiftUI update ties streaming and window layout to the same CPU burst.
            latestProjection = .init(preferences: preferences, dark: dark, reducedMotion: reducedMotion,
                transcriptMode: transcriptMode, bottomInset: bottomInset, dockTopInset: dockTopInset, conversationID: conversationID)
            requestedProjection = latestProjection
            enqueue()
        }
        private func project(_ request: ProjectionRequest) {
            let preferences = request.preferences, dark = request.dark, reducedMotion = request.reducedMotion
            let transcriptMode = request.transcriptMode, bottomInset = request.bottomInset, dockTopInset = request.dockTopInset
            let conversationID = request.conversationID
            let display = store.codeConversationSnapshot(conversationID)
            let focused = conversationID == nil || conversationID == store.sessionID
            let codeApprovals: [JSON] = display.sessionID.map { id in
                switch display.codeProvider {
                case .codex: store.codexApprovalRequests(for: id)
                case .antigravity: store.antigravityApprovalRequests(for: id)
                case .pi: []
                }
            } ?? []
            let approvalToolIDs = display.codeProvider == .antigravity
                ? codeApprovals.map { $0["toolItemID"].string }.filter { !$0.isEmpty } : []
            let nextRevision = Revision(profile: store.profile, session: display.sessionID, workspace: display.workspace, items: display.transcript.items,
                mode: display.mode.rawValue, codeProvider: display.codeProvider.rawValue, transcriptMode: transcriptMode, cancelling: display.isCancelling, usage: display.lastTurnUsage,
                active: display.isRunning || display.isSubmitting, loading: display.isLoading, focused: focused, disabled: !focused || store.busy || !store.isConnected,
                approval: !display.permissions.isEmpty || !codeApprovals.isEmpty, dark: dark, reduced: reducedMotion, approvalToolIDs: approvalToolIDs, font: preferences.conversationFont,
                size: preferences.bodySize, preview: store.previewFile?.revision,locale:store.interfaceLocale,bottomInset: bottomInset, dockTopInset: dockTopInset, started: display.turnStartedAt, completed: display.lastCompletedAt,
                questions: display.questions.map(\.request), questionItems: display.questions.map(\.itemID), answers: display.questionAnswers,
                artifacts: store.artifactLibrary.map(\.revision), completionTimes: display.sessionID.flatMap { store.sessionRecords[$0]?.responseTimes } ?? [],
                minute: Int(Date().timeIntervalSince1970 / 60), presentations: display.toolPresentations,
                callTasks:store.callTaskPresentationRows(),
                botRoster: display.mode == .bot ? store.botCoworkers : [], botLinks: display.mode == .bot ? store.botLinks : [],
                dotColor: display.mode == .duet ? store.dotChannel.color.rawValue : nil, dotFind: display.mode == .duet && store.dot.findOpen,
                dotMascot: display.mode == .duet ? store.dot.mascot : nil,
                botCallRevision: store.botCallRevision,
                editingID: focused ? store.editingUserID:nil, editText: store.editingUserID == nil ? nil : store.editingMessageText,
                editError: store.editingUserID == nil ? nil : store.error,
                intelligentUI: display.sessionID.flatMap { store.sessionRecords[$0]?.intelligentUI } ?? [:],
                videoPreviewRevision: store.videoLinkPreviews.revision, videoDocument: intelligentSurfaceID,
                antigravityImageRevision: display.codeProvider == .antigravity ? store.antigravityImageRevision : 0)
            guard revision != nextRevision else { return }
            #if DEBUG
            builtSnapshotCount += 1
            #endif
            if let previousProfile = revision?.profile, previousProfile != nextRevision.profile {
                // Canonical strings and item ids are profile-local. Retire
                // every presentation/resource cache before reusing this view.
                selectionAssistant.cancel(); linkPreviewTask?.cancel(); linkPreviewID = nil
                thumbnailTasks.values.forEach { $0.cancel() }; thumbnailTasks = [:]
                sceneCache = [:]; sceneOrder = []; projections = [:]; sentRows = [:]
                files = [:]; fileIDs = [:]; toolLocationIDs = [:]; turnFiles = [:]; attachmentFiles = [:]; blobs = [:]; fileMetadata = [:]; antigravityImageResolutions = [:]
                fileSignature = ""; session = ""
                navigationGeneration += 1; intelligentSurfaceID = UUID().uuidString; sending = false
            }
            if revision?.locale != nextRevision.locale { projections=[:];sceneCache=[:];sentRows=[:];fileSignature="" }
            revision = nextRevision
            let nextSession = display.sessionID ?? "pending"
            if nextSession != session {
                selectionAssistant.cancel()
                linkPreviewTask?.cancel(); linkPreviewID = nil
                if !session.isEmpty {
                    sceneCache[session] = CachedScene(signature:fileSignature,files:files,fileIDs:fileIDs,turnFiles:turnFiles,toolLocationIDs:toolLocationIDs,attachments:attachmentFiles,blobs:blobs,metadata:fileMetadata,projections:projections)
                }
                session = nextSession; sentRows = [:]; fileSignature = ""
                thumbnailTasks.values.forEach { $0.cancel() }; thumbnailTasks = [:]
                files = [:]; fileIDs = [:]; toolLocationIDs = [:]; turnFiles = [:]; attachmentFiles = [:]; fileMetadata = [:]; blobs = [:]; antigravityImageResolutions = [:]
                projections = [:]
                if let cached = sceneCache.removeValue(forKey:session) {
                    fileSignature = cached.signature; files = cached.files; fileIDs = cached.fileIDs; turnFiles = cached.turnFiles
                    toolLocationIDs = cached.toolLocationIDs
                    attachmentFiles = cached.attachments; blobs = cached.blobs; fileMetadata = cached.metadata; projections = cached.projections
                }
                sceneOrder.removeAll { $0 == session }; sceneOrder.append(session)
                while sceneOrder.count > 3 { sceneCache.removeValue(forKey:sceneOrder.removeFirst()) }
            }
            let isCompanion = store.isCompanionSession(nextSession)
            let items = isCompanion ? CompanionReplyProjection.project(display.transcript.items,streaming:display.isRunning || display.isSubmitting,bilingual:store.companionUsesSpokenText(nextSession),detectLanguageTags:true):display.transcript.items
            let videoRows = videoCards.update(scope: nextRevision.profile + "|" + nextSession + "|" + intelligentSurfaceID,
                messages: items.compactMap { item in
                    guard !isCompanion, item.kind == .user else { return nil }
                    return .init(id: item.id, text: item.text)
                }, previews: store.videoLinkPreviews)
            let nativeAGSessionID = display.codeProvider == .antigravity ? store.nativeAntigravitySessionID(for: nextSession) : ""
            // Text deltas cannot trigger filesystem scans, QL rendering or OS app
            // resolution. Rebuild that table only when tool/resource state changes.
            let signature = display.workspace + "|" + display.codeProvider.rawValue + "|" + nativeAGSessionID + "|"
                + String(display.isRunning) + "|" + String(nextRevision.antigravityImageRevision) + "|"
                + items.map { item in
                let locations = item.antigravityTool?.locations?.map(\.path).joined(separator: "\u{0}") ?? ""
                return item.id + ":" + item.status + ":" + item.toolFilePath + ":" + String(item.content.count) + ":" + locations
            }.joined(separator: "|") + "|" + store.artifactLibrary.map(\.revision).joined(separator: "|") + "|" + display.toolPresentations.keys.sorted().map { $0 + display.toolPresentations[$0]!.pretty }.joined(separator: "|")
            if signature != fileSignature {
                fileSignature = signature
                let previousLocations = toolLocationIDs
                rebuildFiles(items, workspace: display.workspace, presentations: display.toolPresentations,
                             antigravity: display.codeProvider == .antigravity, nativeSessionID: nativeAGSessionID,
                             sessionActive: nextRevision.active)
                if previousLocations != toolLocationIDs {
                    projections = projections.filter { _, projection in
                        projection.item.antigravityTool?.locations?.allSatisfy { previousLocations[$0.path] == toolLocationIDs[$0.path] } ?? true
                    }
                }
            }
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
            var rendered: [[String: Any]] = []
            var encodedRows: [String:Data] = [:]
            var answers = display.questionAnswers
            let botOwner = nextRevision.botRoster.first { $0.sessionID == display.sessionID }
            let exchangeRoster = nextRevision.botRoster.filter { !$0.archived && !$0.creating && !$0.clearing }
            for item in items {
                if item.kind == .notice, item.input["companionEvent"] == .bool(true), item.text.isEmpty { continue }
                for response in item.questionAnswers { answers[item.id, default: [:]][response.question] = response.answer }
                let recorded = answers[item.id] ?? [:]
                let incoming = botOwner.flatMap { BotCollaborationPresentation.incoming(item, recipient: $0, roster: exchangeRoster, links: nextRevision.botLinks) }
                var widget: JSON? = incoming ?? BotCollaborationPresentation.widget(item, bots: nextRevision.botRoster, source: botOwner?.id, links: nextRevision.botLinks) ?? ToolPresentationIndex.inlineSkills(item) ?? display.toolPresentations[item.id] ?? ClawdTaskPresentation.widget(for:item,rows:nextRevision.callTasks)
                if let plan = item.codePlan { widget = .object(["type": .string("plan"), "items": .array(plan)]) }
                if DesktopTranscriptSupport.isImageGenerationTool(item) {
                    let native = display.toolPresentations[item.id] ?? .null
                    let agResolution = display.codeProvider == .antigravity ? antigravityImageResolutions[item.id] : nil
                    let rawPath = agResolution?.path ?? DesktopTranscriptSupport.imageGenerationPath(item, native: native)
                    let canonicalPath = rawPath.hasPrefix("/") ? URL(fileURLWithPath: rawPath).standardizedFileURL.resolvingSymlinksInPath().path : ""
                    let fileID = fileIDs["tool:" + item.id] ?? (!rawPath.isEmpty ? fileIDs[rawPath] : nil) ?? (!canonicalPath.isEmpty ? fileIDs[canonicalPath] : nil) ?? fileIDs["inline:" + item.id]
                    let file = fileID.flatMap { fileMetadata[$0] }
                    let image = file?["generatedImage"] as? String ?? ""
                    let state: String
                    if native["status"].string == "cancelled" || ["cancelled", "stopped"].contains(item.status) ||
                        nextRevision.cancelling && item.status == "failed" && native.isNull {
                        state = "stopped"
                    } else if let agResolution {
                        if !image.isEmpty { state = "completed" }
                        else if agResolution.state == .running { state = "running" }
                        else { state = "failed" }
                    } else if item.status == "failed" || native["status"].string == "failed" {
                        state = "failed"
                    } else if !image.isEmpty {
                        state = "completed"
                    } else if item.isToolPending && nextRevision.active {
                        state = "running"
                    } else if native.isNull && (nextRevision.active || nextRevision.loading) {
                        state = "loading"
                    } else {
                        state = "failed"
                    }
                    let requestedRatio = DesktopTranscriptSupport.requestedAspectRatio(from: item.input, override: agResolution?.aspectRatio)
                    let errorText = agResolution?.error ?? (native["error"].string.isEmpty ? item.input["error"].string : native["error"].string)
                    let editing = agResolution?.editing ?? (item.input["editing"] == .bool(true) || !item.input["image_url"].string.isEmpty || !item.input["reference_image_urls"].array.isEmpty)
                    widget = .object(["type": .string("image_generation"),
                        "status": .string(state),
                        "fileID": .string(file?["id"] as? String ?? ""),
                        "image": .string(image),
                        "title": .string(file?["name"] as? String ?? ""),
                        "provider": .string(display.mode == .code ? nextRevision.codeProvider : "pi"),
                        "requestedRatio": .number(requestedRatio),
                        "editing": .bool(editing),
                        "error": .string(errorText)])
                }
                let videos = videoRows[item.id]
                if let cached = projections[item.id], cached.item == item, cached.minute == nextRevision.minute,
                   cached.widget == widget, cached.answers == recorded, cached.videos == videos {
                    rendered.append(cached.row); encodedRows[item.id] = cached.encoded; continue
                }
                // Attachment bytes and tool payloads have their own cached
                // tables. Do not resend them with each assistant text delta.
                var projected = item
                projected.content = []
                projected.botToolReceipt = nil
                projected.antigravityTool = nil
                projected.codePlan = nil
                if !item.isQuestion { projected.input = .null }
                else {
                    if projected.input["questions"].array.isEmpty, let recorded = answers[item.id], !recorded.isEmpty {
                        projected.input = .object(["questions": .array(recorded.keys.sorted().map { .object(["question": .string($0)]) })])
                    }
                }
                guard let data = try? encoder.encode(projected), var row = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
                row["toolName"] = item.toolName; row["label"] = label(item)
                if item.kind == .assistant, item.text.contains("openui") {
                    row["intelligentPrograms"] = Dictionary(uniqueKeysWithValues: IntelligentUI.blocks(in: item.text).map { block in
                        (String(block.index), ["programID": block.programID, "closed": block.closed] as [String: Any])
                    })
                }
                if item.toolName == "end_voice_call" || isCompanion && ["tool_describe", "switch_voice_call", "change_voice_call_outfit"].contains(item.toolName) { row["kind"]="control" }
                if item.kind == .notice,item.input["companionEvent"] == .bool(true) {
                    row["eventKind"] = ["语音通话已接通":"call","Clawd 已挂断":"call-ended","Clawd 主动搭话":"reach-out","后台任务结果":"background-result","共享画面更新":"shared-screen"][item.text] ?? "companion"
                }
                row["subject"] = item.toolSubject; row["skill"] = item.isSkill
                // Preserve structured web targets before stripping raw tool input
                // from the display snapshot. Completion text can mention unrelated URLs.
                if item.kind == .tool {
                    let input = item.input
                    row["toolPath"] = item.toolFilePath; row["memoryAction"] = input["action"].string
                    if !input.isNull { row["request"] = input.pretty }
                    if ["terminal", "process", "execute_code"].contains(item.toolName) || item.antigravityTool?.kind == "execute" {
                        row["command"] = [input["command"].string, input["cmd"].string, input["code"].string, input.string].first { !$0.isEmpty } ?? ""
                    }
                    if let tool = item.antigravityTool {
                        row["providerToolKind"] = tool.kind
                        if !tool.name.isEmpty { row["toolName"] = tool.name }
                        if !item.title.isEmpty { row["label"] = item.title }
                        if let description = tool.description { row["providerToolDescription"] = description }
                        if let command = tool.command { row["command"] = TerminalOutputPresentation.withoutControlSequences(command) }
                        if let cwd = tool.cwd { row["toolCwd"] = cwd }
                        if let exitCode = tool.exitCode { row["toolExitCode"] = exitCode }
                        if let duration = tool.durationMs { row["toolDurationMs"] = duration }
                        if let ended = tool.endedAt { row["toolEndedAt"] = ended.timeIntervalSince1970 * 1_000 }
                        if let locations = tool.locations, !locations.isEmpty {
                            row["toolLocations"] = locations.map { location in
                                var result: [String: Any] = ["path": location.path]
                                if let line = location.line { result["line"] = line }
                                if let end = location.endLine { result["endLine"] = end }
                                if let id = toolLocationIDs[location.path] { result["fileID"] = id }
                                return result
                            }
                        }
                        if let diffs = tool.diffs, let data = try? encoder.encode(diffs), let stats = tool.diffStats {
                            row["providerDiffs"] = try? JSONSerialization.jsonObject(with: data)
                            row["providerDiffStats"] = ["added": stats.added, "removed": stats.removed]
                        }
                        if let skill = tool.skillName(path: item.toolFilePath, input: input) {
                            row["skill"] = true
                            row["subject"] = skill
                        }
                    }
                    if display.codeProvider == .codex, item.id.hasPrefix("codex:") {
                        let actions = input["codexActions"].array
                        if !actions.isEmpty, let data = try? encoder.encode(actions) {
                            row["providerToolActions"] = try? JSONSerialization.jsonObject(with: data)
                        }
                        if !input["command"].string.isEmpty {
                            row["command"] = TerminalOutputPresentation.withoutControlSequences(input["command"].string)
                        }
                        if let kind = ["read_file": "read", "search_files": "search", "list_files": "list",
                                       "view_image": "imageView", "codex_image_generation": "imageGeneration"][item.toolName] {
                            row["providerToolKind"] = kind
                        }
                        if let action = actions.first(where: { $0["kind"].string != "execute" }) {
                            let subject = action["kind"].string == "search" ? action["query"].string : action["name"].string
                            if !subject.isEmpty { row["subject"] = subject }
                        }
                    }
                    let urls = [input["url"].string, input["uri"].string] + input["urls"].array.map(\.string)
                    var seen = Set<String>()
                    let targets = urls.filter { URL(string: $0)?.scheme.map { ["http", "https"].contains($0) } == true && seen.insert($0).inserted }
                    if let target = targets.first { row["webURL"] = target; row["webURLs"] = targets }
                    // The original status row displays the characters actually
                    // received for a write, rather than an invented token count.
                    if item.isToolPending, ["write_file", "patch", "execute_code"].contains(item.toolName) {
                        let content = ["content", "code", "newText", "new_text", "text"].map { input[$0].string }.first { !$0.isEmpty }
                        if let content { row["writeCharacters"] = content.utf16.count }
                    }
                }
                row["pending"] = item.isToolPending; row["question"] = item.isQuestion
                if item.kind == .tool {
                    if let codex = BotCodexPresentation.detail(item, locale: store.interfaceLocale) {
                        row["label"] = "Codex"
                        row["detail"] = codex
                    } else {
                        let result = item.antigravityTool?.diffPreview ?? detail(item)
                        let output = item.antigravityTool?.output ?? ""
                        let displayDetail = result.isEmpty ? output : result
                        let codexCommand = display.codeProvider == .codex && item.id.hasPrefix("codex:") && !item.input["command"].string.isEmpty
                        row["detail"] = item.antigravityTool?.kind == "execute" || codexCommand
                            ? TerminalOutputPresentation.withoutControlSequences(displayDetail) : displayDetail
                    }
                }
                if item.kind == .tool, item.toolName == "get_intelligent_ui_guide" {
                    // Component instructions are model context, not transcript
                    // prose. Keep the real tool status without exposing its prompt.
                    row["request"] = nil; row["text"] = ""
                    row["detail"] = InterfaceLanguage.text("此工具提供交互界面的组件说明。", locale: store.interfaceLocale)
                }
                if DesktopTranscriptSupport.isImageGenerationTool(item) {
                    if display.codeProvider == .antigravity { row["toolName"] = "generate_image" }
                    row["request"] = nil; row["detail"] = nil; row["text"] = ""
                }
                if let widget, let data = try? encoder.encode(widget) {
                    row["widget"] = try? JSONSerialization.jsonObject(with: data)
                }
                if botSurface, item.botIncomingDelivery != nil { row["botIncoming"] = true }
                if let origin = item.botOperationalOrigin { row["botOperationalOrigin"] = origin.rawValue }
                if let videos { row["videoLinks"] = videos.wire }
                if let date = item.timestamp {
                    if display.mode == .duet && item.kind == .user {
                        let formatter = DateFormatter()
                        formatter.locale = Locale(identifier: store.interfaceLocale)
                        formatter.doesRelativeDateFormatting = true
                        formatter.dateStyle = .short
                        formatter.timeStyle = .short
                        row["timeLabel"] = formatter.string(from: date)
                    } else { row["timeLabel"] = relative(date) }
                }
                guard let encoded = try? JSONSerialization.data(withJSONObject:row,options:[.sortedKeys]) else { continue }
                projections[item.id] = Projection(item:item,minute:nextRevision.minute,widget:widget,answers:recorded,videos:videos,row:row,encoded:encoded)
                encodedRows[item.id] = encoded
                rendered.append(row)
            }
            let retainedIDs = Set(items.map(\.id)); projections = projections.filter { retainedIDs.contains($0.key) }
            let botDeliveries = nextRevision.botLinks.filter { link in
                guard let botOwner else { return false }
                return [link["sourceID"].string, link["targetID"].string].contains(botOwner.id) && ["queued", "claimed"].contains(link["status"].string)
            }
            let participantIDs = Set(botDeliveries.flatMap { [$0["sourceID"].string, $0["targetID"].string] })
            let botParticipants = (botOwner.map { [$0] } ?? []) + nextRevision.botRoster.filter { participantIDs.contains($0.id) && $0.id != botOwner?.id }
            var snapshot: [String: Any] = [
                "intelligentPrograms": Dictionary(uniqueKeysWithValues: rendered.compactMap { row -> (String, Any)? in
                    guard let id = row["id"] as? String, let programs = row["intelligentPrograms"] else { return nil }; return (id, programs)
                }),
                "intelligentStates": nextRevision.intelligentUI.mapValues { record -> [String: Any] in
                    let data = try? JSONEncoder().encode(record.state)
                    return ["programID": record.programID, "state": data.flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]]
                },
                "sessionID": session, "locale":store.interfaceLocale,"items": rendered, "busy": display.isRunning || display.isSubmitting,
                "botMode": display.mode == .bot,
                "dotColor": nextRevision.dotColor ?? "", "dotFind": nextRevision.dotFind,
                "dotMascot": nextRevision.dotMascot.flatMap { DotArtwork.thinkingMasks[$0] } ?? "",
                "botWorking": !botDeliveries.isEmpty,
                "botParticipants": botParticipants.map { bot -> [String: String] in ["id": bot.id, "name": bot.name, "avatarShape": bot.avatarShape, "avatarColor": bot.avatarColor, "state": store.botAvatarState(bot)] },
                "bots": nextRevision.botRoster.map { bot -> [String: String] in ["id": bot.id, "name": bot.name, "avatarShape": bot.avatarShape, "avatarColor": bot.avatarColor] },
                "loading": display.isLoading, "dark": dark, "reducedMotion": reducedMotion,
                "bottomInset": bottomInset,
                "viewport":store.transcriptPositions[session] ?? [:],
                "dockTopInset": dockTopInset,
                "splitPane": conversationID != nil,
                "readOnly": !focused,
                "controlsDisabled": !focused || store.busy || !store.isConnected,
                "mode": display.mode == .code ? "code" : "chat", "codeProvider": nextRevision.codeProvider, "transcriptMode": transcriptMode,
                "font": display.mode == .code || display.mode == .duet ? "sans" : preferences.conversationFont, "textSize": preferences.bodySize,
                "cancelling": display.isCancelling, "submitting": display.isSubmitting,
                "awaitingApproval": nextRevision.approval, "answers": answers,
                "attachments": attachmentFiles, "previewID": store.previewFile.flatMap { fileIDs[$0.id] } ?? "",
                "questions": display.questions.map { ["id": $0.id, "itemID": $0.itemID, "message": $0.request.message, "choices": $0.request.choices, "multiple": $0.request.multiple] as [String: Any] }
            ]
            if display.codeProvider == .antigravity {
                snapshot["approvalToolIDs"] = nextRevision.approvalToolIDs
            }
            // An outgoing workspace can still render during a mode switch.
            if !botSurface, let surfaceView, focused, sendMotionMode == display.mode,
               sendMotionMode == store.mode, store.page == .conversation,
               let sendMotion = store.conversationSendMotion.projection(profile: store.profile, mode: display.mode,
                    items: items, view: surfaceView, focused: focused, reduced: reducedMotion) {
                snapshot["sendMotion"] = sendMotion
            }
            if let botOwner {
                snapshot["owner"] = ["id":botOwner.id,"name":botOwner.name,"avatarShape":botOwner.avatarShape,"avatarColor":botOwner.avatarColor]
            } else { snapshot["owner"] = NSNull() }
            if display.mode == .bot {
                let calls = store.botCallProjection(session: nextSession, items: items, decision: !display.permissions.isEmpty || !display.questions.isEmpty)
                snapshot["callRecords"] = calls.records; snapshot["suppressedItemIDs"] = calls.suppressed
            } else {
                let calls = store.conversationCallProjection(mode: display.mode, session: nextSession, items: items)
                snapshot["callRecords"] = calls.records; snapshot["suppressedItemIDs"] = calls.suppressed
            }
            snapshot["editingID"] = focused ? store.editingUserID ?? "":""
            if let context=nextRevision.callTasks.first(where:{ $0["sessionID"].string == session }),let data=try? encoder.encode(context) {
                snapshot["backgroundTask"] = try? JSONSerialization.jsonObject(with:data)
                snapshot["font"]=preferences.conversationFont;snapshot["textSize"]=preferences.bodySize
            }
            snapshot["editText"] = store.editingUserID == nil ? "" : store.editingMessageText
            snapshot["editError"] = store.editingUserID == nil ? "" : store.error ?? ""
            if let usage = display.lastTurnUsage { snapshot["outputTokens"] = usage.output }
            snapshot["files"] = turnFiles.mapValues { ids in ids.compactMap { fileMetadata[$0] } }
            snapshot["linkFiles"] = fileMetadata.values.sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
            var completionLabels: [String: String] = [:]
            let turns = ConversationTurn.group(items), times = display.sessionID.flatMap { store.sessionRecords[$0]?.responseTimes } ?? []
            for (index, turn) in turns.enumerated() {
                if index < times.count, let seconds = times[index] { completionLabels[turn.id] = relative(Date(timeIntervalSince1970: seconds)) }
                else if index == turns.count - 1, !display.isRunning, let date = display.lastCompletedAt { completionLabels[turn.id] = relative(date) }
            }
            snapshot["completionLabels"] = completionLabels
            if let date = display.turnStartedAt { snapshot["startedAt"] = date.timeIntervalSince1970 * 1000 }
            if !nextSession.isEmpty && nextSession != "pending" { knownWebSessions.insert(nextSession) }
            let evictedScenes = Array(Set(sceneCache.keys).union(knownWebSessions).filter { store.isSessionDeleted($0) })
            for key in evictedScenes {
                sceneCache.removeValue(forKey: key)
                knownWebSessions.remove(key)
            }
            if !evictedScenes.isEmpty { snapshot["evictSessions"] = evictedScenes }
            pendingSnapshot = snapshot
            pendingRowData = encodedRows; pendingVersion += 1
        }
        private func enqueue() {
            guard ready, !sending, scheduled == nil, !disposed,
                  requestedProjection != nil || pendingVersion != sentVersion && pendingSnapshot != nil else { return }
            scheduled = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, let self else { return }
                self.scheduled = nil; self.publish()
            }
        }
        private func publish() {
            guard ready, !sending, !disposed else { return }
            if let request = requestedProjection {
                requestedProjection = nil
                project(request)
            }
            flush()
        }
        private func flush() {
            guard ready, !sending, pendingVersion != sentVersion, var snapshot = pendingSnapshot else { return }
            sentVersion = pendingVersion
            snapshot["intelligentSurfaceID"] = intelligentSurfaceID
            if botSurface { snapshot["projectionVersion"] = pendingVersion }
            if botSurface { snapshot["profile"] = store.profile; snapshot["renderToken"] = contentReadiness.token }
            // Keep JS item identities and historical Markdown intact. Only
            // changed rows cross the process boundary; the explicit order also
            // removes edited/retried messages without relying on array indices.
            let rows = snapshot["items"] as? [[String: Any]] ?? []
            var changed: [[String: Any]] = [], nextRows: [String: Data] = [:]
            for row in rows {
                guard let id = row["id"] as? String, let encoded = pendingRowData[id] else { continue }
                nextRows[id] = encoded
                if sentRows[id] != encoded { changed.append(row) }
            }
            sentRows = nextRows; snapshot["items"] = changed
            snapshot["itemOrder"] = rows.compactMap { $0["id"] as? String }; snapshot["partialItems"] = true
            sending = true
            let navigation = navigationGeneration
            // Structured JS arguments avoid interpolation into executable source.
            Task { @MainActor [weak self] in
                guard let self else { return }
                do { _ = try await self.surfaceView?.callAsyncJavaScript("window.plaudeUpdate(snapshot)", arguments: ["snapshot": snapshot], in: nil, contentWorld: .page) }
                catch { if self.navigationGeneration == navigation { self.ready = false; self.sentRows = [:]; self.sentVersion = -1; if !self.disposed { self.store.error = "聊天呈现更新失败：" + error.localizedDescription } } }
                guard self.navigationGeneration == navigation else { return }
                self.sending = false
                if !self.disposed { self.enqueue() }
            }
        }
        private func trustedImageArtifact(rawPath: String, workspace: String, includeTemporary: Bool = false) -> LocalArtifact? {
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.utf8.contains(0) else { return nil }
            let unprefixed = trimmed.hasPrefix("sandbox:/") ? String(trimmed.dropFirst("sandbox:".count)) : trimmed
            let decoded = unprefixed.removingPercentEncoding ?? unprefixed
            let root = URL(fileURLWithPath: workspace).standardizedFileURL.resolvingSymlinksInPath()
            let url: URL
            if decoded.hasPrefix("file://"), let parsed = URL(string: unprefixed), parsed.isFileURL { url = parsed }
            else if decoded.hasPrefix("/") { url = URL(fileURLWithPath: decoded) }
            else { url = root.appendingPathComponent(decoded) }
            let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
            var allowedRoots: [URL] = [root]
            let home = FileManager.default.homeDirectoryForCurrentUser
            allowedRoots.append(home.appendingPathComponent(".codex/generated_images").standardizedFileURL.resolvingSymlinksInPath())
            allowedRoots.append(AntigravityImageArtifacts.brainRoot)
            if includeTemporary {
                allowedRoots.append(FileManager.default.temporaryDirectory.standardizedFileURL.resolvingSymlinksInPath())
                allowedRoots.append(URL(fileURLWithPath: "/private/tmp").standardizedFileURL.resolvingSymlinksInPath())
            }
            guard allowedRoots.contains(where: { resolved.path.hasPrefix($0.path + "/") }),
                  let file = LocalArtifact(url: resolved),
                  (1...32 * 1024 * 1024).contains(file.byteCount),
                  generatedImageMIME(file) != nil else { return nil }
            return file
        }
        private func attachGeneratedImageURL(_ file: LocalArtifact, id: String) {
            let revision = SHA256.hash(data: Data(file.revision.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
            fileMetadata[id]?["generatedImage"] = "plaude-chat://generated-image/\(id)?revision=\(revision)"
        }
        private func rebuildFiles(_ items: [TranscriptItem], workspace: String, presentations: [String: JSON],
                                  antigravity: Bool, nativeSessionID: String = "", sessionActive: Bool = false) {
            turnFiles = [:]; attachmentFiles = [:]; toolLocationIDs = [:]
            antigravityImageResolutions = antigravity
                ? AntigravityImageArtifacts.resolve(items: items, nativeSessionID: nativeSessionID, workspace: workspace, sessionActive: sessionActive)
                : [:]
            var allowed = Set<String>()
            let root = URL(fileURLWithPath: workspace).standardizedFileURL.resolvingSymlinksInPath()
            for turn in ConversationTurn.group(items) {
                var generated: [String] = []
                for item in turn.items where DesktopTranscriptSupport.isImageGenerationTool(item) {
                    let agResolution = antigravity ? antigravityImageResolutions[item.id] : nil
                    let native = presentations[item.id] ?? .null
                    let path: String
                    if let agPath = agResolution?.path {
                        path = agPath
                    } else {
                        guard !item.isToolPending, !["failed", "cancelled", "stopped"].contains(item.status) else { continue }
                        if !native.isNull && native["status"].string != "completed" { continue }
                        path = DesktopTranscriptSupport.imageGenerationPath(item, native: native)
                    }
                    if let file = trustedImageArtifact(rawPath: path, workspace: workspace, includeTemporary: true) {
                        let id = register(file, allowed: &allowed, generatedImage: true)
                        fileIDs["tool:" + item.id] = id
                        fileIDs[path] = id
                        fileIDs[file.id] = id
                        fileMetadata[id]?["generatedBy"] = item.id
                        attachGeneratedImageURL(file, id: id)
                        generated.append(id)
                    } else if let block = item.content.first(where: { $0["type"].string == "image" || ($0["type"].string == "content" && $0["content"]["type"].string == "image") }) {
                        let content = block["type"].string == "content" ? block["content"] : block
                        if let image = registerInlineImage(content, allowed: &allowed), let id = image["id"] as? String {
                            fileIDs["tool:" + item.id] = id
                            fileIDs["inline:" + item.id] = id
                            fileMetadata[id]?["generatedBy"] = item.id
                            fileMetadata[id]?["generatedImage"] = image["image"]
                            generated.append(id)
                        }
                    }
                }
                var discoveredArtifacts = LocalArtifact.discover(in: turn.items, workspace: workspace)
                var seenPaths = Set(discoveredArtifacts.map(\.id))
                for item in turn.items where item.kind == .assistant {
                    for link in LocalArtifact.fileLinks(in: item.text) {
                        if let file = trustedImageArtifact(rawPath: link.destination, workspace: workspace, includeTemporary: true),
                           seenPaths.insert(file.id).inserted {
                            discoveredArtifacts.append(file)
                        }
                    }
                    for raw in AntigravityImageArtifacts.backtickImagePaths(in: item.text) {
                        if let file = trustedImageArtifact(rawPath: raw, workspace: workspace, includeTemporary: false),
                           !file.url.path.contains("/scratch/"),
                           seenPaths.insert(file.id).inserted {
                            discoveredArtifacts.append(file)
                        }
                    }
                }
                let discovered = discoveredArtifacts.map { file -> String in
                    let isImage = generatedImageMIME(file) != nil
                    let id = register(file, allowed: &allowed, generatedImage: isImage)
                    if isImage && fileMetadata[id]?["generatedImage"] == nil {
                        attachGeneratedImageURL(file, id: id)
                    }
                    return id
                }
                var seen = Set<String>()
                turnFiles[turn.id] = (discovered + generated).filter { seen.insert($0).inserted }

                // ACP tool image blocks are real previews, not user uploads or
                // generated deliverables. Preserve them in the original timeline.
                for item in turn.items where item.kind == .tool && !DesktopTranscriptSupport.isImageGenerationTool(item) {
                    for block in item.content {
                        let content = block["type"].string == "content" ? block["content"] : block
                        guard let image = registerInlineImage(content,allowed:&allowed), let id = image["id"] as? String else { continue }
                        fileMetadata[id]?["thumbnail"] = image["image"]
                        fileMetadata[id]?["isToolPreview"] = true
                        fileMetadata[id]?["title"] = InterfaceLanguage.text("工具图片")
                        if turnFiles[turn.id]?.contains(id) != true { turnFiles[turn.id,default:[]].append(id) }
                    }
                }
                if let user = turn.user {
                    attachmentFiles[user.id] = user.content.enumerated().compactMap { index, block in
                        let uri = block["uri"].string.isEmpty ? block["resource"]["uri"].string : block["uri"].string
                        if let url = URL(string: uri), let file = LocalArtifact(url: url) {
                            let id = register(file, allowed: &allowed)
                            var result: [String: Any] = ["id": id, "name": file.name, "ext": file.fileExtension, "description": fileMetadata[id]?["description"] ?? file.sizeLabel]
                            if UTType(filenameExtension: file.fileExtension)?.conforms(to: .image) == true { result["image"] = fileMetadata[id]?["thumbnail"] }
                            return result
                        }
                        if let image = registerInlineImage(block,allowed:&allowed) { return image }
                        return ["id": "resource-" + user.id + "-" + String(index), "name": block["name"].string.isEmpty ? "Attached resource" : block["name"].string]
                    }
                }
            }
            if antigravity, workspace.hasPrefix("/") {
                for item in items where item.kind == .tool {
                    guard let tool = item.antigravityTool, ["read", "edit"].contains(tool.kind) else { continue }
                    for location in tool.locations ?? [] where toolLocationIDs[location.path] == nil {
                        if let file = workspaceLinkFile(location.path, root: root) {
                            let id = fileIDs[file.id] ?? UUID().uuidString
                            if allowed.insert(id).inserted {
                                fileIDs[file.id] = id; files[id] = file
                                fileMetadata[id] = ["id": id, "name": file.name, "path": file.url.path, "href": file.url.absoluteString,
                                                    "title": file.presentationTitle, "ext": file.fileExtension, "revision": file.revision,
                                                    "description": file.sizeLabel, "linkOnly": true]
                            }
                            toolLocationIDs[location.path] = id
                        } else if let image = trustedImageArtifact(rawPath: location.path, workspace: workspace) {
                            let id = register(image, allowed: &allowed, generatedImage: true)
                            if fileMetadata[id]?["generatedImage"] == nil { attachGeneratedImageURL(image, id: id) }
                            toolLocationIDs[location.path] = id
                        }
                    }
                }
            }
            files = files.filter { allowed.contains($0.key) }
            fileMetadata = fileMetadata.filter { allowed.contains($0.key) }
            let prefix = root.path + "/"
            for (id, file) in files {
                let path = file.url.resolvingSymlinksInPath().standardizedFileURL.path
                fileMetadata[id]?["relativePath"] = workspace.hasPrefix("/") && path.hasPrefix(prefix)
                    ? String(path.dropFirst(prefix.count)) : nil
            }
        }
        private func workspaceLinkFile(_ path: String, root: URL) -> LocalArtifact? {
            guard !path.isEmpty, !path.utf8.contains(0) else { return nil }
            let url: URL
            if path.hasPrefix("file:") {
                guard let file = URL(string: path), file.isFileURL,
                      file.host == nil || file.host == "" || file.host == "localhost" else { return nil }
                url = file
            } else if path.hasPrefix("/") {
                url = URL(fileURLWithPath: path)
            } else {
                guard URLComponents(string: path)?.scheme == nil else { return nil }
                url = root.appendingPathComponent(path)
            }
            let canonical = url.resolvingSymlinksInPath().standardizedFileURL
            guard canonical.path.hasPrefix(root.path + "/"), !canonical.path.utf8.contains(0),
                  let file = LocalArtifact(url: canonical) else { return nil }
            if file.isText { return file.byteCount <= 2 * 1024 * 1024 ? file : nil }
            guard let type = UTType(filenameExtension: file.fileExtension),
                  type.conforms(to: .image) || type.conforms(to: .pdf) || type.conforms(to: .movie) || type.conforms(to: .audio) else { return nil }
            return file
        }
        private func previewableFile(_ id: String) -> LocalArtifact? {
            guard let file = files[id] else { return nil }
            guard fileMetadata[id]?["linkOnly"] as? Bool == true else { return file }
            guard let workspace = revision?.workspace, workspace.hasPrefix("/") else { return nil }
            let root = URL(fileURLWithPath: workspace).standardizedFileURL.resolvingSymlinksInPath()
            guard let current = workspaceLinkFile(file.url.path, root: root), current.id == file.id else { return nil }
            return current
        }
        private func registerInlineImage(_ block: JSON, allowed: inout Set<String>) -> [String:Any]? {
            guard block["type"].string == "image", let data = Data(base64Encoded:block["data"].string),data.count < 20*1024*1024 else { return nil }
            let digest = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
            let folder = PiRuntime.cacheRoot.appendingPathComponent("ChatAttachments")
            try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let url = folder.appendingPathComponent(digest+".png")
            // Rebuilds for later tool events must reuse existing decoded images.
            if let file = LocalArtifact(url:url),let previousID = fileIDs[file.id],blobs["inline-"+previousID] != nil {
                let id = register(file,allowed:&allowed)
                return ["id":id,"name":InterfaceLanguage.text("图片"),"image":"plaude-chat://blob/inline-"+id]
            }
            guard let image = NSImage(data:data),let png = image.pngData() else { return nil }
            if !FileManager.default.fileExists(atPath:url.path) { try? png.write(to:url,options:.atomic) }
            guard let file = LocalArtifact(url:url) else { return nil }
            let id = register(file,allowed:&allowed),key = "inline-"+id; blobs[key] = png
            return ["id":id,"name":InterfaceLanguage.text("图片"),"image":"plaude-chat://blob/"+key]
        }
        private func register(_ file: LocalArtifact, allowed: inout Set<String>, generatedImage: Bool = false) -> String {
            let id = fileIDs[file.id] ?? UUID().uuidString
            fileIDs[file.id] = id; allowed.insert(id); files[id] = file
            guard fileMetadata[id]?["revision"] as? String != file.revision || fileMetadata[id]?["linkOnly"] as? Bool == true else { return id }
            let application = generatedImage || file.isMarkdown ? nil : NSWorkspace.shared.urlForApplication(toOpen: file.url)
            let appName = file.isMarkdown ? "Plaude" : application?.deletingPathExtension().lastPathComponent ?? "默认应用"
            var value: [String: Any] = ["id": id, "name": file.name, "path": file.url.path, "href": file.url.absoluteString,
                "title": file.presentationTitle, "ext": file.fileExtension, "revision": file.revision,
                "description": file.sizeLabel,
                "displayType": ["html", "htm"].contains(file.fileExtension) ? "Code · HTML" : file.typeName,
                "appName": appName]
            if let application, let icon = NSWorkspace.shared.icon(forFile: application.path).pngData() {
                let key = "app-" + id; blobs[key] = icon; value["appIcon"] = "plaude-chat://blob/" + key
            }
            fileMetadata[id] = value
            thumbnailTasks[id]?.cancel()
            // WebKit decodes the original compressed media once for the paid
            // result. Do not also generate AppKit or Quick Look thumbnails here.
            if generatedImage { thumbnailTasks[id] = nil; return id }
            let capturedSession = session
            thumbnailTasks[id] = Task { @MainActor [weak self] in
                if file.isText, let contents = await FileTextContents.read(file), !Task.isCancelled,
                   let self, capturedSession == self.session, self.files[id]?.revision == file.revision {
                    let description = "\(contents.lineCount) 行"
                    self.fileMetadata[id]?["description"] = description
                    for userID in self.attachmentFiles.keys {
                        self.attachmentFiles[userID] = self.attachmentFiles[userID]?.map { entry in
                            guard entry["id"] as? String == id else { return entry }
                            var next = entry; next["description"] = description; return next
                        }
                    }
                    self.pendingSnapshot?["attachments"] = self.attachmentFiles; self.pendingVersion += 1; self.enqueue()
                }
                let request = QLThumbnailGenerator.Request(fileAt: file.url, size: CGSize(width: 256, height: 192), scale: 2, representationTypes: .thumbnail)
                guard let image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage,
                      !Task.isCancelled, let self, capturedSession == self.session, self.files[id]?.revision == file.revision,
                      let png = image.pngData() else { return }
                let key = "thumb-" + id + "-" + String(file.modifiedAt.timeIntervalSince1970)
                self.blobs[key] = png; let uri = "plaude-chat://blob/" + key
                self.fileMetadata[id]?["thumbnail"] = uri
                for userID in self.attachmentFiles.keys {
                    self.attachmentFiles[userID] = self.attachmentFiles[userID]?.map { entry in
                        guard entry["id"] as? String == id, UTType(filenameExtension: file.fileExtension)?.conforms(to: .image) == true else { return entry }
                        var next = entry; next["image"] = uri; return next
                    }
                }
                self.pendingSnapshot?["files"] = self.turnFiles.mapValues { ids in ids.compactMap { self.fileMetadata[$0] } }
                self.pendingSnapshot?["attachments"] = self.attachmentFiles
                self.pendingVersion += 1
                self.enqueue()
            }
            return id
        }
        private func label(_ item: TranscriptItem) -> String {
            if item.isSkill { return item.isToolPending ? "正在加载技能" : "已使用技能" }
            switch item.toolName {
            case "image_generate", "codex_image_generation", "generate_image": return InterfaceLanguage.text("生成的图片", locale: store.interfaceLocale)
            case "get_intelligent_ui_guide": return "读取交互组件说明"
            case "write_file": return item.isToolPending ? "正在创建文件" : "已创建文件"
            case "patch": return item.isToolPending ? "正在编辑文件" : "已编辑文件"
            case "read_file": return item.isToolPending ? "正在读取文件" : "已读取文件"
            case "todo", "todo_list": return item.isToolPending ? "正在更新任务" : "已更新任务"
            case "terminal", "process": return "Bash"
            case "web_extract", "browser_navigate": return item.isToolPending ? "正在读取网页" : "已读取网页"
            case "web_search": return item.isToolPending ? "正在搜索网页" : "已搜索网页"
            default: return item.friendlyToolName
            }
        }
        private func detail(_ item: TranscriptItem) -> String {
            let parts = item.content.compactMap { block -> String? in
                let content = block["type"].string == "content" ? block["content"] : block
                if content["type"].string == "text" { return content["text"].string }
                if content["type"].string == "diff", item.antigravityTool == nil { return "```diff\n" + content["oldText"].string.split(separator: "\n").map { "-" + $0 }.joined(separator: "\n") + "\n" + content["newText"].string.split(separator: "\n").map { "+" + $0 }.joined(separator: "\n") + "\n```" }
                return nil
            }
            return parts.isEmpty ? "" : parts.joined(separator: "\n\n")
        }
        private func relative(_ date: Date) -> String {
            if Date().timeIntervalSince(date) < 60 { return InterfaceLanguage.text("刚刚",locale:store.interfaceLocale) }
            let formatter = RelativeDateTimeFormatter(); formatter.locale = Locale(identifier:store.interfaceLocale); formatter.unitsStyle = .short
            return formatter.localizedString(for: date, relativeTo: .now)
        }
        private var ownsProjection: Bool {
            session == (requestedConversationID ?? store.sessionID ?? "pending") && revision?.profile == store.profile
        }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !disposed, message.frameInfo.isMainFrame, message.webView === surfaceView,
                  message.webView?.url?.host == "surface", let body = message.body as? [String: Any],
                  let action = body["action"] as? String, let value = body["value"] as? String else { return }
            if action == "ready" { ready = true; publish(); return }
            if action == "rendererError", message.frameInfo.request.url == surfaceURL {
                if botSurface { botRenderFailed(value) }
                else { store.error = "聊天呈现组件加载失败：" + String(value.prefix(1000)) }
                return
            }
            guard body["sessionID"] as? String == session, ownsProjection else { return }
            if action == "dotFindClose" {
                guard message.frameInfo.request.url == surfaceURL, store.mode == .duet, store.page == .conversation,
                      store.dot.findOpen, requestedConversationID == nil, surfaceView?.isHiddenOrHasHiddenAncestor == false else { return }
                store.dot.findOpen = false
                store.composerFocusRevision += 1
                return
            }
            if action == "welcomeSparkTarget" {
                guard !botSurface, sendMotionMode == store.mode, message.frameInfo.request.url == surfaceURL,
                      requestedConversationID == nil || requestedConversationID == store.sessionID,
                      store.page == .conversation, let surfaceView else { return }
                store.conversationSendMotion.target(id: value, body: body, web: surfaceView)
                return
            }
            if botSurface, !["ready", "rendered", "rendererError"].contains(action) {
                guard message.frameInfo.request.url == surfaceURL, store.mode == .bot,
                      surfaceView?.isHiddenOrHasHiddenAncestor == false, surfaceView?.visibleRect.isEmpty == false,
                      body["profile"] as? String == store.profile,
                      body["renderToken"] as? String == contentReadiness.token else { return }
            }
            if action == "rendered", botSurface {
                guard message.frameInfo.request.url == surfaceURL else { return }
                guard pendingSnapshot?["loading"] as? Bool != true || !(pendingSnapshot?["items"] as? [[String: Any]] ?? []).isEmpty else { return }
                contentReadiness.receive(value); return
            }
            let readActions: Set<String> = ["viewportPosition", "copy", "copyText", "copyResponse", "file", "attachment", "fileMenu", "saveFile", "openExternal", "link", "linkPreview", "linkPreviewCancel", "openBotConversation", "openBotPrivateExchange", "openVideoLink", "loadVideoLink"]
            if session != store.sessionID, !readActions.contains(action) {
                guard store.codePaneSessionIDs.contains(session) else { return }
                let profile = store.profile, target = session
                Task { @MainActor [weak self] in
                    guard let self, !disposed else { return }
                    await store.focusCodePane(target)
                    guard !disposed, store.profile == profile, store.sessionID == target, session == target else { return }
                    self.userContentController(userContentController, didReceive: message)
                }
                return
            }
            let items = store.codeConversationSnapshot(session).transcript.items
            switch action {
            case "openVideoLink", "loadVideoLink":
                guard ready, !selectionSurfaceHidden, message.frameInfo.request.url == surfaceURL,
                      let id = body["videoID"] as? String, let owner = body["videoOwner"] as? String,
                      let link = videoCards.link(row: value, id: id, owner: owner),
                      let row = items.first(where: { $0.id == value && $0.kind == .user }),
                      TranscriptVideoCards.contains(link, in: row.text) else { return }
                if action == "openVideoLink" { NSWorkspace.shared.open(link.url) }
                else {
                    let previews = store.videoLinkPreviews
                    Task { await previews.load(link) }
                }
            case "openBotConversation":
                guard store.mode == .bot, store.botCoworkers.contains(where: { $0.sessionID == session }),
                      store.activeCoworkers.contains(where: { $0.id == value }) else { return }
                store.showBotConversationPreview(value)
            case "openBotPrivateExchange":
                guard botSurface, ready, !selectionSurfaceHidden,
                      let displayed = store.botGroupCandidates.first(where: { $0.sessionID == session }),
                      let peerID = body["peerID"] as? String, let eventID = body["eventID"] as? String,
                      let event = items.first(where: { $0.id == eventID }) else { return }
                let roster = store.botGroupCandidates
                let token = contentReadiness.token
                let restoreFocus: () -> Void = { [weak self] in
                    guard let self, !disposed, ownsProjection, token == contentReadiness.token,
                          store.botPrivateExchangeSelection == nil, let view = surfaceView, !view.isHiddenOrHasHiddenAncestor else { return }
                    view.window?.makeFirstResponder(view)
                    view.callAsyncJavaScript("""
                        const row = [...document.querySelectorAll('[data-bot-exchange-event]')].find(el => el.dataset.botExchangeEvent === eventID);
                        row?.querySelector('[data-bot-exchange-open]')?.focus({preventScroll: true});
                        """, arguments: ["eventID": eventID], in: nil, in: .page, completionHandler: nil)
                }
                if let widget = BotCollaborationPresentation.incoming(event, recipient: displayed, roster: roster, links: store.botLinks) {
                    guard widget["deliveryID"].string == value, widget["exchangePeerID"].string == peerID,
                          let source = roster.first(where: { $0.id == peerID }) else { return }
                    store.showBotPrivateExchange(value, peerID: displayed.id, sourceSessionID: source.sessionID,
                                                 viewerID: displayed.id, returnFocus: restoreFocus)
                } else {
                    guard let widget = BotCollaborationPresentation.widget(event, bots: roster, source: displayed.id, links: store.botLinks),
                          widget["exchangeAvailable"] == .bool(true), widget["deliveryID"].string == value,
                          widget["members"].array.contains(where: { $0["id"].string == peerID }) else { return }
                    store.showBotPrivateExchange(value, peerID: peerID, sourceSessionID: session,
                                                 viewerID: displayed.id, returnFocus: restoreFocus)
                }
            case "intelligentUI":
                guard message.webView?.url == surfaceURL,
                      store.sessionID == session,
                      body["surfaceID"] as? String == intelligentSurfaceID,
                      let requestID = body["requestID"] as? String, requestID.count <= 100,
                      let programID = body["programID"] as? String, programID.count == 64,
                      let index = body["blockIndex"] as? Int,
                      let operation = body["operation"] as? String else { return }
                let block = items.first(where: { $0.id == value && $0.kind == .assistant }).flatMap {
                    IntelligentUI.blocks(in: $0.text).first { $0.index == index && $0.closed && $0.programID == programID && $0.program.utf8.count <= IntelligentUI.maximumProgramBytes }
                }
                var success = false
                if let block {
                    let text = body["text"] as? String ?? ""
                    switch operation {
                    case "state", "compose":
                        if let raw = body["state"], JSONSerialization.isValidJSONObject(raw),
                           let data = try? JSONSerialization.data(withJSONObject: raw), data.count <= 64 * 1024,
                           let state = try? JSONDecoder().decode(JSON.self, from: data) {
                            success = operation == "state" ? store.saveIntelligentState(itemID: value, block: block, state: state) : store.composeIntelligentReply(text, state: state)
                        }
                    case "copy": if text.utf8.count <= 128 * 1024 { copy(text); success = true }
                    case "file": if let file = previewableFile(text) { store.previewFile = file; success = true }
                    case "link":
                        if text.utf8.count <= 8192, let url = URL(string: text), ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") { success = NSWorkspace.shared.open(url) }
                    default: break
                    }
                }
                if let view = surfaceView {
                    let result: [String: Any] = ["requestID": requestID, "sessionID": session, "surfaceID": intelligentSurfaceID, "programID": programID, "success": success]
                    let navigation = navigationGeneration
                    Task { guard self.navigationGeneration == navigation else { return }; _ = try? await view.callAsyncJavaScript("window.plaudeIntelligentResult?.(result);", arguments: ["result": result], in: nil, contentWorld: .page) }
                }
            case "openCallTask":
                guard let task=store.callBackgroundTasks.first(where:{ $0.id == value && ($0.parentID == session || $0.sessionID == session) }) else { return }
                store.openCallTaskInMainWindow?(task)
            case "openCallConversation":
                guard let task=store.callBackgroundTasks.first(where:{ $0.id == value && $0.sessionID == session }),!task.parentID.isEmpty else { return }
                Task { await store.revealCompanionConversation(task.parentID) }
            case "viewportPosition":
                if let top = body["top"] as? Double, top.isFinite, top >= 0, let pinned = body["pinned"] as? Bool {
                    store.transcriptPositions[session] = ["top":top,"pinned":pinned]
                    if let id = body["anchorID"] as? String, id.count <= 256, let offset = body["offset"] as? Double, offset.isFinite {
                        store.transcriptPositions[session]?["anchorID"] = id
                        store.transcriptPositions[session]?["offset"] = offset
                    }
                }
            case "selectionAsk", "selectionQuote", "selectionCancel", "selectionContinue":
                if let view = surfaceView { selectionAssistant.handle(body, store: store, webView: view) }
            case "copyText": if value.utf8.count <= 2 * 1024 * 1024 { copy(value) }
            case "copy": if let item = items.first(where: { $0.id == value }) { copy(item.text) }
            case "copyResponse": if let turn = ConversationTurn.group(items).first(where: { $0.id == value }) { copy(turn.answer.filter { $0.kind == .assistant }.map(\.text).joined(separator: "\n\n")) }
            case "edit", "retry":
                guard !store.busy, let item = items.first(where: { $0.id == value && $0.kind == .user }) else { return }
                if action == "edit" { store.editMessage(item) }
                else { store.retryMessage(item) }
            case "cancelEdit": store.cancelMessageEdit(userID: value)
            case "saveEdit":
                guard let text = body["text"] as? String else { return }
                Task { await store.saveMessageEdit(userID: value, text: text) }
            case "file", "attachment", "openExternal", "fileMenu", "saveFile":
                guard let file = files[value] else { return }
                if action == "file" {
                    if let current = previewableFile(value) { store.previewFile = current }
                    return
                }
                guard fileMetadata[value]?["linkOnly"] as? Bool != true else { return }
                if action == "attachment" {
                    let group=attachmentFiles.values.first { $0.contains { $0["id"] as? String == value } } ?? []
                    store.presentAttachment(file,related:group.compactMap { ($0["id"] as? String).flatMap { files[$0] } })
                }
                else if action == "openExternal" {
                    if file.isMarkdown {
                        if let current = previewableFile(value) { store.previewFile = current }
                    } else { NSWorkspace.shared.open(file.url) }
                }
                else if action == "saveFile" { file.saveCopy() }
                else { fileMenu(file, body: body) }
            case "responseMenu":
                guard ConversationTurn.group(items).contains(where: { $0.id == value }) else { return }
                popup([("导出对话…", { [weak self] in self?.store.exportConversation() })], body: body)
            case "trySkill":
                guard let name = body["name"] as? String else { return }
                store.tryPresentedSkill(itemID: value, name: name)
            case "viewSkills":
                guard store.presentedSkills(itemID: value)?["type"].string == "skills" else { return }
                store.page = .customize
            case "link":
                guard let url = URL(string: value), ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") else { return }
                NSWorkspace.shared.open(url)
            case "linkPreview":
                guard let requestID = body["requestID"] as? String, requestID.count <= 100,
                      value.utf8.count <= 8192, LinkPreviewMetadata.webpageURL(value) != nil else { return }
                linkPreviewTask?.cancel(); linkPreviewID = requestID
                let requestedSession = session, loader = linkPreviews
                linkPreviewTask = Task { [weak self] in
                    let data = await loader.load(value) { [weak self] initial in
                        await self?.deliverLinkPreview(initial, url: value, requestID: requestID, session: requestedSession)
                    }
                    await self?.deliverLinkPreview(data, url: value, requestID: requestID, session: requestedSession)
                }
            case "linkPreviewCancel":
                if body["requestID"] as? String == linkPreviewID { linkPreviewTask?.cancel(); linkPreviewID = nil }
            case "answers":
                guard let replies = body["replies"], let data = try? JSONSerialization.data(withJSONObject: replies), let answers = try? JSONDecoder().decode([JSON].self, from: data) else { return }
                store.answerQuestionBatch(itemID: value, replies: answers)
            default: break
            }
        }
        private func deliverLinkPreview(_ data: [String:String], url: String, requestID: String, session: String) async {
            guard !Task.isCancelled, !disposed, self.session == session, linkPreviewID == requestID,
                  let view = surfaceView else { return }
            _ = try? await view.callAsyncJavaScript("window.plaudeLinkPreview?.(preview);", arguments: ["preview":["requestID":requestID, "url":url, "data":data]], in: nil, contentWorld: .page)
        }
        private func copy(_ text: String) {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(text, forType: .string) { store.playInterfaceCue(.copy) }
        }
        private func fileMenu(_ file: LocalArtifact, body: [String: Any]) {
            popup([("打开预览", { [weak self] in self?.store.previewFile = file }),
                   ("使用默认应用打开", { NSWorkspace.shared.open(file.url) }),
                   ("在访达中显示", { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }),
                   ("下载文件…", { file.saveCopy() })], body: body)
        }
        private func popup(_ actions: [(String, () -> Void)], body: [String: Any]) {
            guard let webView = surfaceView, let anchor = menuAnchor(body, in: webView) else { return }
            let menu = NSMenu(); menu.autoenablesItems = false; menu.minimumWidth = 168
            menuTargets = actions.map { MenuTarget($0.1) }
            for (index, entry) in actions.enumerated() {
                let item = NSMenuItem(title: entry.0, action: #selector(MenuTarget.invoke), keyEquivalent: "")
                item.target = menuTargets[index]; menu.addItem(item)
            }
            // A temporary view owns the button's rect. NSMenu then places itself
            // against that control, including screen-edge flipping, instead of
            // the web view's center.
            let holder = NSView(frame: anchor)
            holder.isHidden = true
            webView.addSubview(holder)
            store.nativeMenuDepth += 1
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: holder)
            store.nativeMenuDepth -= 1
            holder.removeFromSuperview()
            menuTargets = []
        }
        /// CSS viewport rect → AppKit frame inside the web view. Missing coordinates
        /// must not fall back to the view center; that is what floated the menu over the reply.
        private func menuAnchor(_ body: [String: Any], in webView: WKWebView) -> NSRect? {
            guard let x = body["x"] as? Double, let y = body["y"] as? Double else { return nil }
            let viewportWidth = body["viewportWidth"] as? Double ?? 0
            let viewportHeight = body["viewportHeight"] as? Double ?? 0
            let scaleX = viewportWidth > 1 ? webView.bounds.width / viewportWidth : 1
            let scaleY = viewportHeight > 1 ? webView.bounds.height / viewportHeight : 1
            let width = max(1, ((body["width"] as? Double) ?? 24) * scaleX)
            let height = max(1, ((body["height"] as? Double) ?? 24) * scaleY)
            let left = x * scaleX
            let top = y * scaleY
            let originY = webView.isFlipped ? top : webView.bounds.height - top - height
            return NSRect(x: left, y: originY, width: width, height: height)
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url == surfaceURL ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            navigationGeneration += 1; intelligentSurfaceID = UUID().uuidString
            if botSurface { contentReadiness.reset() }
            ready = false; sending = false; sentVersion = -1; sentRows = [:]
            requestedProjection = latestProjection
            scheduled?.cancel(); scheduled = nil
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            store.error = "聊天呈现加载失败：" + error.localizedDescription
            if botSurface { botRenderFailed(error.localizedDescription) }
        }
        private func botRenderFailed(_ detail: String) {
            let message = "聊天呈现加载失败：" + String(detail.prefix(1000))
            if let peek = store.botPeekID, store.botCoworkers.first(where: { $0.id == peek })?.sessionID == session { store.botPeekError = message }
            else { store.botError = message }
            contentReadiness.fail()
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { ready = false; sentVersion = -1; sentRows = [:]; webView.reload() }
        private func generatedImageMIME(_ file: LocalArtifact) -> String? {
            ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp", "gif": "image/gif"][file.fileExtension]
        }
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let requested = task.request.url, requested.scheme == "plaude-chat" else { task.didFailWithError(URLError(.unsupportedURL)); return }
            let bytes: Data?, mime: String
            if requested.host == "blob" {
                guard ownsProjection else { task.didFailWithError(URLError(.noPermissionsToReadFile)); return }
                bytes = blobs[String(requested.path.dropFirst())]; mime = "image/png"
            } else if requested.host == "video-cover" {
                guard !disposed, ownsProjection, webView === surfaceView else {
                    task.didFailWithError(URLError(.noPermissionsToReadFile)); return
                }
                bytes = videoCards.cover(requested); mime = "image/jpeg"
            } else if requested.host == "generated-image" {
                let id = String(requested.path.dropFirst())
                guard !disposed, ownsProjection, fileMetadata[id]?["generatedImage"] as? String == requested.absoluteString,
                      let file = files[id], file.url.resolvingSymlinksInPath() == file.url,
                      LocalArtifact(url: file.url)?.revision == file.revision,
                      let format = generatedImageMIME(file),
                      let data = try? Data(contentsOf: file.url, options: .mappedIfSafe), data.count == file.byteCount else {
                    task.didFailWithError(URLError(.noPermissionsToReadFile)); return
                }
                bytes = data; mime = format
            }
            else if let root = requested.host == "surface" ? base : requested.host == "reference" ? reference : nil {
                let url = root.appendingPathComponent(requested.path).standardizedFileURL.resolvingSymlinksInPath()
                let ext = url.pathExtension.lowercased()
                let allowed = requested.host == "surface" ? ["html", "js", "css"] : ["css", "woff2", "woff", "ttf", "png", "svg", "js", "mjs"]
                if requested.host == "reference", ["js", "mjs"].contains(ext),
                   (!referenceModules.contains(url.lastPathComponent) || url.deletingLastPathComponent() != reference.appendingPathComponent("assets/v1").standardizedFileURL.resolvingSymlinksInPath()) {
                    task.didFailWithError(URLError(.noPermissionsToReadFile)); return
                }
                guard url.path.hasPrefix(root.standardizedFileURL.resolvingSymlinksInPath().path + "/"), allowed.contains(ext),
                      let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true, (values.fileSize ?? .max) < 32 * 1024 * 1024 else { task.didFailWithError(URLError(.noPermissionsToReadFile)); return }
                bytes = try? Data(contentsOf: url)
                mime = ["js": "text/javascript", "mjs": "text/javascript", "css": "text/css", "html": "text/html", "woff2": "font/woff2", "woff": "font/woff", "ttf": "font/ttf", "svg": "image/svg+xml", "png": "image/png"][ext] ?? "application/octet-stream"
            } else { task.didFailWithError(URLError(.unsupportedURL)); return }
            guard let bytes else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
            var headers = ["Content-Type": mime, "Access-Control-Allow-Origin": "*"]
            if requested.host == "generated-image" || requested.host == "video-cover" { headers["Cache-Control"] = "no-store" }
            let response = HTTPURLResponse(url: requested, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
            task.didReceive(response); task.didReceive(bytes); task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }
}
@MainActor private final class MenuTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func invoke() { action() }
}
private extension NSImage {
    func pngData() -> Data? { guard let tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiffRepresentation) else { return nil }; return bitmap.representation(using: .png, properties: [:]) }
}

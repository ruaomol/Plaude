import PiriAssistant
import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers
import Combine
import PiKit

enum WorkspaceMode: String, CaseIterable, Codable {
    case chat = "Chat", code = "Code", bot = "Bot", duet = "Duet"

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        let raw = try value.decode(String.self)
        guard let mode = WorkspaceMode(rawValue: raw == "Dot" ? "Duet" : raw) else {
            throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unknown workspace")
        }
        self = mode
    }
}
enum CodeProvider: String, Codable, CaseIterable { case pi, codex, antigravity }
enum SidebarPage { case conversation, sessions, projects, artifacts, scheduled, customize, botHome, botTeam, botTasks }
enum SessionListFilter: String, CaseIterable { case all = "全部", unread = "未读", pinned = "已置顶" }
struct SessionSummary: Identifiable {
    var id: String
    var title: String
    var cwd: String
    var updatedAt: String
}
struct ModelChoice: Identifiable {
    var id: String
    var name: String
    var description: String = ""
    var supportsImages: Bool? = nil
    var displayName: String {
        // Pi renders inventory names as "provider · model". Only its
        // Provider field is the prefix; model notes/current are menu details.
        let provider = description.components(separatedBy: " • ")
            .first(where: { $0.hasPrefix("Provider: ") })
            .map { String($0.dropFirst("Provider: ".count)) } ?? ""
        let prefix = provider + " · "
        return !provider.isEmpty && name.hasPrefix(prefix) ? String(name.dropFirst(prefix.count)) : name
    }
    var detail: String {
        description.components(separatedBy: " • ").filter { $0 != "current" }.joined(separator: " · ")
            .replacingOccurrences(of: "Provider: ", with: "")
    }
}
extension ModelChoice {
    init(_ value: JSON) {
        self.init(id: value["modelId"].string, name: value["name"].string, description: value["description"].string)
        if case .bool(let supported) = value["supportsImages"] { supportsImages = supported }
    }
}
struct AntigravityApprovalOwner {
    let key: AntigravityACPKey
    let generation: UUID
}
struct PermissionRequest: Identifiable {
    let id = UUID()
    var rpcID: JSON
    var params: JSON
    var antigravityOwner: AntigravityApprovalOwner? = nil
}
enum CompanionHistoryOrigin: String, Codable {
    case text, voice
}

struct SessionMetadata: Codable {
    var mode: WorkspaceMode
    var cwd: String
    var dot: DotThread?
    var title: String?
    var backendTitle: String?
    var titleSource: String?
    var createdAt: Double?
    var updatedAt: String?
    var messageCount: Int?
    var totalTokens: Int?
    var inputTokens: Int?
    var outputTokens: Int?
    var usageSamples: [CodeUsageSample]?
    var usageCumulative: TokenUsage?
    var usageSampleVersion: Int?
    var originCwd: String?
    var additionalFolders: [String]?
    var model: String?
    var activity: [String: Int]?
    var hours: [String: Int]?
    var pinned: Bool?
    var unread: Bool?
    var archived: Bool?
    var group: String?
    var messageTimes: [Double]?
    var userTimes: [Double]?
    var responseTimes: [Double?]?
    var planning: Bool?
    var contextReport: JSON?
    var contextReportModelID: String?
    var realtimeCall: Bool?
    var botVoiceLifetime: String?
    var callTasksVersion: Int?
    var companionLifetime: String?
    var companionHistoryOrigin: CompanionHistoryOrigin?
    var callCharacter: CompanionCallCharacter?
    var intelligentUI: [String: IntelligentUIRecord]?
    // Execution remains Code; history belongs to the little-C conversation.
    var callParentID: String?
    var workParentID: String?
    var botID: String?
    var botRoomID: String?
    var outputStyle: String?
    var codeProvider: CodeProvider?
    var providerSessionID: String?
    var isUnsubmittedDuetSession: Bool {
        mode == .duet && dot != nil && dot?.task == nil && (messageCount ?? 0) == 0 &&
        updatedAt == nil && title == nil && backendTitle == nil && totalTokens == nil &&
        userTimes?.isEmpty != false && messageTimes?.isEmpty != false && responseTimes?.isEmpty != false
    }
    var isCompanionHistory: Bool { companionHistoryOrigin != nil || realtimeCall == true }
    var isVoiceCallHistory: Bool { companionHistoryOrigin.map { $0 == .voice } ?? (realtimeCall == true) }
    var historyMode:WorkspaceMode { isCompanionHistory || callParentID?.isEmpty == false ? .chat:mode }
}
struct Attachment: Identifiable, Codable {
    var id: String { url.path }
    var url: URL
    var block: JSON
}

@MainActor
final class AppStore: ObservableObject {
    @Published var assistant: PlaudeAssistant?

    func bindCuet(_ assistant: PlaudeAssistant, openMain: @escaping () -> Void) {
        self.assistant = assistant
        client.cuet = assistant
        client.isDuetChannel = { [weak self] in self?.isInteractiveDuetPermissionSession($0) == true }
        client.savedDuetApprovalMode = { [weak self] id in
            guard let self, self.isInteractiveDuetPermissionSession(id),
                  let raw = self.defaults.string(forKey: self.duetApprovalKey(id)) else { return nil }
            return ApprovalMode(rawValue: raw)
        }
        client.isCuetDuetJob = { [weak self] id in
            guard let self, let thread = self.metadata[id]?.dot, thread.profile == self.profile else { return false }
            return thread.cuetJobID != nil || self.potsJobs.contains { $0.fromCuet && $0.session == id && $0.target == thread.channelID }
        }
        assistant.amendDuetTask = { [weak self, weak assistant] id, request, resume, origin in
            guard let self, let assistant, self.assistant === assistant, let owner = origin.profile else { return false }
            return await self.amendCuetJob(id: id, channel: origin.channel, owner: owner, request: request, resume: resume)
        }
        assistant.openHostPreferences = { [weak self] in self?.openSettings("cuet") }
        assistant.scope = { [weak self] in
            guard let self else { return CuetOrigin(channel: "main") }
            return CuetOrigin(channel: self.mode == .duet ? self.dotChannel.id : DotChannel.main.id, profile: self.profile)
        }
        assistant.origin = { [weak self] requested in
            guard let self else { return CuetOrigin(channel: "main") }
            let channel = requested ?? (self.mode == .duet ? self.dotChannel.id : DotChannel.main.id)
            // Only the conversation in view is available as context. Looking up
            // a project must not pull a sibling conversation into a new turn.
            let native = self.mode == .duet && self.dotThread?.task == nil && self.dotChannel.id == channel
                ? self.transcript.items : []
            return CuetOrigin(channel: channel, turns: native.filter { $0.kind == .user }.count,
                history: self.assistant?.contextHistory(native, channel: channel) ?? native, profile: self.profile)
        }
        assistant.didChange = { [weak self] in self?.objectWillChange.send() }
        assistant.nativeBackgroundTaskResult = { [weak self, weak assistant] owner, task, channel, completed, date in
            guard let self, let assistant, self.assistant === assistant, self.profile == owner else { return }
            self.postNativeTaskNotice(.init(target: .cuet, owner: owner, jobID: task, channel: channel, run: 0),
                                      kind: completed ? .completed : .failed, date: date)
        }
        assistant.reveal = { [weak self] id in
            guard let self, !self.shuttingDown, !self.hasBlockingDialog,
                  let channel = self.dot.channels.first(where: { $0.id == id && !$0.archived }) else { return false }
            let alreadyInChannel = self.mode == .duet && self.dotChannel.id == id && self.dotThread?.task == nil
            // Opening a Cuet result must not take a different native call off its channel.
            guard alreadyInChannel || (!self.companionInCall && !self.hasActiveMobileCall &&
                                        self.conversationVoice == nil && self.botVoice?.active != true) else { return false }
            openMain()
            if self.mode != .duet || self.dotChannel.id != channel.id || self.dotThread?.task != nil {
                guard self.canCreateConversation, !self.isConnecting else { return false }
                self.newConversation(.duet, dotTarget: .init(profile: self.profile, channelID: channel.id))
            }
            guard self.mode == .duet else { return false }
            self.page = .conversation
            self.dot.findOpen = false
            self.closeDotCallHistory()
            self.composerFocusRevision &+= 1
            return true
        }
        assistant.revealCallHistory = { [weak self, weak assistant] channel, record in
            guard let self, let assistant, self.assistant === assistant else { return false }
            return self.showDotCallHistory(channelID: channel, focusID: record)
        }
        assistant.revealTask = { [weak self, weak assistant] id, taskID in
            guard let self, let assistant, assistant.reveal?(id) == true else { return false }
            self.showDotPanel(.tasks)
            self.dot.requestedTaskID = taskID.flatMap { key in
                let job = self.potsJobs.first { $0.id == key && $0.kind == "dot" && $0.target == id }
                return self.dotTasks.first { row in
                    row.channel.id == id && (row.id == job?.session || row.cuet?.sourceID == key)
                }?.id
            }
            return true
        }
        assistant.accessDuetArtifact = { [weak self, weak assistant] artifact, preview, channel, job, run in
            guard let self, let assistant, self.assistant === assistant else { return .unavailable }
            return self.accessCuetArtifact(artifact, preview: preview, channel: channel, jobID: job, run: run)
        }
        assistant.schedule = { [weak self, weak assistant] plan, origin in
            guard let self, let assistant, self.assistant === assistant, let owner = origin.profile,
                  self.profile == owner, !Task.isCancelled, !self.dot.admitting,
                  self.dot.channels.contains(where: { $0.id == origin.channel && !$0.archived }) else { return false }
            self.dot.admitting = true
            defer { if self.profile == owner { self.dot.admitting = false } }
            return await self.schedulePots(kind: "dot", target: origin.channel, owner: owner, text: plan.request,
                                           at: plan.at, daily: true, weekdays: plan.weekdays, fromCuet: true)
        }
        assistant.duetAction = { [weak self, weak assistant] action, origin in
            guard let self, let assistant, !Task.isCancelled, self.assistant === assistant,
                  let owner = origin.profile, self.profile == owner else { return false }
            switch action {
            case .open: return assistant.reveal?(origin.channel) == true
            case .chat(let message):
                guard assistant.reveal?(origin.channel) == true, !Task.isCancelled, self.mode == .duet, self.dotChannel.id == origin.channel,
                      self.dotThread?.task == nil, self.conversationVoice == nil,
                      self.isConnected, !self.busy, !self.isSubmitting, !self.hasBlockingDialog else { return false }
                let input = message.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !input.isEmpty, input.count <= 8192 else { return false }
                let existing = Set(self.transcript.items.map(\.id))
                // Queued input enters the canonical Pi lane without taking the editor's draft or files.
                await self.send(queued: QueuedPrompt(text: input, files: []))
                return self.profile == owner && self.mode == .duet && self.dotChannel.id == origin.channel &&
                    self.lastStopReason == "end_turn" && self.transcript.items.contains {
                        $0.kind == .user && $0.text == input && !existing.contains($0.id)
                    }
            case .task(let request, let taskID):
                // Durable one-shot admission, not a foreground navigation or turn.
                return await self.schedulePots(kind: "dot", target: origin.channel, owner: owner,
                                               text: request, fromCuet: true, jobID: taskID)
            }
        }
        assistant.cancelDuetTask = { [weak self, weak assistant] id, origin in
            guard let self, let assistant, self.assistant === assistant, !Task.isCancelled,
                  origin.profile == self.profile, let runtime = self.pots, runtime.owner == self.profile,
                  let job = self.potsJobs.first(where: {
                    $0.id == id && $0.kind == "dot" && $0.target == origin.channel && $0.fromCuet &&
                        ($0.active || $0.status == "scheduled")
                  }) else { return false }
            return await self.managePots(job, cancel: true)
        }
    }

    // The Pi catalog's currentModelId belongs to its current session or
    // startup defaults. It is not a record of our user's last picker choice.
    private func rememberedPiModel(for lane: WorkspaceMode, owner: String) -> String? {
        guard !PlaudeEdition.isPublic, lane != .bot else { return nil }
        let key = "preferredPiModel." + lane.rawValue + "." + owner
        return defaults.string(forKey: key) ?? (lane == .chat ? defaults.string(forKey: "botPendingChatModel." + owner) : nil)
    }

    private func rememberPiModel(_ confirmed: String, in lane: WorkspaceMode, owner: String) {
        guard !PlaudeEdition.isPublic, lane != .bot, profile == owner,
              !confirmed.isEmpty else { return }
        defaults.set(confirmed, forKey: "preferredPiModel." + lane.rawValue + "." + owner)
    }

    func configureAssistant() {
        let choices = companionPickerModels.isEmpty ? models : companionPickerModels
        let defaultID = configuredProvider.isEmpty || configuredModel.isEmpty ? "" : configuredProvider + ":" + configuredModel
        let chatID: String
        if PlaudeEdition.isPublic {
            chatID = publicChatModelID
        } else {
            chatID = rememberedPiModel(for: .chat, owner: profile)
                ?? (mode == .chat && choices.contains { $0.id == currentModelID } ? currentModelID : defaultID)
        }
        assistant?.configure(profile: profile, executable: executable, workspace: workspace,
            model: chatID, voiceModel: companionConfiguration["callModel"].string,
            models: choices.map { ($0.id, $0.displayName, $0.supportsImages) })
    }

    func summonAssistant() {
        guard canSummonAssistant else { return }
        assistant?.summon(typing: isDictating)
    }

    let conversationSendMotion = ConversationSendMotion()
    var hasActiveMobileCall: Bool { false }
    func savedCallOutfit(for role: CompanionCallCharacter) -> ClawdCallOutfit {
        let wardrobe = defaults.dictionary(forKey: "clawdCallWardrobe") as? [String: String] ?? [:]
        return wardrobe[role.rawValue].flatMap(ClawdCallOutfit.init(rawValue:)) ?? .casual
    }
    func setSavedCallOutfit(_ outfit: ClawdCallOutfit, for role: CompanionCallCharacter) {
        var wardrobe = defaults.dictionary(forKey: "clawdCallWardrobe") as? [String: String] ?? [:]
        guard wardrobe[role.rawValue] != outfit.rawValue else { return }
        wardrobe[role.rawValue] = outfit.rawValue
        defaults.set(wardrobe, forKey: "clawdCallWardrobe")
    }
    @Published private(set) var interfaceLocale = InterfaceLanguage.current
    func setInterfaceLocale(_ value: String) {
        guard InterfaceLanguage.supported.contains(value), value != interfaceLocale else { return }
        defaults.set(value,forKey:"interfaceLocale"); interfaceLocale = value
        defaults.set([value == "zh-CN" ? "zh-Hans":value],forKey:"AppleLanguages")
        homeGreeting = HomeCopy.greeting(code: mode == .code, locale: value, excluding: homeGreeting)
        homePrompt = HomeCopy.prompt(code: mode == .code, locale: value, excluding: homePrompt)
        codexHomeGreeting = HomeCopy.providerGreeting(for: .codex, locale: value, excluding: codexHomeGreeting)
        codexHomePrompt = HomeCopy.providerPrompt(for: .codex, locale: value, excluding: codexHomePrompt)
        antigravityHomeGreeting = HomeCopy.providerGreeting(for: .antigravity, locale: value, excluding: antigravityHomeGreeting)
        antigravityHomePrompt = HomeCopy.providerPrompt(for: .antigravity, locale: value, excluding: antigravityHomePrompt)
        refreshBotHomeGreeting()
        homeSuggestion = nil; draftPreview = nil
    }
    var homeCopy: HomeCopy.Catalog { HomeCopy.catalog(for: interfaceLocale) }
    @Published var dot = DotState()
    @Published var potsJobs: [PotsJob] = []
    @Published private(set) var workspaceCompletions: [WorkspaceCompletion] = []
    @Published var potsError: String?
    @Published var potsDismissed: Set<String> = []
    private var pots: PotsRuntime?
    private var potsOffers: Set<String> = []
    private var potsCuetTurns = Set<String>()
    private var potsCuetCancellation = Set<String>()
    private var potsTurns: [String: String] = [:]
    @Published var mode: WorkspaceMode = .chat {
        willSet {
            if newValue != mode {
                conversationVoice?.end()
                resetArtifactPreview(); botInspectorVisible = false; dismissBotPrivateExchange(); dismissMobileRemote(restoreFocus: false)
                playInterfaceCue(.modeSwitch)
            }
        }
        didSet {
            ClawdProviderSkinState.shared.sync(mode: mode, provider: codeProvider)
        }
    }
    @Published var showContextUsage = false
    @Published var settingsDestination = "general"
    @Published var customizationDestination = "Skills"
    @Published private(set) var settingsPresentationRevision = 0
    func openSettings(_ destination: String = "general") {
        dismissMobileRemote(restoreFocus: false)
        showAccountMenu = false
        settingsDestination = destination == "developer" ? "system":destination
        settingsPresentationRevision += 1
        showSettings = true
    }
    func openAccountSheet(_ name: String) {
        dismissMobileRemote(restoreFocus: false)
        showAccountMenu = false
        accountSheet = name
    }
    func openPiAbout() { NSWorkspace.shared.open(URL(string: "https://pi.dev/")!) }
    @Published var page: SidebarPage = .conversation {
        didSet {
            if page != .conversation, page != oldValue { conversationVoice?.end(); botInspectorVisible = false }
            if page != oldValue { retireArtifactPreviewPresentation(); dismissBotPrivateExchange() }
            if page == .artifacts && page != oldValue {
                artifactGalleryContext = captureArtifactGallery(); creativeRequest = nil
                reconcileArtifactLibrary()
            } else if page != .artifacts && oldValue == .artifacts { artifactGalleryContext = nil }
            if page != oldValue { cancelSkillTrial(); cancelCustomizationIntegration() }
            if !movingInHistory && page != oldValue {
                pageHistory = Array(pageHistory.prefix(pageHistoryIndex + 1)) + [page]
                pageHistoryIndex = pageHistory.count - 1
            }
        }
    }
    private var pageHistory: [SidebarPage] = [.conversation]
    private var pageHistoryIndex = 0
    private var movingInHistory = false
    var canGoBack: Bool { pageHistoryIndex > 0 }
    var canGoForward: Bool { pageHistoryIndex + 1 < pageHistory.count }
    func navigateHistory(_ offset: Int) {
        let next = pageHistoryIndex + offset
        guard pageHistory.indices.contains(next) else { return }
        movingInHistory = true; pageHistoryIndex = next; page = pageHistory[next]; movingInHistory = false
    }
    @Published var sessions: [SessionSummary] = []
    @Published private(set) var isLoadingSessionCatalog = false
    @Published private(set) var sessionCatalogError: String?
    @Published var sessionID: String? {
        willSet {
            if newValue != sessionID {
                if let call = conversationVoice, call.session != newValue { call.end() }
                if let lifetime = composerDesktopLifetime {
                    composerDesktopLifetime = nil
                    client.releaseDesktopLifetime(lifetime)
                }
                botInspectorVisible = false; dismissBotPrivateExchange()
            }
        }
    }
    @Published var editingUserID: String?
    private(set) var editingMessageText = ""
    @Published var composerFocusRevision = 0
    @Published var sessionTitle = "New chat"
    @Published var transcript = Transcript()
    struct QueuedPrompt: Identifiable {
        let id = UUID()
        let text: String
        let files: [Attachment]
        var fromCompanion = false
        var artifactDraftInsertion: ArtifactDraftInsertion?
        var quotes: [SelectionQuote] = []
    }
    @Published var queuedPrompts: [QueuedPrompt] = []
    @Published var codeUseWorktree = false
    @Published var codeAdditionalFolders: [String] = []
    let codeShells = CodeShellPool()
    @Published private(set) var codeOriginWorkspace: String?
    @Published private(set) var lastTurnUsage: TokenUsage?
    private var interruptForQueuedPrompt = false
    private var drainingQueue = false
    private var continueQueueAfterTurn = false
    var artifactDraftInsertion: ArtifactDraftInsertion?
    let videoLinkPreviews = VideoLinkPreviewStore()
    @Published var draft = "" { didSet { artifactDraftInsertion = artifactDraftInsertion?.followingEdit(from: oldValue, to: draft) } }
    @Published var quoteDrafts = SelectionQuoteDrafts()
    private(set) var pendingComposerRevision = UUID().uuidString
    @Published var homeGreeting = ""
    @Published var homePrompt = ""
    @Published var homeSuggestion: HomeSuggestionSelection?
    @Published var draftPreview: String?
    @Published var attachments: [Attachment] = []
    @Published var isConnecting = false
    @Published private(set) var startupStage = AppStartupStage.preparing
    var isStarting: Bool { startupStage != .ready }
    @Published var isConnected = false {
        didSet {
            if !oldValue && isConnected && startupTask != nil { restorePots() }
            if oldValue && !isConnected {
                conversationVoice?.end()
                dismissBotPrivateExchange()
            }
        }
    }
    @Published var sessionDeletion: [SessionSummary] = []
    @Published var sessionDeletionPending = false
    @Published var confirmation:AppConfirmationRequest?
    @Published var confirmationPending=false
    @Published var confirmationError:String?
    @Published var isLoading = false
    @Published var isRunning = false { didSet { updateCodeAwake() } }
    @Published var isSubmitting = false
    @Published var isCancelling = false
    @Published var lastStopReason = ""
    @Published var models: [ModelChoice] = []
    @Published var currentModelID = ""
    @Published private(set) var antigravitySessions: [SessionSummary] = []
    @Published private(set) var antigravityModels: [ModelChoice] = []
    @Published private(set) var antigravityThoughtLevels: [String] = ReasoningState.levels
    @Published private var antigravityPermissionRevision = 0
    @Published private var antigravityAutoProjects: [String: Bool] = [:]
    @Published private(set) var antigravityCatalogLoading = false
    @Published private(set) var antigravityHomeGreeting = ""
    @Published private(set) var antigravityHomePrompt = ""
    @Published private(set) var codexHomeGreeting = ""
    @Published private(set) var codexHomePrompt = ""
    @Published private(set) var codexModels: [ModelChoice] = []
    @Published var approval: ApprovalState?
    @Published var approvalError: String?
    @Published var showApprovalPicker = false
    @Published private(set) var planning = false
    @Published var desktopState: JSON = .null
    @Published var toolPresentations: [String: JSON] = [:]
    private var toolPresentationRequests: [String: UUID] = [:]
    @Published var permissions: [PermissionRequest] = []
    struct PendingQuestion: Identifiable {
        let request: UserQuestionRequest
        let itemID: String
        var antigravityOwner: AntigravityApprovalOwner? = nil
        var id: String { request.id }
    }
    @Published var questions: [PendingQuestion] = []
    @Published var questionAnswers: [String: [String: String]] = [:]
    // A confirmed multi-question form may precede Pi' sequential ACP
    // requests. Queue only explicit submitted answers, scoped to this session
    // and actual clarify call; never infer answers or reuse another turn's form.
    private var submittedQuestionBatches: [String: [String: JSON]] = [:]
    private var questionFormDrafts: [String:JSON] = [:]
    @Published var error: String?
    @Published var status = "Connecting to Pi…"
    @Published var executable: String
    @Published var profile: String { willSet { if newValue != profile { conversationVoice?.end(); closePots(); resetDot(profile: newValue); cancelAntigravityContinuation(); dismissMobileRemote(restoreFocus: false); artifactDraftInsertion = nil; imagePromptEdits = [:]; botVoice?.end(); resetArtifactPreview(); botRoomPreviewStates = [:]; botRailPreviewCache = [:]; botRailPreviewRequests = [:]; creativeRequest = nil; creativeRequests = []; cancelSkillTrial(); cancelCustomizationIntegration(); dismissBotPrivateExchange() } } }
    let profiles: [String]
    let codex: CodexWorkspace
    private let antigravity: AntigravityACPManager
    @Published private(set) var antigravityImageRevision = 0
    private var antigravityContinuationTasks: [String: Task<Void, Never>] = [:]
    private var antigravityBackgroundSessions = Set<String>()
    private var codexObservation: AnyCancellable?
    private var codexProjectionTask: Task<Void, Never>?
    @Published var codeProvider: CodeProvider = .pi {
        didSet {
            ClawdProviderSkinState.shared.sync(mode: mode, provider: codeProvider)
        }
    }
    @Published var codexModelID = ""
    @Published var codexEffort = "medium"
    @Published var codexApprovalPolicy = "never" {
        didSet { if codexApprovalPolicy != "on-request" { codexApprovalsReviewer = .user } }
    }
    @Published private(set) var codexApprovalsReviewer: CodexApprovalsReviewer = .user
    @Published var codexModelEfforts: [String: [String]] = [:]
    @Published private(set) var codexCatalogLoading = false
    var activeCodexSubagents: [CodexSubagent] {
        guard codexMode, let id = sessionID, let threadID = codexThreadID(id) else { return [] }
        return codex.states[threadID]?.subagents ?? []
    }
    func codexApprovalRequests(for session: String) -> [JSON] {
        guard mode == .code, let threadID = codexThreadID(session) else { return [] }
        return codex.approvalRequests(for: threadID)
    }

    func respondToCodexApproval(session: String, requestID: String, optionID: String) async throws {
        guard mode == .code, sessionID == session, let threadID = codexThreadID(session) else {
            throw RPCError("The Codex conversation has changed.")
        }
        let owner = profile
        try await codex.decide(threadID, token: requestID, decision: optionID) { [weak self] in
            guard let self, self.profile == owner, self.mode == .code, self.sessionID == session else {
                throw RPCError("The Codex conversation has changed.")
            }
        }
    }
    func refreshCodexSubagentLabels() async {
        guard codexMode, let id = sessionID, let threadID = codexThreadID(id) else { return }
        try? await codex.loadSubagentLabels(for: threadID)
    }
    func loadCodexSubagentDetail(_ subagentID: String) async throws -> CodexThreadViewState {
        guard codexMode, let id = sessionID, let threadID = codexThreadID(id),
              let parent = codex.states[threadID] else {
            throw RPCError("当前未打开 Codex 会话。")
        }
        let owner = profile
        return try await codex.loadSubagent(subagentID, of: parent) { [weak self] in
            guard let self, self.profile == owner, self.codexMode, self.sessionID == id else {
                throw RPCError("会话已切换。")
            }
        }
    }
    func stopCodexSubagent(_ subagentID: String, turnID: String) async throws {
        guard codexMode, let id = sessionID, let threadID = codexThreadID(id),
              let parent = codex.states[threadID] else {
            throw RPCError("当前未打开 Codex 会话。")
        }
        let owner = profile
        try await codex.stopSubagent(subagentID, of: parent, turn: turnID) { [weak self] in
            guard let self, self.profile == owner, self.codexMode, self.sessionID == id else {
                throw RPCError("会话已切换。")
            }
        }
    }
    func codexEffortLevels(for modelID: String? = nil) -> [String] {
        let selected = modelID ?? codexModelID
        let values = codexModelEfforts[selected] ?? []
        return values.isEmpty ? ["low", "medium", "high", "xhigh", "max", "ultra"] : values
    }
    var codexEffortLevels: [String] { codexEffortLevels(for: nil) }
    @Published private var piThoughtLevels: [String] = []
    var reasoningLevels: [String] { codexMode ? codexEffortLevels : antigravityMode ? antigravityThoughtLevels : piThoughtLevels }
    private var codexTurnIDs: [String: String] = [:]
    private var codexAttachmentContent: [String: [String: [JSON]]] = [:]
    @Published private var codexProjectSelection: (profile: String, path: String)?
    var codexProject: String {
        if let selection = codexProjectSelection, selection.profile == profile, PiRuntime.isExistingDirectory(selection.path) {
            return selection.path
        }
        if let saved = defaults.string(forKey: "codex.project." + profile), PiRuntime.isUserProject(saved) { return saved }
        return workspace
    }

    func selectCodexProject(_ path: String) {
        let canonical = SessionProjectPath.canonical(path)
        guard PiRuntime.isUserProject(canonical) else { return }
        codexProjectSelection = (profile, canonical)
        defaults.set(canonical, forKey: "codex.project." + profile)
        recentWorkspaces.removeAll { SessionProjectPath.canonical($0) == canonical }
        recentWorkspaces.insert(canonical, at: 0)
        defaults.set(recentWorkspaces, forKey: "recentWorkspaces")
    }

    func chooseCodexProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: codexProject, isDirectory: true)
        panel.prompt = "Use folder"
        if panel.runModal() == .OK, let url = panel.url { selectCodexProject(url.path) }
    }
    @Published var workspace: String
    @Published var recentWorkspaces: [String]
    @Published var showSettings = false
    @Published private(set) var showMobileRemote = false
    private var mobileRemoteReturnFocus: (() -> Void)?
    @Published var showAccountMenu = false
    @Published var accountSheet: String?
    private var intentionalDisconnect = false
    @Published var modelConfigurationTarget = "chat"
    @Published var startWithEndpointEditor = false

    func configureCuetPi(model: String) {
        let settings = PiriSettings.shared
        guard model.isEmpty || companionModelChoices(nil).contains(where: { $0.id == model }) else { return }
        guard settings.piModel != model || settings.backend != .pi else { return }
        settings.piModel = model
        settings.backend = .pi
        assistant?.updateModel()
    }

    @Published var showModelCLI = false
    @Published var showPublicSetupGuide = false
    @Published var showModelPicker = false
    @Published var showEffortPicker = false
    @Published var modelCatalogError: String?
    @Published var reasoning: ReasoningState?
    @Published var reasoningError: String?
    struct CLIRequest: Identifiable { let id = UUID(); let title: String; let arguments: [String] }
    @Published var cliRequest: CLIRequest?
    @Published var skillsRevision = 0
    @Published var skillTrialID: String?
    @Published var skillTrialError: String?
    @Published var skillTrialFailedID: String?
    var skillTrialRequest: UUID?
    var skillTrialWorkers = Set<String>()
    @Published var isDictating = false
    @Published var companionInCall = false
    @Published var botVoice: BotVoiceController?
    @Published var conversationVoice: ConversationVoiceController?
    var codeCallDeck: ConversationVoiceController? {
        guard mode == .code, conversationVoice?.mode == .code else { return nil }
        return conversationVoice
    }
    func codeCallHistory(_ call: ConversationVoiceController) -> [BotCallRecord] {
        guard call.current, call === codeCallDeck, let session = call.session else { return [] }
        return botCalls.ended(owner: call.owner, target: .workspace(mode: .code, session: session))
    }
    var makeConversationVoice: (AppStore) -> ConversationVoiceController = { ConversationVoiceController(store: $0) }
    @Published private(set) var botCallRevision: UInt64 = 0
    private lazy var botCalls = BotCallArchive(defaults: defaults)
    private var botVoiceBoundRevisions: [String: String] = [:]
    private var botVoiceWorkLeases: [String: BotVoiceWorkLease] = [:]
    private var botVoiceDispatchedTurns: [String: String] = [:]
    @Published private(set) var botRailPreviewRevision: UInt64 = 0
    private var botRailPreviewCache: [String: BotRailPreviewCacheEntry] = [:]
    private var botRailPreviewRequests: [String: BotRailPreviewTarget] = [:]

    @Published var companionInput = ClawdCompanionInput()
    @Published var companionScreenAnnotation: ClawdScreenAnnotationSession?
    @Published var companionInputError: String?
    @Published var companionTranslations: [ClawdTranslation] = []
    @Published var companionConfiguration: JSON = .null
    @Published private(set) var companionPickerModels: [ModelChoice] = []
    @Published private(set) var cuetModelCatalogLoading = false
    @Published private(set) var cuetModelCatalogError: String?
    var cuetPiModelChoices: [ModelChoice] { companionPickerModels }
    private var cuetModelCatalogRequest = UUID()
    private var cuetModelCatalogExecutable = ""
    @Published var companionHistoryState: JSON = .null
    @Published var companionSettingsError: String?
    @Published var companionSettingsBusy = false
    @Published var companionChoosingWorkspace = false
    let companionControlToken = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    var companionMaintenanceAt = Date.distantPast
    private var companionInputDrafts: [String: ClawdCompanionInput] = [:]
    private var companionInputOwner = ClawdConversation.newChatID
    let companionTranslationRequest = ClawdTranslationRequest()
    private let cuetTranslation = ClawdTranslationRequest()
    var companionLifetimes: [String: String] = [:]
    let callScreenShare=ClawdScreenShare()
    private var screenShareSession:String?
    @Published var callBackgroundTasks:[ClawdBackgroundTask]=[]
    @Published var callTaskControlErrors:[String:String]=[:]
    var callTaskObservationGeneration=0
    var callTaskControlIDs:[String:String]=[:]
    var callTaskRetryInputs:[String:QueuedPrompt]=[:]
    @Published var callTaskOpeningID:String?
    @Published var callTaskOpenError:JSON = .null
    var openCallTaskInMainWindow:((ClawdBackgroundTask)->Void)?
    @Published var configuredModel = ""
    @Published var configuredProvider = ""
    private var botChatModelSync: (id: UUID, task: Task<String?, Never>)?
    private var botChatModelSeed: (owner: String, epoch: UUID)?
    @Published var showSearch = false
    @Published var nativeMenuDepth = 0
    @Published var sidebarSettingsRevision = 0
    @Published var referenceMenu: ReferenceMenuRequest?
    @Published var sidebarCommand: [String: String] = [:]
    let scheduledTasks = ScheduledTaskStore()
    let skillLibrary = SkillLibraryState()
    @Published var showInspector = false
    @Published var showChatActivity = false
    @Published var showCodeEnvironment = false
    @Published var showCodeSubagents = false
    @Published var codeExpandedPane: String?
    @Published var showCodeChanges = false
    @Published var showCodeTerminal = false
    @Published var keepCodeAwake = false { didSet { updateCodeAwake() } }
    private var codeAwakeActivity: NSObjectProtocol?
    private func updateCodeAwake() {
        if keepCodeAwake && isRunning && mode == .code {
            if codeAwakeActivity == nil { codeAwakeActivity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Plaude Code session is running") }
        } else if let token = codeAwakeActivity { ProcessInfo.processInfo.endActivity(token); codeAwakeActivity = nil }
    }
    @Published var turnStartedAt: Date?
    @Published var lastCompletedAt: Date?
    @Published private(set) var companionRevision = 0
    @Published private(set) var companionOperation: DesktopClawdPhase?
    private var companionEvents: [String: (phase: DesktopClawdPhase, date: Date)] = [:]
    @Published var clawdVisiting = false
    @Published var clawdHandDragging = false
    @Published var clawdInteractionHeld = false
    @Published var clawdTrickID: String?
    let clawdPlay = ClawdPlayState()
    var clawdTrickProgress: CGFloat { clawdPlay.progress }
    @Published var clawdCaught = false
    var clawdHoveredTargets = Set<String>()
    func catchClawd() {
        guard clawdVisiting, !clawdCaught else { return }
        clawdCaught = true
    }
    func cancelClawdMischief(session: UUID? = nil) {
        guard session == nil || clawdPlay.sessionID == session else { return }
        if clawdPlay.sessionID != nil { clawdPlay.reset() }
        if clawdTrickID != nil { clawdTrickID = nil }
        if clawdCaught { clawdCaught = false }
        if clawdVisiting { clawdVisiting = false }
    }
    @Published private(set) var sessionRecords: [String: SessionMetadata] = [:]
    @Published private(set) var workspaceNavigationRevision = 0
    var transcriptPositions: [String: [String:Any]] = [:]
    private(set) var artifactPreviewRevision: UInt64 = 0
    func retireArtifactPreviewPresentation() { artifactPreviewRevision &+= 1 }
    @Published var previewFile: LocalArtifact? {
        didSet {
            artifactPreviewRevision &+= 1
            if mode == .chat, oldValue?.id != previewFile?.id {
                previewExpanded = previewFile != nil
                if previewFile != nil { showChatActivity = false }
            }
        }
    }
    @Published var attachmentPreview: LocalArtifact?
    @Published var attachmentPreviewImages: [LocalArtifact] = []
    private var seenDeliverableIDs = Set<String>()
    @Published var previewExpanded = false
    @Published var showArtifacts = false
    @Published var artifactLibrary: [LocalArtifact] = []
    @Published private(set) var artifactGalleryContext: ArtifactGalleryContext?
    @Published private(set) var creativeRequest: CreativeUseReceipt?
    private var creativeRequests: [String] = []
    @Published private(set) var imagePromptEdits: [String: String] = [:]

    /// Fill the composer that opened this visit. Preserve execution mode,
    /// canonical/room identity, Code project, draft, attachments and quotes.
    @discardableResult
    func prepareArtifactDraft(_ prompt: String, profile owner: String, context: ArtifactGalleryContext? = nil) -> Bool {
        guard profile == owner, let origin = context ?? artifactGalleryContext,
              isCurrentArtifactGallery(origin), artifactDraftAvailable,
              !prompt.isEmpty, prompt.utf8.count <= 32000 else { return false }
        resetArtifactPreview()
        if origin.botHome {
            let replacement = ArtifactDraftInsertion.replacing(botSetup.goal, with: prompt, previous: botSetup.artifactDraftInsertion)
            botSetup.goal = replacement.text; botSetup.artifactDraftInsertion = replacement.insertion
            botHomeInputError = nil; page = .botHome
            botHomeFocusRevision += 1
        } else {
            let replacement = ArtifactDraftInsertion.replacing(draft, with: prompt, previous: artifactDraftInsertion)
            draft = replacement.text; artifactDraftInsertion = replacement.insertion
            if let room = botRoomID {
                botRoomDrafts[room] = (draft, attachments, artifactDraftInsertion)
                botRoomPreviewStates[room] = (previewFile, previewExpanded)
            }
            page = .conversation
            composerFocusRevision += 1
        }
        playInterfaceCue(.artifactInsert)
        return true
    }

    func applyComposerEdit(before: String, after: String, range: NSRange) {
        guard draft == before else { return }
        let updated = artifactDraftInsertion?.followingReplacement(range: range,
            insertedUTF16Length: after.utf16.count - before.utf16.count + range.length, from: before, to: after)
        draft = after; artifactDraftInsertion = updated
    }

    func applyBotHomeComposerEdit(before: String, after: String, range: NSRange) {
        guard botSetup.goal == before else { return }
        let updated = botSetup.artifactDraftInsertion?.followingReplacement(range: range,
            insertedUTF16Length: after.utf16.count - before.utf16.count + range.length, from: before, to: after)
        botSetup.goal = after; botSetup.artifactDraftInsertion = updated
    }

    /// Selection prepares an ordinary Pi draft; it never submits a turn.
    @discardableResult
    func useCreativeTemplate(_ value: String, profile owner: String, library: CreativeLibrary?, available: Bool = true, context: ArtifactGalleryContext? = nil) -> Bool {
        guard profile == owner, let origin = context ?? artifactGalleryContext,
              isCurrentArtifactGallery(origin), let request = CreativeUseRequest.decode(value) else { return false }
        let key = owner + ":" + request.requestID
        if creativeRequests.contains(key) { return false }
        func fail(_ message: String) -> Bool {
            creativeRequest = .init(id: request.id, requestID: request.requestID, status: "failed", error: InterfaceLanguage.text(message, locale: interfaceLocale))
            return false
        }
        guard available, artifactDraftAvailable else {
            return fail("当前无法开始制作，请稍后重试。")
        }
        guard let library else { return fail("效果库暂时无法加载，请重新打开产物页。") }
        guard request.revision == library.catalog.revision else { return fail("这个效果已更新，请重新选择。") }
        guard let entry = library.catalog.entry(request.id) else { return fail("无法读取所选效果，请重新选择。") }
        guard prepareArtifactDraft(entry.prompt, profile: owner, context: origin) else { return fail("当前无法开始制作，请稍后重试。") }
        creativeRequests.append(key)
        if creativeRequests.count > 256 { creativeRequests.removeFirst(creativeRequests.count - 256) }
        creativeRequest = .init(id: request.id, requestID: request.requestID, status: "prepared", error: "")
        return true
    }

    /// Prompts use the same gallery visit and original composer transaction as
    /// animation recipes. Identity/provenance remain catalog-owned; an optional
    /// bounded user edit is plain creative text, never a resource or tool path.
    @discardableResult
    func useImagePrompt(_ value: String, profile owner: String, library: PromptLibrary?, copy: Bool = false, available: Bool = true, context: ArtifactGalleryContext? = nil, pasteboard: NSPasteboard = .general) -> Bool {
        guard profile == owner, let origin = context ?? artifactGalleryContext,
              isCurrentArtifactGallery(origin), let request = ImagePromptRequest.decode(value) else { return false }
        let key = owner + ":" + request.requestID
        guard !creativeRequests.contains(key) else { return false }
        func fail(_ message: String) -> Bool {
            creativeRequest = .init(id: request.id, requestID: request.requestID, status: "failed", error: InterfaceLanguage.text(message, locale: interfaceLocale))
            return false
        }
        guard available, artifactDraftAvailable else { return fail("当前无法开始制作，请稍后重试。") }
        guard let library else { return fail("提示词图库暂时无法加载，请重新打开产物页。") }
        guard request.revision == library.catalog.revision,
              let entry = library.catalog.entry(request.id) else { return fail("这个提示词已更新，请重新选择。") }
        let text = request.prompt ?? imagePromptEdits[request.revision + ":" + request.id] ?? entry.prompt
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return fail("请先填写图片描述。") }
        if copy {
            pasteboard.clearContents()
            guard pasteboard.setString(text, forType: .string) else { return fail("提示词复制失败，请重试。") }
        } else {
            guard prepareArtifactDraft(entry.creationDraft(prompt: text), profile: owner, context: origin) else { return fail("当前无法开始制作，请稍后重试。") }
        }
        rememberImagePrompt(text, entry: entry, revision: request.revision)
        creativeRequests.append(key)
        if creativeRequests.count > 256 { creativeRequests.removeFirst(creativeRequests.count - 256) }
        creativeRequest = .init(id: request.id, requestID: request.requestID, status: copy ? "copied" : "prepared", error: "")
        return true
    }

    func editImagePrompt(_ value: String, profile owner: String, library: PromptLibrary?, context: ArtifactGalleryContext) {
        guard profile == owner, isCurrentArtifactGallery(context), artifactDraftAvailable,
              let request = ImagePromptRequest.decode(value), let text = request.prompt,
              let library, request.revision == library.catalog.revision,
              let entry = library.catalog.entry(request.id) else { return }
        rememberImagePrompt(text, entry: entry, revision: request.revision)
    }

    private func rememberImagePrompt(_ text: String, entry: PromptLibrary.Entry, revision: String) {
        let key = revision + ":" + entry.id
        if text == entry.prompt { imagePromptEdits.removeValue(forKey: key) }
        else if imagePromptEdits.count < 120 || imagePromptEdits[key] != nil { imagePromptEdits[key] = text }
    }

    @discardableResult
    func openImagePromptSource(_ value: String, profile owner: String, library: PromptLibrary?, context: ArtifactGalleryContext? = nil, open: (URL) -> Bool = { NSWorkspace.shared.open($0) }) -> Bool {
        guard profile == owner, let origin = context ?? artifactGalleryContext,
              isCurrentArtifactGallery(origin), let request = PromptSourceRequest.decode(value) else { return false }
        let key = owner + ":" + request.requestID
        guard !creativeRequests.contains(key) else { return false }
        func fail(_ message: String) -> Bool {
            creativeRequest = .init(id: request.id, requestID: request.requestID, status: "failed", error: InterfaceLanguage.text(message, locale: interfaceLocale))
            return false
        }
        guard let library else { return fail("提示词图库暂时无法加载，请重新打开产物页。") }
        guard request.revision == library.catalog.revision, let entry = library.catalog.entry(request.id) else { return fail("这个提示词已更新，请重新选择。") }
        guard let url = library.sourceURL(for: entry, target: request.target), open(url) else { return fail("无法打开这个来源链接。") }
        creativeRequests.append(key)
        if creativeRequests.count > 256 { creativeRequests.removeFirst(creativeRequests.count - 256) }
        creativeRequest = .init(id: request.id, requestID: request.requestID, status: "opened", error: "")
        return true
    }
    @Published private var collapsibleSidebarVisible = true
    // Bot's compact roster is permanent. Entering it must not overwrite the
    // Chat/Code sidebar preference, including when a Bot history opens directly.
    var sidebarVisible: Bool {
        get { mode == .bot || collapsibleSidebarVisible }
        set { if mode != .bot { collapsibleSidebarVisible = newValue } }
    }
    @Published var sidebarPreview = false
    private var sidebarHoverTask: Task<Void, Never>?
    private var sidebarPointerInside = false
    func toggleSidebar() {
        setSidebarVisible(!sidebarVisible)
    }
    func setSidebarVisible(_ visible: Bool) {
        sidebarHoverTask?.cancel(); sidebarPreview = false; sidebarPointerInside = false
        sidebarVisible = visible
    }
    func sidebarHover(_ inside: Bool) {
        guard inside != sidebarPointerInside else { return }
        sidebarPointerInside = inside; sidebarHoverTask?.cancel()
        guard !sidebarVisible else { return }
        sidebarHoverTask = Task { @MainActor in
            do { try await Task.sleep(nanoseconds: inside ? 100_000_000 : 260_000_000) } catch { return }
            guard !sidebarVisible, !showSettings, !showSearch, !showMobileRemote, !showModelPicker, !showEffortPicker, !showApprovalPicker else { return }
            sidebarPreview = inside
        }
    }
    func sidebarPointer(insidePreview: Bool, overTurnRail: Bool, mouseDown: Bool = false) {
        guard !sidebarVisible else { return }
        if sidebarPreview && overTurnRail {
            dismissSidebarPreview()
            return
        }
        sidebarHover(insidePreview)
        if mouseDown && !insidePreview { dismissSidebarPreview() }
    }
    func dismissSidebarPreview() {
        sidebarHoverTask?.cancel(); sidebarPreview = false; sidebarPointerInside = false
    }
    @Published var searchText = ""
    @Published var sessionGroup: String?
    @Published var sessionSortNewest = true
    @Published var sessionListFilter = SessionListFilter.all
    @Published var showArchivedSessions = false
    @Published var logs = ""
    @Published var agentVersion = ""
    @Published var nextCursor: String?
    @Published private(set) var libraryWorking = false
    @Published private(set) var sessionCatalogRevision = 0
    @Published var commands: [JSON] = []
    @Published private(set) var codeSideChats: [String: CodeSideChatState] = [:] {
        didSet { scheduleSideChatSave() }
    }
    private var codeSideChatProfile: String?
    private var codeSideChatSaveTask: Task<Void, Never>?
    @Published private(set) var codeRailPreferenceRevision = 0
    @Published private(set) var sessionSectionRevision = 0
    @Published private(set) var codePaneSessionIDs: [String] = []
    @Published private(set) var codePaneLoads = Set<String>()
    @Published private(set) var workSessions: [JSON] = []
    @Published private(set) var workSessionActivity: [JSON] = []
    @Published private(set) var botCoworkers: [BotCoworker] = []
    private var botRosterWriteVersions: [String: UUID] = [:]
    @Published private(set) var botRooms: [BotRoom] = []
    @Published private(set) var botTasks: [JSON] = []
    @Published private(set) var botActivity: [JSON] = []
    @Published private(set) var botLinks: [JSON] = []
    private var botTeamSnapshotScope: (profile: String, epoch: UUID)?
    private var botPrivateExchangeConnectionEpoch: UUID? {
        guard mode == .bot, isConnected, !shuttingDown,
              connectedProfile == profile || botTransport != nil,
              botTeamSnapshotScope?.profile == profile, botTeamSnapshotScope?.epoch == connectionEpoch else { return nil }
        return connectionEpoch
    }
    @Published private(set) var botCreationName: String?
    @Published private(set) var botCreationShape = "none"
    @Published private(set) var botRoomLogs: JSON = .null
    @Published private(set) var botRoomStates: JSON = .null
    @Published private(set) var botRoomID: String? {
        didSet { if botRoomID != oldValue { dismissBotPrivateExchange(); reconcileBotRoomObservations() } }
    }
    @Published var botEditor: String? { didSet { if oldValue != botEditor { botEditorShowsAppearance = false } } }
    @Published var botEditorShowsAppearance = false
    @Published var botHomeStep = BotHomeStep.welcome { didSet { if oldValue != botHomeStep { botSetupShowsAppearance = false } } }
    @Published var botSetupShowsAppearance = false
    @Published private(set) var botHomeGreeting = ""
    private var botHomeGreetingContext = ""
    @Published var botSetup = BotSetupDraft()
    @Published var botSetupCreatedID: String?
    @Published var botSetupOpening = false
    @Published var botHomeSelection: BotHomeTarget?
    @Published var botHomeInputError: String?
    @Published var botHomeFocusRevision = 0
    var botSetupProfile = ""
    @Published var botPeekID: String?
    @Published var botPeekError: String?
    @Published private(set) var botPrivateExchangeSelection: BotPrivateExchangeSelection?
    private var botPrivateExchangeTask: Task<Void, Never>?
    private var botPrivateExchangeReturnFocus: (() -> Void)?
    @Published var botError: String? {
        didSet { botBootstrapRetry = nil }
    }
    private var botBootstrapRetry: (owner: String, epoch: UUID, page: SidebarPage)?
    @Published private(set) var botTeamReadError: String?
    @Published var botWorking = false
    @Published var botInspectorRoomSelection: BotRoomInspectorSelection?
    @Published var botInspectorPresentationID=UUID()
    @Published private(set) var botRoomStopPending = Set<String>()
    @Published private(set) var botRoomStopAcknowledged = Set<String>()
    private var botRoomStopRequestIDs: [String:String] = [:]
    @Published private(set) var botRoomRetryPending = Set<String>()
    @Published var botInspectorVisible = false {
        didSet {
            botInspectorPresentationID=UUID()
            if botInspectorVisible {
                if let bot = botInspectedCoworker { botInspectorEditing.bind(owner: profile, bot: bot) }
            } else {
                botOperationExpanded = false
                botInspectorEditing.close(owner: botInspectorEditing.owner, bot: botInspectorEditing.botID)
            }
        }
    }
    @Published var botOperationExpanded = false
    @Published private(set) var botOperation = BotOperationSnapshot()
    lazy var botOperationPresentation = BotOperationPresentation()
    private var botOperationEpoch = UUID()
    @Published var botInspectorSection = "activity"
    let botInspectorEditing = BotInspectorEditingState()
    @Published var botMemory: JSON = .null
    @Published private(set) var botMemoryOwnerID: String?
    @Published private(set) var botMemoryLoading = false
    @Published private(set) var botMemoryDraft = ""
    private var botMemoryOwnerKey: String?
    private var botMemoryViews: [String: JSON] = [:]
    private var botMemoryLoadID = UUID()
    private var botRoomDrafts: [String: (String, [Attachment], ArtifactDraftInsertion?)] = [:]
    private var botRoomPreviewStates: [String: (file: LocalArtifact?, expanded: Bool)] = [:]
    private struct BotRoomSend {
        let revision: String, text: String, attachmentIDs: [String], requestID: String
    }
    private var botRoomSends: [String: BotRoomSend] = [:]
    private var botRefreshRunning = false
    private var botTeamUpdatesTask: Task<Void, Never>?
    private var botRoomObservations: [String: Task<Void, Never>] = [:]
    private var botRoomReadVersions: [String: UUID] = [:]
    private var botRoomRosterRevision = UUID()
    @Published private var botRoomReadFailures: Set<String> = []
    var botTransport: (([String: JSON]) async throws -> JSON)?
    var desktopTurnPreparation: ((String, [String: JSON]) async throws -> JSON)?
    @Published private(set) var desktopUIMods: [DesktopUIMod] = []
    @Published private(set) var desktopModAcknowledgements: [JSON] = []
    @Published private(set) var desktopModError: String?
    @Published var showDesktopMods = false
    @Published private(set) var desktopModsRevision = 0
    @Published private(set) var desktopModsHeight: CGFloat = 32
    private var workSessionsTask: Task<Void, Never>?
    private var pendingCodeSection: String?
    private var codeEscapeAt: TimeInterval = 0
    private var commandCatalogs: [String: [JSON]] = [:]
    let client = ACPClient()
    private var metadata: [String: SessionMetadata] = [:]
    private var intelligentUISaveTask: Task<Void, Never>?
    private var loadedSessionIDs = Set<String>()
    /// Live conversations, the original client store. Switching selects one.
    /// It is not a timed cache: a running turn keeps updating its own record.
    private struct LiveConversation {
        var transcript = Transcript()
        var title = ""
        var artifactDraftInsertion: ArtifactDraftInsertion?
        var draft = "" { didSet { artifactDraftInsertion = artifactDraftInsertion?.followingEdit(from: oldValue, to: draft) } }
        var attachments: [Attachment] = []
        var questions: [PendingQuestion] = []
        var questionAnswers: [String: [String: String]] = [:]
        var submittedQuestionBatches: [String: [String: JSON]] = [:]
        var desktopState: JSON = .null
        var presentations: [String: JSON] = [:]
        var reasoning: ReasoningState?
        var approval: ApprovalState?
        var seenDeliverableIDs = Set<String>()
        var previewFile: LocalArtifact?
        var previewExpanded = false
        var previewProfile: String?
        var isRunning = false
        var isSubmitting = false
        var isCancelling = false
        var turnStartedAt: Date?
        var lastCompletedAt: Date?
        var lastStopReason = ""
        var lastTurnUsage: TokenUsage?
        var queuedPrompts: [QueuedPrompt] = []
        var planning = false
        var workspace = ""
        var mode = WorkspaceMode.chat
        var commands: [JSON] = []
        var permissions: [PermissionRequest] = []
        var modelID = ""
        var models: [ModelChoice] = []
        var loaded = false
    }
    private var liveConversations: [String: LiveConversation] = [:] {
        didSet { companionRevision &+= 1 }
    }
    private var loadingTranscript: Transcript?
    private var antigravityHistoryNavigation: UUID?
    private var connectionEpoch = UUID()
    private var listEpoch = UUID()
    private var startupTask: Task<Void, Never>?
    private var historyRefreshTask: Task<Void, Never>?
    private var shuttingDown = false
    private var connectedProfile: String?
    private let defaults: UserDefaults
    private let sessionIndexURL: URL
    private let companionTransport: ClawdSessionTransport?
    var companionMediumForLifetime: ((String) -> String?)?
    var companionEndingCommitted: ((String, JSON) -> Bool)?
    var companionVoiceSwitchCommitted: ((String, JSON) -> Void)?
    private var companionTurnIDs: [String:String] = [:]
    // One foreground composer at a time. Navigation releases its browser and window hints.
    private var composerDesktopLifetime: String?
    private var companionDesktopReplyScopes: [String:String] = [:]
    private var companionSettlementWaiters: [String: [UUID: AsyncStream<Void>.Continuation]] = [:]
    private var creatingCompanionSessions = Set<String>()
    private var conversationControlWrites = Set<String>()
    private var approvalWriteInFlight = false
    private var modelConfigurationRevision = UUID()
    private var deletedSessionIDs = Set<String>()
    // A newly submitted conversation can precede the gateway's persisted list.
    // Retain it until a real catalog response acknowledges its ID.
    private var pendingCatalogRows: [String:SessionSummary] = [:]
    private let sessionLibraryTransport: SessionLibraryTransport?
    private let questionReply: ((JSON,JSON) throws -> Void)?
    private let permissionReply: ((JSON,String?) throws -> Void)?

    var busy: Bool { isStarting || isConnecting || isLoading || isRunning || libraryWorking || workSessionRunning(sessionID) }
    var canCreateConversation: Bool {
        (!isLoading || antigravityHistoryNavigation != nil) && !isSubmitting && !isConnecting && !libraryWorking
    }
    // Model choices and effort controls can allocate an empty backend session.
    // Conversation content, submission and history restoration leave home.
    var showsConversationHome: Bool {
        guard transcript.items.isEmpty, !isRunning, !isSubmitting, loadingTranscript == nil, conversationVoice == nil else { return false }
        guard let sessionID, mode != .bot else { return true }
        return !botCalls.hasRecord(owner: profile, target: .workspace(mode: mode, session: sessionID))
    }
    var clawdAllowed: Bool {
        !isStarting && mode == .code && page == .conversation && !showSettings && !showSearch && attachmentPreview == nil && !showModelCLI && cliRequest == nil && previewFile == nil && !showInspector && !showCodeChanges && !showCodeTerminal && !showCodeSubagents
    }
    var modelName: String {
        if let match = models.first(where: { $0.id == currentModelID }) { return match.displayName }
        if !currentModelID.isEmpty { return currentModelID }
        if codexMode || antigravityMode { return "" }
        return configuredModel.isEmpty ? "选择模型" : configuredModel
    }
    var workspaceName: String {
        if PiRuntime.isInternalWorkspace(workspace) { return mode == .code ? "未选择文件夹" : "对话" }
        return URL(fileURLWithPath: workspace).lastPathComponent
    }
    var userProjects: [String] { recentWorkspaces.filter { PiRuntime.isUserProject($0) } }
    var filteredSessions: [SessionSummary] {
        sessions.filter { session in
            (searchText.isEmpty || session.title.localizedCaseInsensitiveContains(searchText) || session.cwd.localizedCaseInsensitiveContains(searchText)) &&
            (metadata[session.id]?.historyMode ?? .chat) == mode && (showArchivedSessions || metadata[session.id]?.archived != true)
            && (sessionGroup == nil || metadata[session.id]?.group == sessionGroup)
            && (sessionListFilter != .unread || metadata[session.id]?.unread == true)
            && (sessionListFilter != .pinned || metadata[session.id]?.pinned == true)
        }
        .sorted { lhs, rhs in
            let a = metadata[lhs.id]?.pinned == true, b = metadata[rhs.id]?.pinned == true
            return a != b ? a : sessionSortNewest ? lhs.updatedAt > rhs.updatedAt : lhs.updatedAt < rhs.updatedAt
        }
    }
    var canReplyToQuestion: Bool { (isConnected || codexMode || antigravityMode) && !isCancelling && activeQuestionPayload != nil && !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && attachments.isEmpty }
    // A running turn does not block the composer: Pi absorbs a text-only
    // prompt into the live turn (active-turn redirect) or queues it for the next
    // one, exactly like the original desktop lets you keep typing mid-answer.
    private var hasComposerPayload: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty }
    @Published private(set) var publicPiVersion = ""
    @Published private(set) var publicPiReady = false
    @Published private(set) var publicPiChecking = false
    @Published private(set) var publicPiError: String?
    func choosePublicPi() {
        guard PlaudeEdition.isPublic, !busy, !publicPiChecking else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.message = "Select a trusted Pi CLI executable or installation folder. Plaude will run it with --version."
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in await self?.setPublicPi(url, bundled: false) }
        }
    }
    func useBundledPublicPi() async {
        await setPublicPi(PiRuntime.bundledPublicPi, bundled: true)
    }
    private func setPublicPi(_ url: URL, bundled: Bool) async {
        guard PlaudeEdition.isPublic, !busy, !publicPiChecking else { return }
        publicPiChecking = true; publicPiError = nil
        do {
            let path = try await Task.detached(priority: .userInitiated) { try PiRuntime.checkPublicPi(url) }.value
            publicPiChecking = false
            guard !busy, !shuttingDown, !Task.isCancelled else { return }
            PiRuntime.rememberPublicPi(bundled ? nil : path)
            await reloadPublicModels()
        } catch {
            publicPiChecking = false
            publicPiError = error.localizedDescription
        }
    }
    var publicChatModelReady: Bool {
        isConnected && !publicChatModelID.isEmpty &&
            (companionPickerModels.isEmpty ? models : companionPickerModels).contains { $0.id == publicChatModelID }
    }
    /// Check before stopping another call, hiding the pet or requesting a microphone.
    func requireCallModel() -> Bool {
        guard PlaudeEdition.isPublic, !publicCallModelReady else { return true }
        modelConfigurationTarget = "call"
        showModelCLI = true
        return false
    }
    var publicCallModelReady: Bool {
        let selected = companionConfiguration["callModel"].string
        return isConnected && !selected.isEmpty &&
            (companionPickerModels.isEmpty ? models : companionPickerModels).contains { $0.id == selected }
    }
    @Published private(set) var publicChatModelID = ""
    var activeWorkspaceModelLabel: String {
        let targetID = PlaudeEdition.isPublic ? publicChatModelID : currentModelID
        if !targetID.isEmpty, let match = (models.isEmpty ? companionPickerModels : models).first(where: { $0.id == targetID }) {
            return match.displayName
        }
        if !targetID.isEmpty { return targetID }
        return configuredModel
    }
    var canConfigurePiModels: Bool {
        !busy && !isConnecting && !publicPiChecking && !companionHasActiveWork && !companionInCall &&
        conversationVoice == nil && botVoice?.active != true && !hasActiveMobileCall && !companionSettingsBusy
    }
    func addPiModel(format: PiEndpointCatalog.Format, address: String, name: String, key: String, supportsImages: Bool? = nil) throws -> String {
        guard canConfigurePiModels else { throw RPCError("请在当前工作或通话结束后再试。") }
        let id = try PiEndpointCatalog.add(format: format, address: address, model: name, apiKey: key, supportsImages: supportsImages)
        modelConfigurationRevision = UUID()
        return id
    }
    func removePiModel(_ model: PiEndpointCatalog.CustomModel) throws {
        guard canConfigurePiModels else { throw RPCError("请在当前工作或通话结束后再试。") }
        try PiEndpointCatalog.remove(model)
        modelConfigurationRevision = UUID()
    }
    func reloadPublicModels() async {
        guard PlaudeEdition.isPublic, !isRunning, !isConnecting, !publicPiChecking else { return }
        await connect()
        guard isConnected else { return }
        await refreshCompanionConfiguration()
        await refreshCompanionModels()
        await prepareModelPicker()
        configureAssistant()
    }
    var canSend: Bool { canReplyToQuestion || (!PlaudeEdition.isPublic || publicChatModelReady) && isConnected && !isStarting && !isConnecting && !isLoading && !libraryWorking && (isRunning || !workSessionRunning(sessionID)) && hasComposerPayload }
    var canInterject: Bool { isConnected && isRunning && !isCancelling && activeQuestionPayload == nil && hasComposerPayload }

    init(starting: Bool = true, defaults: UserDefaults = .standard, sessionIndexURL:URL? = nil, companionTransport:ClawdSessionTransport? = nil, sessionLibraryTransport:SessionLibraryTransport? = nil, questionReply:((JSON,JSON) throws -> Void)? = nil, permissionReply:((JSON,String?) throws -> Void)? = nil, codexWorkspace: CodexWorkspace? = nil, antigravityManager: AntigravityACPManager? = nil) {
        // The SwiftPM executable has no app bundle identifier. Keep its
        // model/session preferences out of the self-use executable domain.
        let defaults = PlaudeEdition.isPublic && defaults === UserDefaults.standard
            ? (UserDefaults(suiteName: PlaudeEdition.publicBundleIdentifier) ?? defaults) : defaults
        self.defaults = defaults
        self.legacyCodexFixture = codexWorkspace != nil
        self.legacyAntigravityFixture = antigravityManager != nil
        self.codex = codexWorkspace ?? CodexWorkspace()
        self.antigravity = antigravityManager ?? .shared
        // Remove saved preferences for retired Bot desktop features.
        defaults.removeObject(forKey: "botCollaborationIslandDock")
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("botDesktop.") || key.hasPrefix("botDesktopPosition.") {
            defaults.removeObject(forKey: key)
        }
        self.sessionIndexURL=sessionIndexURL ?? PiRuntime.root.appendingPathComponent("client-session-index.json")
        self.companionTransport=companionTransport
        self.sessionLibraryTransport=sessionLibraryTransport
        self.questionReply=questionReply
        self.permissionReply=permissionReply
        startupStage = starting ? .preparing : .ready
        // Navigation is a new chat on every cold launch. History stays in the
        // sidebar and does not select Code on behalf of the user.
        let initialLocale=InterfaceLanguage.normalized(defaults.string(forKey:"interfaceLocale") ?? InterfaceLanguage.current)
        interfaceLocale=initialLocale
        homeGreeting = HomeCopy.greeting(code: false, locale: initialLocale)
        homePrompt = HomeCopy.prompt(code: false, locale: initialLocale)
        codexHomeGreeting = HomeCopy.providerGreeting(for: .codex, locale: initialLocale)
        codexHomePrompt = HomeCopy.providerPrompt(for: .codex, locale: initialLocale)
        antigravityHomeGreeting = HomeCopy.providerGreeting(for: .antigravity, locale: initialLocale)
        antigravityHomePrompt = HomeCopy.providerPrompt(for: .antigravity, locale: initialLocale)
        executable = PiRuntime.executable
        profile = "default"
        profiles = ["default"]
        try? PiRuntime.prepareDirectories()
        let migrated = defaults.bool(forKey: "independentRuntimeV1")
        workspace = PiRuntime.workspace.path
        recentWorkspaces = migrated ? (defaults.stringArray(forKey: "recentWorkspaces") ?? []) : []
        if !migrated {
            defaults.removeObject(forKey: "sessionMetadata")
            defaults.removeObject(forKey: "lastSession.default")
            defaults.set(true, forKey: "independentRuntimeV1")
            defaults.set(workspace, forKey: "workspace")
        }
        adoptUsableWorkspace(notice: false)
        stripInternalProjects()
        if let data = defaults.data(forKey: "sessionMetadata"), let saved = try? JSONDecoder().decode([String: SessionMetadata].self, from: data) { metadata = saved }
        if let data = try? Data(contentsOf: self.sessionIndexURL), let saved = try? JSONDecoder().decode([String: SessionMetadata].self, from: data) { metadata.merge(saved, uniquingKeysWith: { _, disk in disk }) }
        resetDot(profile: profile)
        restoreDeletedSessions()
        for id in Array(metadata.keys) {
            guard var record = metadata[id], record.usageSampleVersion != 2 else { continue }
            if let samples = record.usageSamples, !samples.isEmpty {
                var previous: TokenUsage?
                record.usageSamples = samples.sorted { $0.timestamp < $1.timestamp }.map { sample in
                    let cumulative = TokenUsage(input: max(sample.usage.input, sample.usage.total - sample.usage.output), output: sample.usage.output, total: sample.usage.total)
                    let delta = cumulative.delta(since: previous); previous = cumulative
                    return CodeUsageSample(timestamp: sample.timestamp, model: sample.model, usage: delta)
                }
                record.usageCumulative = previous
                record.totalTokens = previous?.total; record.inputTokens = previous?.input; record.outputTokens = previous?.output
            }
            record.usageSampleVersion = 2; metadata[id] = record
        }
        sessionRecords = metadata
        loadCodeSideChats()
        artifactLibrary = (defaults.stringArray(forKey: "independentArtifactPaths") ?? []).compactMap { LocalArtifact(url: URL(fileURLWithPath: $0)) }
        defaults.set(artifactLibrary.map(\.url.path), forKey: "independentArtifactPaths")
        client.onUpdate = { [weak self] id, update in self?.receive(id: id, update: update) }
        client.onQuestion = { [weak self] rpcID, params in self?.receiveQuestion(rpcID: rpcID, params: params) }
        client.onDialogExpired = { [weak self] owner, rpc in
            guard let self else { return }
            if owner == self.sessionID {
                self.permissions.removeAll { $0.rpcID == rpc }
                self.questions.removeAll { $0.request.rpcID == rpc }
            }
            self.liveConversations[owner]?.permissions.removeAll { $0.rpcID == rpc }
            self.liveConversations[owner]?.questions.removeAll { $0.request.rpcID == rpc }
        }
        client.onPermission = { [weak self] rpcID, params in
            guard let self else { return }
            let owner = params["sessionId"].string.isEmpty ? params["session_id"].string : params["sessionId"].string
            if self.deletedSessionIDs.contains(owner) { try? self.client.permission(id:rpcID,optionID:nil);return }
            let request = PermissionRequest(rpcID: rpcID, params: params)
            if owner.isEmpty || owner == self.sessionID {
                self.permissions.append(request)
                self.playInterfaceCue(.attention)
                if let session = owner.isEmpty ? self.sessionID : owner {
                    self.notifyNativeDecision(session: session, revision: "permission:" + request.id.uuidString)
                }
                return
            }
            if var live = self.liveConversations[owner] {
                live.permissions.append(request)
                self.liveConversations[owner] = live
                if let token = self.potsTurns[owner] {
                    self.potsDismissed.remove(token)
                    self.playInterfaceCue(.attention)
                    if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
                }
                self.notifyNativeDecision(session: owner, revision: "permission:" + request.id.uuidString)
            }
            else { try? self.client.permission(id: rpcID, optionID: nil) }
        }
        client.onLog = { [weak self] text in
            guard let self else { return }; self.logs = String((self.logs + text).suffix(40_000))
        }
        client.onDisconnect = { [weak self] message in
            guard let self else { return }
            self.releaseAntigravityPermissionSessions()
            self.historyRefreshTask?.cancel()
            self.isLoadingSessionCatalog = false
            self.invalidateCodeSideChats(message)
            self.callScreenShare.endCall()
            self.isConnected = false; self.isRunning = false; self.isCancelling = false
            self.cancelBotRoomObservations()
            self.approval = nil
            self.questions = []; self.permissions = []; self.loadedSessionIDs = []; self.liveConversations = [:]; self.loadingTranscript = nil
            if self.intentionalDisconnect {
                self.intentionalDisconnect = false
                self.status = "已退出"
                self.error = nil
            } else {
                self.status = "Disconnected"; self.error = message
            }
            if self.startupStage == .restoringHistory { self.startupStage = .ready }
        }
        var screenShareSyncRevision:UInt64=0
        client.validateDesktopTurn = { [weak self] id, lifetime in
            guard let self else { return false }
            let liveCall = self.companionLifetime(id) == lifetime && self.companionMediumForLifetime?(lifetime) != nil
            let petReply = self.companionDesktopReplyScopes[id] == lifetime
            let duetCall = self.conversationVoice.map { $0.mode == .duet && $0.lifetime == lifetime && $0.session == id && $0.current } == true
            let botCall = self.ownsBotDesktopCall(session: id, lifetime: lifetime)
            let composer = self.composerDesktopLifetime == lifetime && self.localDesktopComposer(id)
            return (liveCall || petReply || duetCall || botCall || composer) &&
                !self.shuttingDown && self.liveConversations[id]?.isRunning == true && self.liveConversations[id]?.isCancelling != true &&
                !self.deletedSessionIDs.contains(id)
        }
        client.onVoiceEnding = { [weak self] session, receipt in
            self?.commitVoiceEnding(session: session, receipt: receipt) == true
        }
        client.onBotVoiceAction = { [weak self] session, lifetime, action, raw in
            await self?.handleBotVoiceAction(session:session,lifetime:lifetime,action:action,raw:raw) ?? .null
        }
        client.validateScreenTurn = { [weak self] id, generation in
            guard let self else { return false }
            return self.screenShareSession == id && self.callScreenShare.callActive &&
                self.callScreenShare.generation.uuidString == generation && self.callScreenShare.observation != nil
        }
        callScreenShare.onChange = { [weak self] in
            guard let self else { return }
            screenShareSyncRevision &+= 1
            let syncRevision=screenShareSyncRevision
            let snapshot=self.callScreenShare.metadata,revision=Date.now.timeIntervalSince1970,token=self.callScreenShare.generation
            guard let id=self.screenShareSession,!self.deletedSessionIDs.contains(id),self.liveConversations[id] != nil || self.sessionID == id else { return }
            Task {
                do { _ = try await self.companionBridge("screen_share",id:id,fields:["screenSharing":snapshot,"screenRevision":.number(revision)]) }
                catch {
                    guard syncRevision == screenShareSyncRevision,self.screenShareSession == id,
                          !self.deletedSessionIDs.contains(id) else { return }
                    self.callScreenShare.synchronizationFailed(generation:token)
                }
            }
        }
        codexObservation = codex.objectWillChange.sink { [weak self] _ in
            // Codex can emit many deltas per frame. Keep provider updates
            // thread-scoped and publish the visible projection at most once
            // per frame so the AppStore does not rebuild the full transcript
            // for every token.
            guard let self, self.codexProjectionTask == nil else { return }
            self.codexProjectionTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(16)) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                self.codexProjectionTask = nil
                self.syncCodexProjection()
            }
        }
    }
    func start() {
        guard startupTask == nil, !shuttingDown else { return }
        scheduledTasks.configure(profile: profile)
        scheduledTasks.start()
        restorePots()
        defaults.removeObject(forKey: "signedOut")
        startupTask = Task { [weak self] in await self?.connect() }
    }
    func connect() async {
        guard !shuttingDown, !isRunning, !Task.isCancelled else { return }
        releaseAntigravityPermissionSessions()
        if PlaudeEdition.isPublic {
            guard !publicPiChecking else { return }
            executable = PiRuntime.executable
            publicPiReady = false; publicPiError = nil; publicPiVersion = ""
        }
        let owner = profile, binary = executable
        let epoch = UUID(); connectionEpoch = epoch
        cuetModelCatalogRequest = UUID()
        cuetModelCatalogLoading = false; cuetModelCatalogError = nil
        if cuetModelCatalogExecutable != binary { companionPickerModels = [] }
        cuetModelCatalogExecutable = binary
        AppLaunchMetrics.mark(.backendPreparing)
        historyRefreshTask?.cancel(); historyRefreshTask = nil
        isLoadingSessionCatalog = false; sessionCatalogError = nil
        cancelSkillTrial()
        cancelCustomizationIntegration()
        conversationVoice?.end()
        botVoice?.end()
        resetArtifactPreview()
        botRailPreviewCache = [:]; botRailPreviewRequests = [:]; dismissBotPrivateExchange()
        workSessionsTask?.cancel(); workSessionsTask = nil; workSessions = []; workSessionActivity = []
        botTeamUpdatesTask?.cancel(); botTeamUpdatesTask = nil
        cancelBotRoomObservations()
        botRoomLogs = .null; botRoomStates = .null; botRoomReadVersions = [:]; botRoomReadFailures = []; botTeamReadError = nil
        botRoomStopPending = []; botRoomStopAcknowledged = []; botRoomStopRequestIDs = [:]; botRoomRetryPending = []
        botCoworkers = []; botRosterWriteVersions = [:]; botRooms = []; botTasks = []; botActivity = []; botLinks = []; botCreationName = nil; botRefreshRunning = false
        loadCodeSideChats()
        scheduledTasks.configure(profile: profile)
        if PlaudeEdition.isPublic {
            publicChatModelID = ""; configuredProvider = ""; configuredModel = ""
            models = []; companionPickerModels = []; currentModelID = ""; companionConfiguration = .null
        }
        isConnecting = true; error = nil; isConnected = false; status = "Connecting to Pi…"
        loadedSessionIDs = []; liveConversations = [:]; loadingTranscript = nil; commandCatalogs = [:]; permissions = []; questions = []; approval = nil; approvalError = nil
        if connectedProfile != profile {
            companionPickerModels = []
            companionConfiguration = .null;companionHistoryState = .null;companionSettingsError=nil;companionMaintenanceAt = .distantPast
            if connectedProfile != nil {
                botRoomSends = [:]; botRoomDrafts = [:]; botRoomPreviewStates = [:]; botRoomID = nil
                companionTranslationRequest.stop(); companionTranslations = []
                companionInput = .init(); companionInputDrafts = [:]; companionInputOwner = ClawdConversation.newChatID; companionLifetimes = [:]
            }
            sessionID = nil; sessionTitle = "New chat"; transcript = Transcript(); sessions = []; pendingCatalogRows = [:]; models = []; currentModelID = ""
            nextCursor = nil
            restoreDeletedSessions()
        }
        if !PlaudeEdition.isPublic { defaults.set(executable, forKey: "piExecutable") }
        defaults.set(profile, forKey: "piProfile")
        defer {
            if connectionEpoch == epoch, isConnecting {
                isConnecting = false
                if isStarting { startupStage = .ready }
            }
        }
        do {
            if PlaudeEdition.isPublic {
                publicPiChecking = true
                defer { publicPiChecking = false }
                let verified = try await Task.detached(priority: .userInitiated) {
                    try PiRuntime.probePublicPi(URL(fileURLWithPath: binary))
                }.value
                guard connectionEpoch == epoch, !shuttingDown, !Task.isCancelled else { return }
                publicPiVersion = verified.version
                publicPiReady = true
            }
            let configuration = try await client.start(executable: binary, profile: owner) { phase in
                switch phase {
                case .runtimeResolved:
                    AppLaunchMetrics.mark(.runtimeResolved)
                    if self.isStarting { self.startupStage = .connecting }
                case .bridgeInstalled:
                    AppLaunchMetrics.mark(.bridgeInstalled)
                    if self.connectionEpoch == epoch, self.profile == owner, self.executable == binary, !self.shuttingDown {
                        self.scheduledTasks.launcherInstalled()
                    }
                }
            }
            guard connectionEpoch == epoch, profile == owner, executable == binary, !Task.isCancelled else { return }
            if PlaudeEdition.isPublic {
                let catalog = try await client.request("_plaude/model_catalog", timeout: 20)
                guard connectionEpoch == epoch, profile == owner, !Task.isCancelled else { return }
                let choices = catalog["availableModels"].array.map(ModelChoice.init)
                companionPickerModels = choices
                models = choices
                let remembered = PiRuntime.publicChatSelection
                if choices.contains(where: { $0.id == remembered }) {
                    let state = try await client.request("session/set_model", params: ["modelId": .string(remembered)], timeout: 20)
                    guard connectionEpoch == epoch, profile == owner, !Task.isCancelled else { return }
                    if state["models"]["currentModelId"].string == remembered {
                        publicChatModelID = remembered; currentModelID = remembered
                    }
                }
            } else {
                configuredModel = configuration.model
                configuredProvider = configuration.provider
                if sessionID == nil, !codexMode, !antigravityMode,
                   let remembered = rememberedPiModel(for: mode, owner: owner) {
                    currentModelID = remembered
                }
            }
            AppLaunchMetrics.mark(.modelSettingsLoaded)
            skillsRevision += 1
            agentVersion = client.agentInfo["version"].string
            connectedProfile = owner
            isConnected = true; isConnecting = false; status = "Pi connected"
            AppLaunchMetrics.mark(.backendReady)
            if PlaudeEdition.isPublic { Task { [weak self] in await self?.refreshCompanionConfiguration() } }
            else { Task { [weak self] in await self?.refreshCuetModelCatalog() } }
            if isStarting { startupStage = .restoringHistory }
            startWorkSessionUpdates()
            startBotTeamUpdates()
            historyRefreshTask = Task(priority: .utility) { [weak self] in await self?.refreshSessions() }
            Task { [weak self] in _ = await self?.syncPendingBotChatModel(owner: owner, epoch: epoch) }
        } catch {
            guard connectionEpoch == epoch, profile == owner, executable == binary, !Task.isCancelled else { return }
            if PlaudeEdition.isPublic { publicPiError = error.localizedDescription }
            AppLaunchMetrics.mark(.backendFailed)
            self.error = error.localizedDescription; status = "Connection failed"
        }
    }
    private func finishInitialHistory() {
        guard startupStage == .restoringHistory else { return }
        startupStage = .ready
        if !PlaudeEdition.isPublic, configuredModel.isEmpty, !defaults.bool(forKey: "independentModelPickerPresented"), !hasBlockingDialog,
           mode == .chat, page == .conversation, sessionID == nil, !hasComposerPayload {
            defaults.set(true, forKey: "independentModelPickerPresented")
            showModelCLI = true
        }
    }
    func refreshSessions(loadMore: Bool = false) async {
        guard isConnected, !shuttingDown, !Task.isCancelled else { return }
        let owner = profile, epoch = connectionEpoch, requestEpoch = UUID()
        listEpoch = requestEpoch
        isLoadingSessionCatalog = true
        sessionCatalogError = nil
        func isCurrent() -> Bool {
            isConnected && owner == profile && connectionEpoch == epoch && listEpoch == requestEpoch && !Task.isCancelled
        }
        defer {
            if connectionEpoch == epoch, listEpoch == requestEpoch { isLoadingSessionCatalog = false }
        }
        do {
            let archiveMigrationKey = "piArchiveSyncV2." + owner
            if !defaults.bool(forKey: archiveMigrationKey) {
                let legacy = metadata.filter { $0.value.archived == true }.map(\.key)
                if !legacy.isEmpty {
                    let check = try await DesktopBridge.call("session_library", fields: ["profile": .string(owner), "action": .string("exists"), "ids": .array(legacy.map(JSON.string))])
                    guard isCurrent() else { return }
                    let existing = check["existingIDs"].array
                    if !existing.isEmpty {
                        let result = try await DesktopBridge.call("session_library", fields: ["profile": .string(owner), "action": .string("archive"), "ids": .array(existing)], timeout: 60)
                        guard result["results"].array.count == existing.count, result["results"].array.allSatisfy({ $0["success"] == .bool(true) }) else { throw RPCError("旧归档尚未同步到 Pi，将保留原记录并稍后重试。") }
                    }
                }
                guard isCurrent() else { return }
                defaults.set(true, forKey: archiveMigrationKey)
            }
            let offset = loadMore ? Int(nextCursor ?? "0") ?? 0 : 0
            let fields: [String:JSON] = ["profile": .string(owner), "offset": .number(Double(offset))]
            let response: JSON
            if let list = sessionLibraryTransport?.list { response = try await list(fields) }
            else { response = try await DesktopBridge.call("session_library", fields: fields) }
            guard isCurrent() else { return }
            nextCursor = response["nextOffset"].integer.map(String.init)
            mergeSessionCatalog(response["sessions"].array, append: loadMore)
            AppLaunchMetrics.mark(.historyLoaded)
            finishInitialHistory()
            try await reconcileDeletedCallHistory(catalogIDs:Set(response["sessions"].array.map{$0["id"].string}),owner:owner,epoch:epoch,requestEpoch:requestEpoch)
        } catch {
            if isCurrent() {
                sessionCatalogError = error.localizedDescription
                finishInitialHistory()
            }
        }
    }
    private func mergeSessionCatalog(_ rows: [JSON], append: Bool) {
        let catalog = importSessionCatalog(rows)
        let ids = Set(catalog.map(\.id))
        for id in ids { pendingCatalogRows.removeValue(forKey:id) }
        let activeIDs = Set(liveConversations.filter { $0.value.isRunning || $0.value.isSubmitting || !$0.value.questions.isEmpty }.map(\.key))
            .union((isRunning || isSubmitting || !questions.isEmpty) ? [sessionID].compactMap { $0 } : [])
        let retained = sessions.filter { !ids.contains($0.id) && (append || activeIDs.contains($0.id)) }
        var merged = Dictionary((catalog + retained).map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
        for (id,row) in pendingCatalogRows where !deletedSessionIDs.contains(id) { merged[id] = row }
        sessions = merged.values.sorted { $0.updatedAt == $1.updatedAt ? $0.id < $1.id : $0.updatedAt > $1.updatedAt }
        sessionCatalogRevision += 1
    }
    func fetchSessionLibrary(query: String, scope: String, offset: Int = 0) async throws -> (rows: [SessionSummary], next: Int?, searchLimited: Bool) {
        let owner = profile, epoch = connectionEpoch
        let fields:[String:JSON] = ["profile": .string(owner), "query": .string(query), "scope": .string(scope), "offset": .number(Double(offset))]
        let response:JSON
        if let list=sessionLibraryTransport?.list { response=try await list(fields) }
        else { response=try await DesktopBridge.call("session_library",fields:fields) }
        guard owner == profile, epoch == connectionEpoch else { throw CancellationError() }
        return (importSessionCatalog(response["sessions"].array).filter { (metadata[$0.id]?.historyMode ?? .chat) == mode }, response["nextOffset"].integer, response["searchLimited"] == .bool(true))
    }
    private func importSessionCatalog(_ rows: [JSON]) -> [SessionSummary] {
        let fixtureURL = PiRuntime.root.appendingPathComponent("probe-session-ids.json")
        let fixtureIDs = Set((try? JSONDecoder().decode([String].self, from: Data(contentsOf: fixtureURL))) ?? [])
        var catalog: [SessionSummary] = []
        for row in rows {
            let id = row["id"].string, cwd = row["cwd"].string
            guard !id.isEmpty, !deletedSessionIDs.contains(id), !fixtureIDs.contains(id), ["local", "acp"].contains(row["source"].string), (row["message_count"].integer ?? 0) > 0,
                  row["hidden"] != .bool(true), !cwd.contains("/plaude-smoke-") else { continue }
            var record = metadata[id] ?? SessionMetadata(mode: .chat, cwd: cwd)
            record.cwd = cwd
            if record.companionHistoryOrigin == nil, let origin = CompanionHistoryOrigin(rawValue: row["companionHistoryOrigin"].string) {
                record.companionHistoryOrigin = origin
            }
            if record.callCharacter == nil { record.callCharacter = CompanionCallCharacter(rawValue: row["call_character"].string) }
            let title = row["title"].string
            record.backendTitle = title
            record.titleSource = row["title_source"].string
            if case .number(let seconds) = row["started_at"] { record.createdAt = seconds }
            let displayTitle = row["display_title"].string
            record.title = title.isEmpty ? String(row["preview"].string.prefix(65)) : displayTitle.isEmpty ? title : displayTitle
            if record.title?.isEmpty != false { record.title = "未命名对话" }
            if case .number(let seconds) = row["last_active"] { record.updatedAt = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: seconds)) }
            record.messageCount = row["message_count"].integer ?? record.messageCount
            let exportedInput = (row["input_tokens"].integer ?? 0) + (row["cache_read_tokens"].integer ?? 0) + (row["cache_write_tokens"].integer ?? 0)
            let exportedOutput = row["output_tokens"].integer ?? 0
            // CLI history can omit cached token lanes. Keep the more complete
            // gateway lifetime counter when it was actually observed.
            record.totalTokens = max(exportedInput + exportedOutput, record.usageCumulative?.total ?? 0)
            record.outputTokens = max(exportedOutput, record.usageCumulative?.output ?? 0)
            record.inputTokens = max(exportedInput, (record.totalTokens ?? 0) - (record.outputTokens ?? 0))
            record.model = row["model"].string
            record.pinned = row["pinned"] == .bool(true) || row["pinned"].integer == 1
            record.archived = row["archived"] == .bool(true) || row["archived"].integer == 1
            metadata[id] = record
            if sessionID == id { sessionTitle = record.title ?? sessionTitle }
            if liveConversations[id] != nil { liveConversations[id]?.title = record.title ?? title }
            catalog.append(.init(id: id, title: record.title ?? "对话", cwd: cwd, updatedAt: record.updatedAt ?? ""))
        }
        saveMetadata()
        return catalog
    }
    var currentSession: SessionSummary? {
        guard let id = sessionID else { return nil }
        return sessions.first { $0.id == id } ?? .init(id: id, title: sessionTitle, cwd: workspace, updatedAt: "")
    }
    var sidebarHistorySessions:[SessionSummary] {
        if mode == .code, codeProvider == .codex {
            return codex.threads.map { row in
                .init(id: codexSessionID(row.id), title: row.title, cwd: row.cwd, updatedAt: "")
            }
        }
        if mode == .code, codeProvider == .antigravity { return antigravitySessions }
        let visible = sessions.filter { row in
            metadata[row.id]?.mode != .duet && declaredLegacyProvider(row.id).map(canUseCodeProvider) != false
        }
        var rows = visible
        var ids=Set(rows.map(\.id))
        // Catalog pagination must not separate a worker from its conversation.
        // Only persisted little-C records provide context; deleted parents have
        // no record and are never reconstructed from a task receipt or title.
        for row in sessions {
            guard let parent=metadata[row.id]?.callParentID,!parent.isEmpty,
                  !deletedSessionIDs.contains(parent),!ids.contains(parent),
                  let record=metadata[parent],record.isCompanionHistory else { continue }
            rows.append(.init(id:parent,title:record.title ?? "小 C",cwd:record.cwd,updatedAt:record.updatedAt ?? row.updatedAt))
            ids.insert(parent)
        }
        return rows
    }
    func scheduleCurrentConversation() {
        guard !busy else { return }
        draft = "/schedule "
        composerFocusRevision += 1
    }
    func toggleSessionPin(_ session: SessionSummary) {
        let pin = metadata[session.id]?.pinned != true
        Task {
            do {
                try await updateSessionInfo(session, action: pin ? "pin" : "unpin")
            } catch { self.error = error.localizedDescription }
        }
    }
    func markSessionUnread(_ session: SessionSummary) {
        if metadata[session.id] == nil { metadata[session.id] = .init(mode: mode, cwd: session.cwd) }
        let unread = metadata[session.id]?.unread != true
        metadata[session.id]?.unread = unread; saveMetadata()
    }
    func renameSession(_ session: SessionSummary) {
        presentConfirmation(.init(title:"重命名对话",confirmLabel:"保存",field:.init(label:"对话标题",value:session.title)) { [weak self] title in
            try await self?.renameSession(session,to:title)
        })
    }
    func renameSession(_ session: SessionSummary, to value: String) async throws {
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !title.isEmpty, title.count <= 200 else { throw RPCError("请输入 1–200 个字符的标题。") }
        try await updateSessionInfo(session, action: "rename", title: title)
    }
    private func updateSessionInfo(_ session: SessionSummary, action: String, title: String = "") async throws {
        let owner = profile, epoch = connectionEpoch, id = session.id
        guard !libraryWorking, !deletedSessionIDs.contains(id) else { throw RPCError("对话已变化，请刷新后重试。") }
        let reply = try await DesktopBridge.call("session_library", fields: [
            "profile": .string(owner), "action": .string(action), "ids": .array([.string(id)]), "title": .string(title)])
        guard profile == owner, connectionEpoch == epoch, !deletedSessionIDs.contains(id) else { throw CancellationError() }
        guard let result = reply["results"].array.first, result["id"].string == id, result["success"] == .bool(true)
        else { throw RPCError("Pi 未确认对话更改，请刷新后重试。") }
        if action == "rename" {
            metadata[id]?.title = title
            metadata[id]?.backendTitle = title
            if sessionID == id { sessionTitle = title }
            liveConversations[id]?.title = title
        } else { metadata[id]?.pinned = action == "pin" }
        saveMetadata()
        await refreshSessions()
    }
    func sidebarSettings() -> [String: Any] { sidebarSettings(for: mode) }
    private func sidebarSettings(for workspaceMode: WorkspaceMode) -> [String: Any] {
        let defaults: [String: Any] = ["type":"all", "status":"active", "activity":0, "group":workspaceMode == .code ? "project" : "none", "sort":"recency"]
        let saved = self.defaults.dictionary(forKey: "sidebarSettings." + workspaceMode.rawValue) ?? [:]
        return defaults.merging(saved) { _, value in value }
    }
    func setSidebarSetting(_ key: String, value: String) {
        let allowed = ["type":["all","chat","companion","call","task","code","bot"], "status":["active","archived","all"], "activity":["0","1","3","7","30"], "group":["none","date","type","project","unread","custom"], "sort":["alpha","created","recency"]]
        let name = "sidebarSettings." + mode.rawValue
        if key == "reset" { defaults.removeObject(forKey: name) }
        else if allowed[key]?.contains(value) == true {
            var settings = sidebarSettings()
            settings[key] = key == "activity" ? Int(value) as Any : value
            defaults.set(settings, forKey: name)
        } else { return }
        sidebarSettingsRevision += 1
    }
    func setSessionGroup(_ session: SessionSummary, group: String?) {
        guard group == nil || !group!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && group!.count <= 80 else { return }
        let sections = sessionSections
        if metadata[session.id] == nil { metadata[session.id] = .init(mode: mode, cwd: session.cwd) }
        metadata[session.id]?.group = group; saveMetadata()
        if let group, !sections.contains(group) { saveSessionSections(sections + [group]) }
    }
    func createSessionGroup(_ session: SessionSummary) {
        presentConfirmation(.init(title:"新建分组",confirmLabel:"创建",field:.init(label:"分组名称",maximum:80)) { [weak self] title in
            self?.setSessionGroup(session,group:title)
        })
    }
    func toggleSessionArchive(_ session: SessionSummary) {
        let archived = metadata[session.id]?.archived != true
        Task { _ = await performSessionLibraryAction(archived ? "archive" : "unarchive", ids: [session.id]) }
    }
    func performSessionLibraryAction(_ action: String, ids: Set<String>, project: String? = nil) async -> Set<String> {
        guard !busy, !ids.isEmpty, ids.count <= 1000, ["archive", "unarchive", "move", "delete"].contains(action) else { return [] }
        if ["delete","move","archive"].contains(action),ids.contains(where: { id in
            let live=liveConversations[id]
            return id == sessionID && (isSubmitting || !permissions.isEmpty || !questions.isEmpty)
                || live?.isRunning == true || live?.isSubmitting == true || live?.permissions.isEmpty == false || live?.questions.isEmpty == false
        }) { error="请先停止所选会话的生成，再修改这些对话。";return [] }
        let owner = profile, epoch = connectionEpoch
        let deletingDuetChannel = mode == .duet ? dotThread?.channelID : nil
        libraryWorking = true; error = nil
        var succeeded = Set<String>(), deletedIDs = Set<String>(), failures: [String] = []
        do {
            if action == "delete", sessionLibraryTransport != nil {
                for id in ids.sorted() {
                    do {
                        deletedIDs.formUnion(try await deleteLibrarySession(id, owner: profile))
                        succeeded.insert(id)
                    } catch { failures.append(error.localizedDescription) }
                }
            } else {
                var fields: [String: JSON] = ["profile": .string(profile), "action": .string(action), "ids": .array(ids.sorted().map(JSON.string))]
                if let project { fields["cwd"] = .string(project) }
                let reply: JSON
                if action == "delete" { reply = try await client.deleteSessions(ids.sorted(), profile: owner) }
                else { reply = try await DesktopBridge.call("session_library", fields: fields, timeout: 60) }
                for row in reply["results"].array {
                    let id = row["id"].string
                    guard ids.contains(id) else { continue }
                    if row["success"] == .bool(true), action != "delete" || row["deletedIDs"].array == [.string(id)] {
                        succeeded.insert(id)
                        if action == "delete" { deletedIDs.insert(id) }
                    } else {
                        failures.append(row["error"].string.isEmpty ? "Pi 未确认会话操作。" : row["error"].string)
                    }
                }
            }
            guard profile == owner, connectionEpoch == epoch else { libraryWorking = false; return [] }
            if action == "delete" { evictDeletedSessions(deletedIDs) }
            else {
                for id in succeeded {
                    if action == "archive" || action == "unarchive" { metadata[id]?.archived = action == "archive" }
                    else if let project { metadata[id]?.cwd = project; metadata[id]?.originCwd = nil; if sessionID == id { workspace = project; codeOriginWorkspace = nil } }
                    loadedSessionIDs.remove(id);liveConversations.removeValue(forKey:id)
                }
            }
            if action != "delete" { companionRevision &+= 1;saveMetadata() }
        } catch { failures.append(error.localizedDescription) }
        if succeeded.count != ids.count, failures.isEmpty { failures.append("Pi 未返回所有项目的完成结果。") }
        libraryWorking = false
        if action == "delete", let id = sessionID, deletedIDs.contains(id) {
            resetDeletedActiveConversation(duetChannelID: deletingDuetChannel)
        }
        await refreshSessions()
        if !failures.isEmpty { error = "\(ids.count - succeeded.count) 项未完成：" + failures.prefix(2).joined(separator: "；") }
        return succeeded
    }
    private func deleteLibrarySession(_ id: String, owner: String) async throws -> Set<String> {
        if let sessionLibraryTransport {
            try await sessionLibraryTransport.delete(id)
            guard try await !sessionLibraryTransport.exists(id) else { throw RPCError("Pi 未确认对话已删除") }
            return [id]
        }
        let reply = try await client.deleteSessions([id], profile: owner)
        guard let result = reply["results"].array.first(where: { $0["id"].string == id }), result["success"] == .bool(true),
              result["deletedIDs"].array.contains(.string(id)) else {
            throw RPCError(reply["results"].array.first?["error"].string ?? "Pi 未确认对话已删除")
        }
        return Set(result["deletedIDs"].array.map(\.string))
    }
    @discardableResult
    func showDotCallHistory(channelID: String? = nil, focusID: String? = nil) -> Bool {
        let channel = channelID ?? dotChannel.id
        guard mode == .duet, canCreateConversation, !hasBlockingDialog, !shuttingDown,
              conversationVoice == nil, assistant != nil, dot.channels.contains(where: { $0.id == channel }) else { return false }
        page = .conversation
        dot.findOpen = false
        dot.callHistory = .init(channelID: channel, focusID: focusID)
        return true
    }

    func closeDotCallHistory() { dot.callHistory = nil }

    /// Deletion uses an immutable snapshot of exact archive thread IDs; no Pi
    /// journals, jobs, other channels, or later incoming records are affected.
    func requestCuetDeletion(channel: String, record: String? = nil) {
        guard mode == .duet, page == .conversation, dot.callHistory?.channelID == channel,
              !hasBlockingDialog, !libraryWorking, !shuttingDown,
              let assistant, let plan = assistant.deletion(channel: channel, record: record, owner: profile) else { return }
        let owner = profile
        presentConfirmation(.init(title: record == nil ? "清空通话记录" : "删除通话记录",
            message: record == nil ? "删除所选频道的所有 Cuet 通话记录，不影响会话和任务。" : "删除这次 Cuet 通话和其中的追问，不影响其他记录。",
            confirmLabel: "删除", destructive: true) { [weak self, weak assistant] _ in
                guard let self, let assistant, self.assistant === assistant, self.profile == owner,
                      self.mode == .duet, self.page == .conversation, self.dot.callHistory?.channelID == channel,
                      !self.shuttingDown, !self.libraryWorking else {
                    throw RPCError("通话记录已变化，请重新选择。")
                }
                try assistant.delete(plan)
            })
    }

    func requestCuetDeletion(channel: String, records: Set<String>, onDone: @escaping () -> Void = {}) {
        guard mode == .duet, page == .conversation, dot.callHistory?.channelID == channel,
              !records.isEmpty, !hasBlockingDialog, !libraryWorking, !shuttingDown,
              let assistant, let plan = assistant.deletion(channel: channel, records: records, owner: profile) else { return }
        let owner = profile
        presentConfirmation(.init(title: "删除通话记录",
            message: InterfaceLanguage.format("删除选中的 %d 条通话记录，不影响会话和任务。", locale: interfaceLocale, records.count),
            confirmLabel: "删除", destructive: true) { [weak self, weak assistant] _ in
                guard let self, let assistant, self.assistant === assistant, self.profile == owner,
                      self.mode == .duet, self.page == .conversation, self.dot.callHistory?.channelID == channel,
                      !self.shuttingDown, !self.libraryWorking else {
                    throw RPCError("通话记录已变化，请重新选择。")
                }
                try assistant.delete(plan)
                onDone()
            })
    }

    func requestDuetLibraryDeletion(sessions: [SessionSummary], calls: [(channel: String, record: String)], onDone: @escaping () -> Void = {}) {
        guard mode == .duet, !hasBlockingDialog, !libraryWorking, !shuttingDown else { return }
        if calls.isEmpty {
            requestSessionDeletion(sessions)
            onDone()
            return
        }
        let owner = profile
        let callPlan = assistant?.deletion(targets: calls, owner: owner)
        guard !sessions.isEmpty || callPlan != nil else { return }
        let total = sessions.count + calls.count
        let sessionIDs = Set(sessions.map(\.id))
        presentConfirmation(.init(title: sessions.isEmpty ? "删除通话记录" : "删除选中的记录",
            message: InterfaceLanguage.format("将永久删除选中的 %d 项记录，此操作无法撤销。", locale: interfaceLocale, total),
            confirmLabel: "删除", destructive: true) { [weak self, weak assistant = self.assistant] _ in
                guard let self, self.profile == owner, self.mode == .duet, !self.shuttingDown, !self.libraryWorking else {
                    throw RPCError("记录已变化，请重新选择。")
                }
                if let callPlan, let assistant, self.assistant === assistant {
                    try assistant.delete(callPlan)
                }
                if !sessionIDs.isEmpty {
                    let removed = await self.performSessionLibraryAction("delete", ids: sessionIDs)
                    if removed.count < sessionIDs.count, let err = self.error { throw RPCError(err) }
                }
                onDone()
            })
    }

    func deleteSession(_ session: SessionSummary) { requestSessionDeletion([session]) }
    func requestSessionDeletion(_ sessions: [SessionSummary]) {
        guard !sessionDeletionPending, !libraryWorking,confirmation == nil else { return }
        error=nil
        var seen = Set<String>()
        sessionDeletion = sessions.filter { !deletedSessionIDs.contains($0.id) && seen.insert($0.id).inserted }
    }
    /// Partial deletion keeps only failed IDs available for a retry.
    func confirmSessionDeletion() async -> Bool {
        guard !sessionDeletionPending, !libraryWorking, !sessionDeletion.isEmpty else { return false }
        let ids = Set(sessionDeletion.map(\.id))
        sessionDeletionPending = true
        defer { sessionDeletionPending = false }
        let deleted = await performSessionLibraryAction("delete", ids: ids)
        if !deleted.isEmpty { playInterfaceCue(.deleteArchive) }
        // A retry can only target failures, including when some deletions have
        // succeeded before a later backend request fails.
        sessionDeletion.removeAll { deleted.contains($0.id) }
        if sessionDeletion.isEmpty { composerFocusRevision += 1 }
        return sessionDeletion.isEmpty
    }
    // Old provider identifiers still decode without exposing an execution mode.
    // Only explicit protocol-test adapters can exercise the former branches.
    private let legacyCodexFixture: Bool
    private let legacyAntigravityFixture: Bool
    private func canUseCodeProvider(_ provider: CodeProvider) -> Bool {
        switch provider {
        case .pi: true
        case .codex: legacyCodexFixture
        case .antigravity: legacyAntigravityFixture
        }
    }
    private func declaredLegacyProvider(_ id: String) -> CodeProvider? {
        if id.hasPrefix("codex:") { return .codex }
        if id.hasPrefix("antigravity:") { return .antigravity }
        let provider = metadata[id]?.codeProvider
        return provider == .pi ? nil : provider
    }
    var codexMode: Bool { legacyCodexFixture && mode == .code && codeProvider == .codex }
    var canChangeCodexPermission: Bool { codexMode && !busy && !isSubmitting }
    var codexApprovalPreset: String {
        if codexApprovalPolicy == "never" { return "never" }
        return codexApprovalsReviewer == .guardianSubagent ? "guardian-approvals" : "on-request"
    }
    private var codexApprovalState: ApprovalState {
        ApprovalState(mode: codexApprovalPreset == "never" ? .off : codexApprovalPreset == "guardian-approvals" ? .smart : .manual)
    }
    var antigravityMode: Bool { legacyAntigravityFixture && mode == .code && codeProvider == .antigravity }
    var antigravityPermissionProject: String { SessionProjectPath.canonical(workspace) }
    private var antigravityPermissionDefaultsKey: String { "code.antigravity.permissions." + profile }
    private func antigravityAutoKey(_ path: String) -> String { profile + "\n" + SessionProjectPath.canonical(path) }
    var antigravityPermissionPreset: AntigravityPermissionPreset {
        antigravityPermissionPreset(in: workspace)
    }
    private func antigravityPermissionPreset(in path: String) -> AntigravityPermissionPreset {
        let value = defaults.dictionary(forKey: antigravityPermissionDefaultsKey)?[SessionProjectPath.canonical(path)] as? String
        return value.flatMap(AntigravityPermissionPreset.init(rawValue:)) ?? .standard
    }
    var antigravityAutoPermissionAvailable: Bool? { antigravityAutoProjects[antigravityAutoKey(workspace)] }
    var canChangeAntigravityPermission: Bool { antigravityMode && !busy && !isSubmitting && !antigravityPermissionProject.isEmpty }

    private func rememberAntigravityModes(_ setup: JSON, workspace: String, authoritative: Bool = false) {
        guard authoritative || !setup["configOptions"].isNull || !setup["modes"].isNull else { return }
        antigravityAutoProjects[antigravityAutoKey(workspace)] = AntigravityPermissionPreset.supportsAuto(setup)
    }
    private var antigravityApprovalState: ApprovalState {
        let mode: ApprovalMode = switch antigravityPermissionPreset {
        case .turbo: .off
        case .auto: .smart
        case .requestReview, .standard: .manual
        }
        return ApprovalState(mode: mode)
    }

    func selectCodeProvider(_ provider: CodeProvider) {
        let provider: CodeProvider = .pi
        guard mode == .code, codeProvider != provider,
              !isLoading, !isSubmitting, !isConnecting, !libraryWorking else { return }
        ClaudeUIAudio.shared.play(.modeSwitch)
        newConversation(.code, selectingProvider: provider)
        if provider == .codex {
            codexCatalogLoading = true
            Task { [weak self] in
                guard let self else { return }
                defer { if self.codeProvider == .codex { self.codexCatalogLoading = false } }
                // Both requests share one app-server handshake. Warm the
                // thread catalog while the model catalog is loading so the
                // first history click does not pay two startup round trips.
                let refresh = Task { await self.codex.refresh() }
                do {
                    let catalog = try await codex.modelCatalog()
                    guard self.codeProvider == .codex else { return }
                    models = catalog.array.map { .init(id: $0["id"].string, name: $0["title"].string,
                                                       description: $0["description"].string) }
                    codexModels = models
                    codexModelEfforts = Dictionary(uniqueKeysWithValues: catalog.array.map { ($0["id"].string, $0["efforts"].array.map(\.string)) })
                    if !self.models.contains(where: { $0.id == self.codexModelID }) { self.codexModelID = self.models.first?.id ?? "" }
                    if !self.codexEffortLevels.contains(self.codexEffort) { let value = catalog.array.first(where: { $0["id"].string == self.codexModelID })?["defaultEffort"].string ?? ""; self.codexEffort = value.isEmpty ? (self.codexEffortLevels.first ?? "medium") : value }
                    self.currentModelID = self.codexModelID
                    self.reasoning = try ReasoningState(level: self.codexEffort)
                    self.approval = self.codexApprovalState
                    modelCatalogError = nil
                } catch { if self.codeProvider == .codex { modelCatalogError = error.localizedDescription } }
                await refresh.value
                if self.codeProvider == .codex { workspaceNavigationRevision &+= 1 }
            }
        } else if provider == .antigravity {
            codexCatalogLoading = false
            Task { [weak self] in await self?.refreshAntigravityProvider() }
        } else {
            codexCatalogLoading = false
        }
    }

    func rotateCodexHomeCopy() {
        codexHomeGreeting = HomeCopy.providerGreeting(for: .codex, locale: interfaceLocale, excluding: codexHomeGreeting)
        codexHomePrompt = HomeCopy.providerPrompt(for: .codex, locale: interfaceLocale, excluding: codexHomePrompt)
    }

    func rotateAntigravityGreeting() {
        antigravityHomeGreeting = HomeCopy.providerGreeting(for: .antigravity, locale: interfaceLocale, excluding: antigravityHomeGreeting)
        antigravityHomePrompt = HomeCopy.providerPrompt(for: .antigravity, locale: interfaceLocale, excluding: antigravityHomePrompt)
    }

    func prepareCodexCatalog() async {
        guard legacyCodexFixture else { return }
        do {
            let catalog = try await codex.modelCatalog()
            let mapped = catalog.array.map { ModelChoice(id: $0["id"].string, name: $0["title"].string, description: $0["description"].string) }
            codexModels = mapped
            codexModelEfforts = Dictionary(uniqueKeysWithValues: catalog.array.map { ($0["id"].string, $0["efforts"].array.map(\.string)) })
            if codexMode { models = mapped }
        } catch {
            if codexMode { modelCatalogError = error.localizedDescription }
        }
    }

    func prepareAntigravityCatalog() async {
        guard legacyAntigravityFixture else { return }
        guard !antigravityCatalogLoading else { return }
        let owner = profile, path = codexProject
        antigravityCatalogLoading = true
        defer { antigravityCatalogLoading = false }
        let key = AntigravityACPKey(profileID: owner, botID: "bot-catalog", workspace: path)
        do {
            let setup = try await antigravity.sessionSetup(key: key)
            await antigravity.close(key: key)
            guard profile == owner else { return }
            let options = setup["configOptions"].array
            let modelOption = options.first { $0["id"].string == "model" }
            let mapped = (modelOption?["options"].array ?? []).compactMap { value -> ModelChoice? in
                let id = value["value"].string, name = value["name"].string
                guard !id.isEmpty else { return nil }
                return ModelChoice(id: id, name: name.isEmpty ? id : name, description: value["description"].string)
            }
            if !mapped.isEmpty { antigravityModels = mapped }
            let thoughtOption = options.first { $0["id"].string == "thought_level" }
            let levels = thoughtOption?["options"].array.map { $0["value"].string }.filter { !$0.isEmpty } ?? []
            if !levels.isEmpty { antigravityThoughtLevels = levels }
        } catch {
            await antigravity.close(key: key)
        }
    }

    private func codexThreadID(_ sessionID: String) -> String? {
        guard sessionID.hasPrefix("codex:") else { return nil }
        let id = String(sessionID.dropFirst("codex:".count))
        return id.isEmpty ? nil : id
    }

    private func codexSessionID(_ threadID: String) -> String { "codex:" + threadID }
    private func antigravitySessionID() -> String { "antigravity:" + UUID().uuidString }
    private func antigravityKey(_ id: String, workspace: String? = nil) -> AntigravityACPKey {
        AntigravityACPKey(profileID: profile, botID: id, workspace: workspace ?? self.workspace)
    }
    private func applyAntigravitySetup(_ setup: JSON, preservingSelection: Bool = false) {
        let options = setup["configOptions"].array
        let modelOption = options.first { $0["id"].string == "model" }
        let choices = modelOption?["options"].array ?? []
        let advertised = choices.compactMap { value -> ModelChoice? in
            let id = value["value"].string, name = value["name"].string
            guard !id.isEmpty else { return nil }
            return ModelChoice(id: id, name: name.isEmpty ? id : name, description: value["description"].string)
        }
        if !advertised.isEmpty { antigravityModels = advertised }
        if !preservingSelection || !advertised.isEmpty { models = advertised }
        let current = modelOption?["currentValue"].string ?? ""
        if !preservingSelection || !models.contains(where: { $0.id == currentModelID }) {
            currentModelID = current.isEmpty ? models.first?.id ?? "" : current
        }
        let thoughtOption = options.first { $0["id"].string == "thought_level" }
        let levels = thoughtOption?["options"].array.map { $0["value"].string }.filter { !$0.isEmpty } ?? []
        if !levels.isEmpty { antigravityThoughtLevels = levels }
        let thought = thoughtOption?["currentValue"].string ?? "medium"
        if !preservingSelection || !antigravityThoughtLevels.contains(reasoning?.level ?? "") {
            reasoning = try? ReasoningState(level: antigravityThoughtLevels.contains(thought) ? thought : antigravityThoughtLevels.first ?? "medium")
        }
        approval = antigravityApprovalState
        modelCatalogError = models.isEmpty ? "Antigravity 未返回可用模型" : nil
    }
    private func refreshAntigravityProvider() async {
        guard antigravityMode, !antigravityCatalogLoading else { return }
        let owner = profile, epoch = connectionEpoch, path = workspace
        let origin = sessionID
        let indexed = Set(antigravitySessions.map(\.id))
        let key = AntigravityACPKey(profileID: owner, botID: "catalog", workspace: path)
        antigravityCatalogLoading = true; modelCatalogError = nil
        defer { antigravityCatalogLoading = false }
        do {
            let setup = try await antigravity.sessionSetup(key: key, permissionPreset: .standard)
            if profile == owner, connectionEpoch == epoch { rememberAntigravityModes(setup, workspace: path, authoritative: true) }
            if profile == owner, connectionEpoch == epoch, antigravityMode, workspace == path,
               (sessionID == origin || sessionID == nil), !isLoading, !isRunning {
                applyAntigravitySetup(setup, preservingSelection: true)
            }
            let rows = try await antigravity.listSessions(key: key)
            await antigravity.close(key: key)
            guard profile == owner, connectionEpoch == epoch else { return }
            var idsByNativeSession: [String: String] = [:]
            for local in antigravitySessions {
                if let native = metadata[local.id]?.providerSessionID { idsByNativeSession[native] = local.id }
            }
            let remote = rows.compactMap { row -> SessionSummary? in
                let id = idsByNativeSession[row.id] ?? "antigravity:" + row.id
                guard !deletedSessionIDs.contains(id) else { return nil }
                var record = metadata[id] ?? SessionMetadata(mode: .code, cwd: row.cwd, title: row.title, codeProvider: .antigravity)
                record.cwd = row.cwd; record.title = row.title; record.updatedAt = row.updatedAt; record.providerSessionID = row.id; record.codeProvider = .antigravity
                metadata[id] = record
                return SessionSummary(id: id, title: row.title.isEmpty ? "Antigravity 对话" : row.title, cwd: row.cwd, updatedAt: row.updatedAt)
            }
            let remoteIDs = Set(remote.map(\.id))
            antigravitySessions = antigravitySessions.filter {
                !remoteIDs.contains($0.id) && !deletedSessionIDs.contains($0.id) &&
                (!indexed.contains($0.id) || metadata[$0.id]?.providerSessionID == nil || liveConversations[$0.id]?.isRunning == true)
            } + remote
            saveMetadata(); workspaceNavigationRevision &+= 1
        } catch {
            await antigravity.close(key: key)
            if profile == owner, connectionEpoch == epoch, antigravityMode, workspace == path,
               sessionID == origin || sessionID == nil { modelCatalogError = error.localizedDescription }
        }
    }

    private func transcript(from state: CodexThreadViewState, sessionID: String? = nil) -> Transcript {
        var value = Transcript()
        value.items = state.messages.map(\.transcriptItem)
        if let sessionID, let attachments = codexAttachmentContent[sessionID], !attachments.isEmpty {
            for index in value.items.indices where value.items[index].kind == .user && value.items[index].content.isEmpty {
                let text = value.items[index].text
                if let match = attachments.first(where: { key, _ in text == key || text.hasPrefix(key) || key.hasPrefix(text) }) {
                    value.items[index].content = match.value
                }
            }
        }
        return value
    }

    private func applyCodexState(_ state: CodexThreadViewState, session id: String) {
        var live = liveConversations[id] ?? LiveConversation()
        live.title = state.row.title; live.workspace = state.row.cwd; live.mode = .code
        live.transcript = transcript(from: state, sessionID: id); live.isRunning = state.running; live.loaded = true
        liveConversations[id] = live
        metadata[id] = SessionMetadata(mode: .code, cwd: state.row.cwd, title: state.row.title,
                                        updatedAt: nil, codeProvider: .codex)
        sessionID = id; sessionTitle = state.row.title; workspace = state.row.cwd
        transcript = live.transcript; isRunning = state.running; loadedSessionIDs.insert(id)
        registerWorkspaceSession(id); page = .conversation
        codexTurnIDs[id] = state.turnID
    }

    func openCodexThread(_ row: CodexThreadRow) async {
        guard legacyCodexFixture else { return }
        let summary = SessionSummary(id: codexSessionID(row.id), title: row.title, cwd: row.cwd, updatedAt: "")
        await openSession(summary, duringConnection: true)
    }

    private func openCodexSession(_ session: SessionSummary) async {
        guard let threadID = codexThreadID(session.id) else { return }
        let owner = profile
        error = nil
        // Show a previously projected turn immediately. The server read below
        // is still performed for freshness, but opening a history row no
        // longer blocks navigation on process startup or disk hydration.
        if let cached = codex.states[threadID] {
            applyCodexState(cached, session: session.id)
            isLoading = false
        } else {
            if metadata[session.id] == nil {
                metadata[session.id] = SessionMetadata(mode: .code, cwd: session.cwd, title: session.title,
                                                       updatedAt: nil, codeProvider: .codex)
            } else {
                metadata[session.id]?.mode = .code
                metadata[session.id]?.codeProvider = .codex
                if !session.title.isEmpty { metadata[session.id]?.title = session.title }
            }
            sessionID = session.id
            sessionTitle = session.title
            if !session.cwd.isEmpty && PiRuntime.isExistingDirectory(session.cwd) { workspace = session.cwd }
            transcript = Transcript()
            isRunning = false
            registerWorkspaceSession(session.id)
            page = .conversation
            isLoading = true
        }
        defer { if profile == owner { isLoading = false } }
        do {
            let state = try await codex.load(threadID)
            guard profile == owner, mode == .code, codeProvider == .codex else { return }
            applyCodexState(state, session: session.id)
        } catch { if profile == owner { self.error = error.localizedDescription } }
    }

    /// Explicit UI intent only; automatic recovery and background routing stay silent.
    func requestNewConversation(_ target: WorkspaceMode? = nil) {
        guard canCreateConversation, !hasBlockingDialog else { return }
        let next = target ?? mode
        if next == .duet, mode == .duet { newDotConversation(); return }
        if next == mode, page == (next == .bot ? .botHome : .conversation) { playInterfaceCue(.softTap) }
        newConversation(target)
    }

    func newConversation(_ newMode: WorkspaceMode? = nil, selectingProvider provider: CodeProvider? = nil, dotTarget: DotThread? = nil) {
        guard canCreateConversation, provider.map(canUseCodeProvider) != false else { return }
        conversationVoice?.end()
        conversationSendMotion.invalidate()
        if antigravityHistoryNavigation != nil {
            antigravityHistoryNavigation = nil
            isLoading = false
        }
        if newMode == .duet, mode == .bot {
            if let room = botRoomID { dot.botOrigin = .room(room) }
            else if let bot = activeBot { dot.botOrigin = .coworker(bot.id, session: bot.sessionID) }
            else { dot.botOrigin = .page(page) }
        }
        if newMode == .duet, mode == .chat {
            dot.returnChat = currentSession
            dot.chatDraft = sessionID == nil ? currentPrompt : nil
        }
        if sessionID == nil && botRoomID == nil && mode != .duet { quoteDrafts[composerQuoteKey] = [] }
        if let room = botRoomID {
            botRoomDrafts[room] = (draft, attachments, artifactDraftInsertion)
            botRoomPreviewStates[room] = (previewFile, previewExpanded)
        }
        botRoomID = nil
        pendingCodeSection = nil
        codePaneSessionIDs = []
        parkCurrentConversation()
        pendingComposerRevision = UUID().uuidString
        if mode == .duet { dot.findOpen = false; dot.callHistory = nil }
        dot.pending = dotTarget
        if let provider {
            codeProvider = provider
            models = []
            currentModelID = ""
            approval = nil
        }
        nativeMenuDepth = 0
        if mode == .code, let origin = codeOriginWorkspace { workspace = origin }
        showModelPicker = false; showEffortPicker = false; showApprovalPicker = false; modelCatalogError = nil; approvalError = nil; planning = false
        homeSuggestion = nil; draftPreview = nil; showChatActivity = false
        reasoning = nil; reasoningError = nil
        if let newMode {
            mode = newMode
            if newMode != .code { codeProvider = .pi }
        }
        // Original chat does not require a project. A new chat uses the hidden scratch directory.
        if mode != .code {
            try? PiRuntime.prepareDirectories()
            workspace = PiRuntime.workspace.path
            defaults.set(workspace, forKey: "workspace")
        }
        homeGreeting = HomeCopy.greeting(code: mode == .code, locale: interfaceLocale, excluding: homeGreeting)
        homePrompt = HomeCopy.prompt(code: mode == .code, locale: interfaceLocale, excluding: homePrompt)
        if mode == .code {
            if codeProvider == .codex { rotateCodexHomeCopy() }
            else if codeProvider == .antigravity { rotateAntigravityGreeting() }
        }
        if newMode == nil { playInterfaceCue(.newConversation) }
        editingUserID = nil; editingMessageText = ""
        page = mode == .bot ? .botHome : .conversation
        approval = nil; piThoughtLevels = []
        sessionID = nil; sessionTitle = mode == .code ? "New code session" : "New chat"
        desktopState = .null; toolPresentations = [:]; showContextUsage = false
        defaults.removeObject(forKey: "lastSession.\(profile)")
        queuedPrompts = []; interruptForQueuedPrompt = false; keepCodeAwake = false; codeUseWorktree = false; codeAdditionalFolders = []; codeOriginWorkspace = nil; lastTurnUsage = nil
        transcript = Transcript(); seenDeliverableIDs = []; questions = []; submittedQuestionBatches = [:]; questionAnswers = [:]; attachments = []; draft = ""; error = nil; resetArtifactPreview(); lastStopReason = ""
        showInspector = false; showCodeChanges = false; showCodeTerminal = false; showCodeEnvironment = false; showCodeSubagents = false; codeExpandedPane = nil; turnStartedAt = nil; lastCompletedAt = nil
        isRunning = false; isCancelling = false
        if codexMode {
            currentModelID = codexModelID
            reasoning = try? ReasoningState(level: codexEffort)
            approval = codexApprovalState
        } else if antigravityMode {
            if models.isEmpty, !antigravityModels.isEmpty { models = antigravityModels }
            currentModelID = models.first(where: { $0.id == currentModelID })?.id ?? models.first?.id ?? ""
            let level = antigravityThoughtLevels.contains(reasoning?.level ?? "") ? reasoning?.level ?? "" : antigravityThoughtLevels.first ?? "medium"
            reasoning = try? ReasoningState(level: level)
            approval = antigravityApprovalState
        } else {
            currentModelID = PlaudeEdition.isPublic ? publicChatModelID :
                (rememberedPiModel(for: mode, owner: profile)
                 ?? models.first { $0.id == configuredProvider + ":" + configuredModel }?.id ?? "")
        }
        commands = []
        permissions = []
        if mode == .duet, dotTarget?.task == nil {
            let destination = dotTarget?.channelID ?? DotChannel.main.id
            restorePrompt(dot.drafts.removeValue(forKey: destination))
        }
    }
    func switchMode(_ newMode: WorkspaceMode) {
        guard !isLoading, !isSubmitting, !isConnecting, mode != newMode else { return }
        sessionGroup = nil; sessionListFilter = .all; searchText = ""; botPeekID = nil; botPeekError = nil
        let previous = mode
        newConversation(newMode)
        guard mode == newMode else { return }
        scheduledTasks.configure(profile: profile)
        if newMode == .chat && (previous == .duet || dot.returnChat != nil || dot.chatDraft != nil) {
            if let row = dot.returnChat, !deletedSessionIDs.contains(row.id) { resumeDotDestination(row, in: .chat) }
            else { restorePrompt(dot.chatDraft) }
            dot.returnChat = nil
            dot.chatDraft = nil
        }
        let origin = previous == .duet ? dot.botOrigin : nil
        if previous == .duet { dot.botOrigin = nil }
        if newMode == .bot {
            page = .botHome
            switch origin {
            case .room(let id) where botRooms.contains(where: { $0.id == id }):
                openBotRoom(id)
            case .coworker(let id, let session):
                let owner = profile
                Task {
                    guard profile == owner, mode == .bot, page == .botHome, sessionID == nil,
                          activeCoworkers.contains(where: { $0.id == id && $0.sessionID == session }) else { return }
                    await openBot(id)
                }
            case .page(let saved) where saved == .botTeam || saved == .botTasks:
                page = saved
            default: break
            }
            Task { await refreshBotTeam() }
        }
    }
    func openSession(_ session: SessionSummary, duringConnection: Bool = false) async {
        guard !deletedSessionIDs.contains(session.id) else { return }
        guard declaredLegacyProvider(session.id).map(canUseCodeProvider) != false else { return }
        guard (isConnected || duringConnection) else { return }
        if metadata[session.id]?.mode == .duet, metadata[session.id]?.dot?.profile != profile { return }
        if mode == .duet {
            dot.callHistory = nil
            if sessionID != session.id { dot.findOpen = false }
        }
        // A session carries its execution provider independently from the
        // currently visible Code tab. Sync that identity before the first
        // render, otherwise opening a Codex history row while Pi is
        // selected leaves the header and composer pointed at Pi.
        let sessionProvider: CodeProvider? = {
            if codexThreadID(session.id) != nil { return .codex }
            if session.id.hasPrefix("antigravity:") { return .antigravity }
            guard metadata[session.id]?.mode == .code else { return nil }
            return metadata[session.id]?.codeProvider ?? .pi
        }()
        let isCodeSession = codexThreadID(session.id) != nil || session.id.hasPrefix("antigravity:") || metadata[session.id]?.mode == .code
        if isCodeSession, let sessionProvider {
            mode = .code
            if codeProvider != sessionProvider { codeProvider = sessionProvider }
        }
        if mode == .code, codeProvider == .antigravity, session.id.hasPrefix("antigravity:") {
            if sessionID == session.id, loadedSessionIDs.contains(session.id) {
                registerWorkspaceSession(session.id); page = .conversation
                return
            }
            guard !isLoading, !isSubmitting, !isConnecting || duringConnection else { return }
            if sessionID?.hasPrefix("antigravity:") == true { parkCurrentConversation() }
            if let live = liveConversations[session.id], live.loaded {
                show(live, id: session.id)
                registerWorkspaceSession(session.id)
                return
            }
            let navigation = UUID()
            antigravityHistoryNavigation = navigation
            defer {
                if antigravityHistoryNavigation == navigation {
                    antigravityHistoryNavigation = nil
                    isLoading = false
                }
            }
            sessionID = session.id; sessionTitle = session.title; workspace = session.cwd
            transcript = Transcript(); isLoading = true; error = nil
            let saved = liveConversations[session.id]
            draft = saved?.draft ?? ""; artifactDraftInsertion = saved?.artifactDraftInsertion
            attachments = saved?.attachments ?? []
            editingUserID = nil; editingMessageText = ""; lastTurnUsage = nil
            permissions = []; questions = []; questionAnswers = [:]; submittedQuestionBatches = [:]
            isRunning = false; isCancelling = false; turnStartedAt = nil; lastCompletedAt = nil
            toolPresentations = [:]; resetArtifactPreview()
            registerWorkspaceSession(session.id); page = .conversation
            let owner = profile, epoch = connectionEpoch
            let events = AsyncStream<JSON>.makeStream()
            let replay = Task { @MainActor in
                var restored = Transcript()
                for await update in events.stream { restored.applyAntigravity(update) }
                restored.endTurn()
                return restored
            }
            defer { events.continuation.finish(); replay.cancel() }
            do {
                let key = antigravityKey(session.id, workspace: session.cwd)
                let result = try await antigravity.loadSession(key: key, sessionID: metadata[session.id]?.providerSessionID ?? String(session.id.dropFirst("antigravity:".count)),
                                                              permissionPreset: antigravityPermissionPreset) { event in
                    if event.method == "session/update" { events.continuation.yield(event.params["update"]) }
                }
                events.continuation.finish()
                let restored = await replay.value
                guard profile == owner, connectionEpoch == epoch, sessionID == session.id, antigravityHistoryNavigation == navigation else { return }
                transcript = restored
                loadedSessionIDs.insert(session.id)
                rememberAntigravityModes(result.response, workspace: session.cwd)
                if !result.response["models"].isNull || !result.response["configOptions"].isNull { applyAntigravitySetup(result.response) }
                parkCurrentConversation()
                startAntigravityContinuationIfNeeded(session.id, workspace: session.cwd)
            } catch {
                guard profile == owner, connectionEpoch == epoch, sessionID == session.id, antigravityHistoryNavigation == navigation else { return }
                self.error = error.localizedDescription
            }
            return
        }
        if mode == .code, codeProvider == .codex, codexThreadID(session.id) != nil {
            await openCodexSession(session)
            return
        }
        if botRoomID != nil, isLoading || isSubmitting || isConnecting && !duringConnection { return }
        let owner = profile, epoch = connectionEpoch
        if let room = botRoomID {
            botRoomDrafts[room] = (draft, attachments, artifactDraftInsertion)
            botRoomPreviewStates[room] = (previewFile, previewExpanded)
        }
        botRoomID = nil
        pendingCodeSection = nil
        // Already showing this conversation: return to it even while its turn is running.
        if sessionID == session.id, loadedSessionIDs.contains(session.id) || !transcript.items.isEmpty {
            registerWorkspaceSession(session.id)
            page = .conversation
            seedBotChatModelFromOpenSession()
            return
        }
        // Do not interrupt a load or the moment a prompt is being submitted.
        guard !isLoading, !isSubmitting, !isConnecting || duringConnection else { return }
        let previous = sessionID
        defer {
            if profile == owner, connectionEpoch == epoch, mode == .code, sessionID == session.id, !codePaneSessionIDs.isEmpty, !codePaneSessionIDs.contains(session.id),
               let previous, let index = codePaneSessionIDs.firstIndex(of: previous) { codePaneSessionIDs[index] = session.id }
        }
        parkCurrentConversation()
        if let live = liveConversations[session.id], live.loaded {
            show(live, id: session.id)
            registerWorkspaceSession(session.id)
            seedBotChatModelFromOpenSession()
            return
        }
        resetArtifactPreview()
        isLoading = true; error = nil; reasoning = nil; reasoningError = nil; approval = nil; approvalError = nil; desktopState = .null; editingUserID = nil; editingMessageText = ""; transcript = Transcript(); draft = ""; attachments = []; showApprovalPicker = false; homeSuggestion = nil; draftPreview = nil
        showModelPicker = false; showEffortPicker = false; showContextUsage = false
        page = .conversation
        sessionID = session.id; sessionTitle = session.title; toolPresentations = [:]
        questions = []; submittedQuestionBatches = [:]; lastCompletedAt = nil; questionAnswers = defaults.dictionary(forKey: "questionAnswers." + session.id) as? [String: [String: String]] ?? [:]
        permissions = []
        isRunning = false; isCancelling = false; isSubmitting = false
        defaults.set(session.id, forKey: "lastSession.\(profile)")
        if metadata[session.id] != nil { metadata[session.id]?.unread = false; saveMetadata() }
        mode = metadata[session.id]?.mode ?? .chat
        planning = metadata[session.id]?.planning ?? false
        queuedPrompts = []; keepCodeAwake = false; codeUseWorktree = false; codeAdditionalFolders = metadata[session.id]?.additionalFolders ?? []; codeOriginWorkspace = metadata[session.id]?.originCwd; lastTurnUsage = nil
        let requestedWorkspace = session.cwd.isEmpty ? (metadata[session.id]?.cwd ?? workspace) : session.cwd
        if PiRuntime.isExistingDirectory(requestedWorkspace) { workspace = requestedWorkspace }
        else {
            _ = adoptUsableWorkspace(missing: requestedWorkspace, notice: false)
            if !requestedWorkspace.isEmpty && requestedWorkspace != workspace {
                error = "这段对话的工作目录已不存在（\(requestedWorkspace)），已改用当前目录。"
            }
        }
        let keptDraft = liveConversations[session.id]?.draft ?? ""
        let keptInsertion = liveConversations[session.id]?.artifactDraftInsertion
        let keptAttachments = liveConversations[session.id]?.attachments ?? []
        loadingTranscript = Transcript()
        defer { if profile == owner, connectionEpoch == epoch, sessionID == session.id { isLoading = false } }
        do {
            let style = metadata[session.id]?.isCompanionHistory == true ? "call" : ""
            let response = try await client.request("session/load", params: ["sessionId": .string(session.id), "cwd": .string(adoptUsableWorkspace()), "mcpServers": .array([]), "_meta": .object(["plaude": .object(["companionStyle": .string(style)])])])
            guard profile == owner, connectionEpoch == epoch, sessionID == session.id else { return }
            if response.isNull {
                if recoverEmptyDuetSession(session.id) { return }
                throw RPCError("Pi could not restore this session")
            }
            transcript = loadingTranscript ?? Transcript(); loadingTranscript = nil
            applySessionState(response); loadedSessionIDs.insert(session.id); transcript.endTurn()
            let restoredDeliverables = collectArtifacts()
            draft = keptDraft; artifactDraftInsertion = keptInsertion; attachments = keptAttachments
            if transcript.contextSize == 0, let report = lastContextReport, let maximum = report["context_max"].integer, maximum > 0 {
                transcript.apply(.object(["sessionUpdate": .string("usage_update"), "used": report["context_used"], "size": .number(Double(maximum))]))
            }
            seenDeliverableIDs = restoredDeliverables
            if let times = metadata[session.id]?.userTimes {
                let users = transcript.items.indices.filter { transcript.items[$0].kind == .user }
                for (index, seconds) in zip(users, times) { transcript.items[index].timestamp = Date(timeIntervalSince1970: seconds) }
            }
            recordSession()
            registerWorkspaceSession(session.id)
            parkCurrentConversation()
            seedBotChatModelFromOpenSession()
            Task { [weak self] in
                guard let self, self.profile == owner, self.connectionEpoch == epoch, self.sessionID == session.id else { return }
                await self.refreshDesktopState()
            }
        } catch {
            guard profile == owner, connectionEpoch == epoch, sessionID == session.id else { return }
            loadingTranscript = nil
            self.error = PiRuntime.sessionStartFailure(error.localizedDescription, workspace: workspace) ?? error.localizedDescription
            if let previous, previous != session.id, let live = liveConversations[previous], live.loaded {
                show(live, id: previous)
            }
        }
    }
    /// Pi allocates an ID before it creates the journal. Merely opening a model
    /// picker or call can leave an empty channel pointer across a restart.
    /// Only a definitive locate miss can retire it. Never discard a populated
    /// channel, a task or a failed transport, or reinterpret Cuet rows as Pi history.
    private func recoverEmptyDuetSession(_ id: String) -> Bool {
        guard sessionID == id, mode == .duet, let record = metadata[id],
              let thread = record.dot, thread.profile == profile, thread.task == nil,
              record.isUnsubmittedDuetSession, !loadedSessionIDs.contains(id),
              !sessions.contains(where: { $0.id == id }), transcript.items.isEmpty,
              loadingTranscript?.items.isEmpty != false,
              liveConversations[id]?.loaded != true else { return false }
        let previous = liveConversations.removeValue(forKey: id)
        let input = currentPrompt
        loadingTranscript = nil
        dot.pending = thread
        sessionID = nil
        sessionTitle = "New chat"
        metadata.removeValue(forKey: id)
        saveMetadata()
        if defaults.string(forKey: "lastSession.\(profile)") == id {
            defaults.removeObject(forKey: "lastSession.\(profile)")
        }
        if !input.text.isEmpty || !input.files.isEmpty || !input.quotes.isEmpty || input.artifactDraftInsertion != nil {
            restorePrompt(input)
        } else if let previous, !previous.draft.isEmpty || !previous.attachments.isEmpty || previous.artifactDraftInsertion != nil {
            draft = previous.draft
            attachments = previous.attachments
            artifactDraftInsertion = previous.artifactDraftInsertion
        } else {
            restorePrompt(dot.drafts.removeValue(forKey: thread.channelID))
        }
        error = nil
        isLoading = false
        return true
    }
    private func parkCurrentConversation() {
        if mode == .duet, sessionID == nil, dotThread?.task == nil {
            let key = dotChannel.id
            dot.drafts[key] = hasComposerPayload || !composerQuotes.isEmpty ? currentPrompt : nil
            quoteDrafts[composerQuoteKey] = []
        }
        guard let id = sessionID,!deletedSessionIDs.contains(id) else { return }
        var live = liveConversations[id] ?? LiveConversation()
        live.transcript = transcript
        live.title = sessionTitle
        live.draft = draft; live.artifactDraftInsertion = artifactDraftInsertion
        live.attachments = attachments
        live.questions = questions
        live.questionAnswers = questionAnswers
        live.submittedQuestionBatches = submittedQuestionBatches
        live.desktopState = desktopState
        live.presentations = toolPresentations
        live.reasoning = reasoning
        live.approval = approval
        live.seenDeliverableIDs = seenDeliverableIDs
        live.previewFile = previewFile
        live.previewExpanded = previewExpanded
        live.previewProfile = profile
        live.isRunning = isRunning
        live.isSubmitting = isSubmitting
        live.isCancelling = isCancelling
        live.turnStartedAt = turnStartedAt
        live.lastCompletedAt = lastCompletedAt
        live.lastStopReason = lastStopReason
        live.lastTurnUsage = lastTurnUsage
        live.queuedPrompts = queuedPrompts
        live.planning = planning
        live.workspace = workspace
        live.mode = mode
        live.commands = commands
        live.permissions = permissions
        live.modelID = currentModelID
        live.models = models
        live.loaded = loadedSessionIDs.contains(id) || !transcript.items.isEmpty
        liveConversations[id] = live
    }
    private func show(_ live: LiveConversation, id: String) {
        sessionID = id
        sessionTitle = live.title.isEmpty ? (metadata[id]?.title ?? "对话") : live.title
        transcript = live.transcript
        draft = live.draft; artifactDraftInsertion = live.artifactDraftInsertion
        attachments = live.attachments
        questions = live.questions
        questionAnswers = live.questionAnswers
        submittedQuestionBatches = live.submittedQuestionBatches
        desktopState = live.desktopState
        toolPresentations = live.presentations
        reasoning = live.reasoning
        approval = codexMode || antigravityMode ? live.approval : (try? client.approvalState(sessionID: id)) ?? live.approval
        seenDeliverableIDs = live.seenDeliverableIDs
        isRunning = live.isRunning
        isSubmitting = live.isSubmitting
        isCancelling = live.isCancelling
        turnStartedAt = live.turnStartedAt
        lastCompletedAt = live.lastCompletedAt
        lastStopReason = live.lastStopReason
        lastTurnUsage = live.lastTurnUsage
        queuedPrompts = live.queuedPrompts
        planning = live.planning
        if !live.workspace.isEmpty, PiRuntime.isExistingDirectory(live.workspace) { workspace = live.workspace }
        mode = live.mode
        if live.mode == .code { codeProvider = codeProviderForSession(id) }
        previewFile = live.previewProfile == profile ? live.previewFile.flatMap { LocalArtifact(url: $0.url) } : nil
        previewExpanded = previewFile != nil && live.previewExpanded
        showArtifacts = false
        commands = live.commands
        permissions = live.permissions
        if !live.models.isEmpty { models = live.models; currentModelID = live.modelID }
        error = nil
        page = .conversation
        defaults.set(id, forKey: "lastSession.\(profile)")
        if metadata[id] != nil { metadata[id]?.unread = false; saveMetadata() }
    }
    private func applyToConversation(_ id: String, _ body: (inout Transcript) -> Void) {
        guard !deletedSessionIDs.contains(id) else { return }
        if sessionID == id {
            body(&transcript)
            liveConversations[id]?.transcript = transcript
        } else if var live = liveConversations[id] {
            body(&live.transcript)
            liveConversations[id] = live
        }
        syncBotCallConversation(id)
    }
    private func finishTurn(_ id: String) {
        if sessionID == id {
            isLoading = false; isSubmitting = false; isRunning = false; isCancelling = false
            for question in questions { try? client.answerQuestion(id: question.request.rpcID, result: question.request.result(answer: nil)) }
            questions = []
            for permission in permissions where permission.antigravityOwner == nil { try? client.permission(id: permission.rpcID, optionID: nil) }
            permissions = []
            parkCurrentConversation()
        } else if var live = liveConversations[id] {
            live.isRunning = false; live.isSubmitting = false; live.isCancelling = false
            for question in live.questions { try? client.answerQuestion(id: question.request.rpcID, result: question.request.result(answer: nil)) }
            live.questions = []
            for permission in live.permissions where permission.antigravityOwner == nil { try? client.permission(id: permission.rpcID, optionID: nil) }
            live.permissions = []
            liveConversations[id] = live
        }
        syncBotCallConversation(id)
        if metadata[id]?.botVoiceLifetime == nil && metadata[id]?.isCompanionHistory != true { collectArtifacts(in: id) }
        if let waiters = companionSettlementWaiters.removeValue(forKey: id) {
            for waiter in waiters.values { waiter.finish() }
        }
    }
    private func ensureSession(initialModelID: String? = nil) async throws -> String {
        try? PiRuntime.prepareDirectories()
        if mode != .code, !PiRuntime.isUserProject(workspace) {
            workspace = PiRuntime.workspace.path
        }
        _ = adoptUsableWorkspace()
        if let id = sessionID {
            if !loadedSessionIDs.contains(id) {
                transcript = Transcript()
                let response = try await client.request("session/load", params: ["sessionId": .string(id), "cwd": .string(adoptUsableWorkspace()), "mcpServers": .array([])])
                guard !response.isNull else { throw RPCError("Session no longer exists") }
                applySessionState(response); loadedSessionIDs.insert(id); transcript.endTurn()
            }
            return id
        }
        let epoch = connectionEpoch, owner = profile, originMode = mode, originProvider = codeProvider
        let originalDraft = composerQuoteKey
        func ownsDraft() -> Bool {
            connectionEpoch == epoch && profile == owner && sessionID == nil &&
                mode == originMode && codeProvider == originProvider && composerQuoteKey == originalDraft && !Task.isCancelled
        }
        if mode == .code, codeUseWorktree, codeOriginWorkspace == nil {
            companionOperation = .carrying
            defer { companionOperation = nil }
            let root = workspace
            let destination = PiRuntime.root.appendingPathComponent("CodeWorktrees/" + UUID().uuidString + "/" + workspaceName)
            let isolated = try await Task.detached { try CodeWorktree.create(root: root, destination: destination) }.value
            guard ownsDraft() else { throw CancellationError() }
            codeOriginWorkspace = root; workspace = isolated; codeUseWorktree = false
        }
        var params: [String: JSON] = ["cwd": .string(adoptUsableWorkspace()), "mcpServers": .array([])]
        if mode == .duet, dotThread?.task == nil, assistant != nil { params["_plaudeDuetChannel"] = .bool(true) }
        let preferred = initialModelID ?? (originMode == .code && originProvider != .pi
            ? nil : rememberedPiModel(for: originMode, owner: owner))
        let response: JSON
        if let preferred {
            params["_meta"] = .object(["plaude": .object(["modelId": .string(preferred)])])
            response = try await companionRequest("session/new", params: params, timeout: 120)
        } else {
            response = try await client.request("session/new", params: params)
        }
        guard ownsDraft() else { throw CancellationError() }
        let id = response["sessionId"].string
        guard !id.isEmpty else { throw RPCError("Pi returned no session ID") }
        if let preferred {
            let confirmed = response["_meta"]["plaude"]["modelId"].string
            guard confirmed == preferred, response["models"]["currentModelId"].string == preferred else {
                throw RPCError(RPCError.modelResolutionMessage, data: .object(["code": .string("model_resolution_failed")]))
            }
        }
        if let selected = approval?.mode, !codexMode, !antigravityMode {
            _ = try client.approvalState(sessionID: id, setting: selected)
        }
        // Voice and model selection can create a session without submitting
        // the draft. Move its quotes along with the editor's new identity.
        if !quoteDrafts[originalDraft].isEmpty {
            quoteDrafts[id] = quoteDrafts[originalDraft]
            quoteDrafts[originalDraft] = []
        }
        conversationVoice?.bindNewSession(id)
        let draftApproval = approval?.mode
        let thread: DotThread? = mode == .duet ? dot.pending ?? .init(profile: profile, channelID: DotChannel.main.id) : nil
        metadata[id] = SessionMetadata(mode: mode, cwd: workspace, dot: thread, originCwd: codeOriginWorkspace, group: mode == .code ? pendingCodeSection:nil)
        if let draftApproval { rememberDuetApproval(draftApproval, session: id) }
        sessionID = id; loadedSessionIDs.insert(id); applySessionState(response)
        defaults.set(id, forKey: "lastSession.\(profile)")
        if let thread, thread.task == nil { dot.drafts[thread.channelID] = nil }
        pendingCodeSection = nil; saveMetadata()
        registerWorkspaceSession(id)
        // Native execution already owns these settings. Query them when opening
        // their pickers, rather than holding the first user prompt for two RPCs.
        return id
    }
    func prepareSession() async {
        guard isConnected, !busy, sessionID == nil else { return }
        isLoading = true
        defer { isLoading = false }
        do { _ = try await ensureSession() } catch { self.error = PiRuntime.sessionStartFailure(error.localizedDescription, workspace: workspace) ?? error.localizedDescription }
    }
    func prepareModelPicker() async {
        guard !busy, mode != .bot else { return }
        if codexMode {
            modelCatalogError = nil; isLoading = true
            defer { isLoading = false }
            do {
                let catalog = try await codex.modelCatalog()
                models = catalog.array.map { .init(id: $0["id"].string, name: $0["title"].string, description: $0["description"].string) }
                codexModelEfforts = Dictionary(uniqueKeysWithValues: catalog.array.map { ($0["id"].string, $0["efforts"].array.map(\.string)) })
                if !models.contains(where: { $0.id == codexModelID }) { codexModelID = models.first?.id ?? "" }
                if !codexEffortLevels.contains(codexEffort) { let value = catalog.array.first(where: { $0["id"].string == codexModelID })?["defaultEffort"].string ?? ""; codexEffort = value.isEmpty ? (codexEffortLevels.first ?? "medium") : value }
                currentModelID = codexModelID
            } catch { modelCatalogError = error.localizedDescription }
            return
        }
        if antigravityMode { await refreshAntigravityProvider(); return }
        guard isConnected else { modelCatalogError = "Pi 尚未连接，请在设置中重新连接。"; return }
        let owner = profile, epoch = connectionEpoch, origin = sessionID
        let originMode = mode, originProvider = codeProvider, configuration = modelConfigurationRevision
        func isCurrent() -> Bool {
            connectionEpoch == epoch && profile == owner && sessionID == origin &&
                mode == originMode && codeProvider == originProvider && modelConfigurationRevision == configuration && !Task.isCancelled
        }
        modelCatalogError = nil
        isLoading = true
        defer { if connectionEpoch == epoch { isLoading = false } }
        do {
            if let origin, !loadedSessionIDs.contains(origin) { _ = try await ensureSession() }
            guard isCurrent() else { return }
            let catalog = try await companionRequest("_plaude/model_catalog",
                params: origin.map { ["sessionId": .string($0)] } ?? [:], timeout: 20)
            guard isCurrent() else { return }
            models = catalog["availableModels"].array.map(ModelChoice.init)
            if PlaudeEdition.isPublic {
                companionPickerModels = models
                currentModelID = models.contains(where: { $0.id == publicChatModelID }) ? publicChatModelID : ""
            } else {
                currentModelID = (origin == nil ? rememberedPiModel(for: originMode, owner: owner) : nil)
                    ?? catalog["currentModelId"].string
            }
            if models.isEmpty { modelCatalogError = "Pi 暂未返回可用模型" }
            else if origin == nil, let remembered = rememberedPiModel(for: originMode, owner: owner),
                    !models.contains(where: { $0.id == remembered }) {
                modelCatalogError = RPCError.modelResolutionMessage
            }
        }
        catch { if isCurrent() { modelCatalogError = error.localizedDescription } }
    }
    func prepareEffortPicker() async {
        guard !busy else { return }
        if codexMode {
            reasoningError = nil
            do { reasoning = try ReasoningState(level: codexEffort) }
            catch { reasoningError = error.localizedDescription }
            return
        }
        if antigravityMode {
            reasoningError = nil
            if reasoning == nil {
                reasoning = try? ReasoningState(level: antigravityThoughtLevels.first ?? "medium")
            }
            return
        }
        guard isConnected else { reasoningError = "Pi 尚未连接，请重新连接后重试。"; return }
        let owner = sessionID, epoch = connectionEpoch, origin = mode, model = currentModelID
        func valid() -> Bool {
            sessionID == owner && connectionEpoch == epoch && origin == mode && model == currentModelID && !Task.isCancelled
        }
        reasoningError = nil
        do {
            let state = try await client.thinkingState(sessionID: owner ?? "")
            guard valid() else { return }
            piThoughtLevels = state.levels
            reasoning = state.current
        } catch { if valid() { reasoningError = error.localizedDescription } }
    }
    private var workspaceInkPending: (session: String, turn: String)?

    func playInterfaceCue(_ cue: ClaudeUICue) {
        guard !isStarting, !shuttingDown, !isDictating, !companionInCall,
              !hasActiveMobileCall, conversationVoice == nil, botVoice?.active != true else { return }
        ClaudeUIAudio.shared.play(cue)
    }

    private func playDeliveryChange(_ previous: [JSON], _ current: [JSON]) {
        guard mode == .bot, !previous.isEmpty else { return }
        let pending = Set(previous.filter { BotActivityEntry.inProgress($0["status"].string) }.map { $0["id"].string })
        if current.contains(where: { pending.contains($0["id"].string) && ["succeeded", "settled", "completed"].contains($0["status"].string) }) {
            playInterfaceCue(.settled)
        }
    }
    private func isInteractiveDuetPermissionSession(_ id: String) -> Bool {
        guard let row = metadata[id], row.mode == .duet, let thread = row.dot else { return false }
        return thread.profile == profile && thread.task == nil && thread.cuetJobID == nil
    }
    private func duetApprovalKey(_ id: String) -> String { "duetInteractiveApproval.\(profile).\(id)" }
    private func rememberDuetApproval(_ mode: ApprovalMode, session id: String) {
        guard isInteractiveDuetPermissionSession(id) else { return }
        defaults.set(mode.rawValue, forKey: duetApprovalKey(id))
    }
    var duetInteractiveApprovalPicker: Bool {
        guard mode == .duet else { return false }
        if let id = sessionID { return isInteractiveDuetPermissionSession(id) }
        return dotThread?.task == nil
    }
    var displayedPiApprovalMode: ApprovalMode {
        approval?.mode ?? ApprovalMode.interactiveDefault(duet: duetInteractiveApprovalPicker)
    }

    func prepareApprovalPicker() async {
        guard !busy else { return }
        if codexMode {
            approvalError = nil
            approval = codexApprovalState
            return
        }
        if antigravityMode {
            approvalError = nil
            approval = antigravityApprovalState
            if antigravityAutoPermissionAvailable == nil { await refreshAntigravityProvider() }
            return
        }
        guard isConnected else { approvalError = "Pi 尚未连接，请重新连接后重试。"; return }
        // Opening the menu must never start a worker, create a worktree,
        // or disable the composer while waiting for a remote acknowledgement.
        approvalError = nil
        if let id = sessionID {
            do { approval = try client.approvalState(sessionID: id) }
            catch { approvalError = error.localizedDescription }
        } else if approval == nil { approval = ApprovalState(mode: displayedPiApprovalMode) }
    }
    func selectPlanning() {
        guard !busy, isConnected else { return }
        planning = true; showApprovalPicker = false; recordSession()
        composerFocusRevision += 1
    }
    func selectReasoning(_ level: String) async {
        if codexMode {
            guard !busy, ReasoningState.levels.contains(level) else { return }
            codexEffort = level
            reasoning = try? ReasoningState(level: level)
            return
        }
        if antigravityMode {
            guard !busy, antigravityThoughtLevels.contains(level) else { return }
            reasoning = try? ReasoningState(level: level)
            guard let id = sessionID else { return }
            do { _ = try await antigravity.setConfigOption(key: antigravityKey(id), id: "thought_level", value: level) }
            catch { reasoningError = error.localizedDescription }
            return
        }
        guard !busy, isConnected, piThoughtLevels.contains(level) else { return }
        isLoading = true; reasoningError = nil
        defer { isLoading = false }
        do {
            let id = try await ensureSession()
            let confirmed = try ReasoningState(reply: await client.reasoningCommand(sessionID: id, level: level))
            guard id == sessionID else { return }
            guard confirmed.level == level else { throw RPCError("Pi 未确认思考强度已更改") }
            reasoning = confirmed
        } catch { reasoningError = error.localizedDescription }
    }
    func queueCodePrompt(sendNow: Bool = false) {
        guard mode == .code, isRunning, !isCancelling,
              !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty else { return }
        let queuedText = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = QueuedPrompt(text: queuedText, files: attachments, artifactDraftInsertion: artifactDraftInsertion?.followingTrim(of: draft), quotes: composerQuotes)
        if let task=selectedCallTask,sendNow {
            Task { await sendCallTaskInput(prompt,to:task,clearComposer:true) }
            return
        }
        if sendNow { queuedPrompts.insert(prompt, at: 0); interruptForQueuedPrompt = true; cancel() }
        else { queuedPrompts.append(prompt) }
        draft = ""; attachments = []; quoteDrafts[composerQuoteKey] = []; composerFocusRevision += 1
    }
    func editQueuedPrompt(_ prompt: QueuedPrompt) {
        guard draft.isEmpty, attachments.isEmpty, composerQuotes.isEmpty else { return }
        queuedPrompts.removeAll { $0.id == prompt.id }; draft = prompt.text; artifactDraftInsertion = prompt.artifactDraftInsertion; attachments = prompt.files; quoteDrafts[composerQuoteKey] = prompt.quotes; composerFocusRevision += 1
    }
    func resumeQueuedPrompts() {
        guard !drainingQueue, !busy, isConnected, !queuedPrompts.isEmpty else { return }
        drainingQueue = true
        Task {
            guard !queuedPrompts.isEmpty else { drainingQueue = false; return }
            let next = queuedPrompts.removeFirst()
            await send(queued: next)
            drainingQueue = false
            if continueQueueAfterTurn { resumeQueuedPrompts() }
        }
    }
    /// Delivers a message while a turn is streaming, without leaving that turn.
    /// Text goes through Pi' own `/steer`, which injects it into the live run
    /// (and runs it as a normal prompt if the turn just ended). Attachments cannot
    /// be injected, so they wait in the visible queue for the next turn.
    private func interject(spokenBy call: ConversationVoiceController? = nil, speech: String? = nil) async {
        guard let id = sessionID, isConnected, isRunning, !isCancelling else { return }
        let files = speech == nil ? attachments : []
        let authored = (speech ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !authored.isEmpty || !files.isEmpty else { return }
        if !files.isEmpty {
            queuedPrompts.append(QueuedPrompt(text: authored, files: files, artifactDraftInsertion: artifactDraftInsertion?.followingTrim(of: draft), quotes: composerQuotes))
            draft = ""; attachments = []; quoteDrafts[id] = []; composerFocusRevision += 1
            return
        }
        var insertion = speech == nil ? artifactDraftInsertion?.followingTrim(of: draft) : nil
        var text = SelectionQuote.prompt(authored, quotes: speech == nil ? composerQuotes : [])
        insertion = insertion?.followingEdit(from: authored, to: text)
        let quoted = text
        if mode == .code, !codeAdditionalFolders.isEmpty {
            text += "\n\nAdditional folders selected for this task:\n" + codeAdditionalFolders.map { "- " + $0 }.joined(separator: "\n")
        }
        insertion = insertion?.followingEdit(from: quoted, to: text)
        // The transcript boundary ends the visible prose segment here; the deltas
        // that follow land in a fresh assistant item after this message.
        transcript.user(text)
        if let user = transcript.items.last, user.kind == .user {
            conversationVoice?.admitted(user.id, spoken: call != nil, steering: true)
            if call == nil { conversationSendMotion.admitted(user.id, profile: profile, mode: mode, fromHome: false) }
        }
        if speech == nil { draft = ""; attachments = []; quoteDrafts[id] = []; composerFocusRevision += 1 }
        let turn = transcript.items.last?.id
        if let call = conversationVoice, call.mode == .duet, call.current, call.session == id {
            // Typed steering remains available, but cannot inherit the previous spoken command's authority.
            client.revokeDesktopTurn(sessionID: id, scope: call.lifetime)
        }
        if let lifetime = composerDesktopLifetime {
            client.revokeDesktopTurn(sessionID: id, scope: lifetime)
        }
        do {
            var request: [String: JSON] = ["sessionId": .string(id), "text": .string(text)]
            if let call, let turn, call.ownsSpeech(turn) {
                request["_plaudeVoiceTurn"] = voiceTurn(lifetime: call.lifetime, token: turn,
                    ordinal: transcript.items.filter(\.isDialogueBoundary).count - 1, revision: call.inputRevision)
            }
            _ = try await client.request("_plaude/steer", params: request, timeout: 30)
        } catch {
            if let call {
                guard profile == call.owner else { return }
                if let turn {
                    retractConversationSpeech(call, userID: turn)
                    applyToConversation(id) { $0.items.removeAll { $0.id == turn } }
                }
                retainConversationSpeech(authored, from: call)
                if sessionID == id { self.error = error.localizedDescription }
                return
            }
            // Nothing is lost: the same text is queued for the next turn.
            queuedPrompts.append(QueuedPrompt(text: text, files: [], artifactDraftInsertion: insertion, quotes: []))
            self.error = error.localizedDescription
        }
    }
    func prepareDesktopTurn(_ id: String, fields: [String: JSON]) async throws -> JSON {
        var fields = fields
        fields["profile"] = .string(metadata[id]?.botID ?? (profile.isEmpty ? "default" : profile))
        if let transport = desktopTurnPreparation { return try await transport(id, fields) }
        return try await DesktopBridge.call("begin", session: id, fields: fields)
    }
    /// Keep the normal Code transcript as the single renderer source for both
    /// providers. Codex owns the live stream, but the sidebar, composer and
    /// existing transcript surface all read AppStore state. This projection
    /// also updates parked conversations, so switching back to Pi never
    /// discards a Codex turn that continued in the background.
    private func syncCodexProjection() {
        let changed = codex.takeChangedThreadIDs()
        var targets = changed
        if targets.isEmpty, let current = sessionID, let threadID = codexThreadID(current) {
            targets.insert(threadID)
        }
        for threadID in targets {
            guard let state = codex.states[threadID] else { continue }
            let id = codexSessionID(threadID)
            var projected = transcript(from: state, sessionID: id)
            // Codex can publish the accepted turn before its first user item is
            // available on the event stream. Preserve the locally admitted
            // prompt for both the focused and parked conversation.
            let savedUsers: [TranscriptItem]
            if id == sessionID {
                let focusedUsers = transcript.items.filter { $0.kind == .user }
                savedUsers = focusedUsers.isEmpty
                    ? liveConversations[id]?.transcript.items.filter { $0.kind == .user } ?? []
                    : focusedUsers
            } else {
                savedUsers = liveConversations[id]?.transcript.items.filter { $0.kind == .user } ?? []
            }
            let projectedUserCount = projected.items.reduce(into: 0) { count, item in
                if item.kind == .user { count += 1 }
            }
            if savedUsers.count > projectedUserCount {
                let insertAt = projected.items.lastIndex(where: { $0.kind == .user }).map { $0 + 1 } ?? 0
                projected.items.insert(contentsOf: savedUsers.dropFirst(projectedUserCount), at: insertAt)
            }
            if liveConversations[id] != nil {
                liveConversations[id]?.transcript = projected
                liveConversations[id]?.isRunning = state.running
                liveConversations[id]?.isSubmitting = false
                if !state.running { liveConversations[id]?.lastCompletedAt = .now }
            }
            codexTurnIDs[id] = state.turnID
            if codeProvider == .codex && mode == .code && self.sessionID == id {
                transcript = projected
                isRunning = state.running
                isSubmitting = false
                isCancelling = false
                if let error = state.error, !error.isEmpty { self.error = error }
                if !state.running { lastCompletedAt = .now }
                applyToConversation(id) { $0 = projected }
            }
        }
    }
    private func sendCodex(_ queued: QueuedPrompt?) async {
        guard codeProvider == .codex else { return }
        let authored = (queued?.text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        let files = queued?.files ?? attachments
        guard !authored.isEmpty || !files.isEmpty, !isSubmitting, !isRunning else { return }
        let images = files.filter { $0.block["type"].string == "image" }.map(\.url)
        let localFiles = files.filter { $0.block["type"].string != "image" }.map(\.url.path)
        var text = authored
        if text.isEmpty { text = "请查看我附上的图片。" }
        if !localFiles.isEmpty {
            text += "\n\n请读取这些本地附件并结合它们处理请求：\n" + localFiles.map { "- \($0)" }.joined(separator: "\n")
        }
        let fileLinks = files.map { file in
            JSON.object(["type": .string("resource_link"), "uri": .string(file.url.absoluteString), "name": .string(file.url.lastPathComponent)])
        }
        let owner = profile
        let fromHome = showsConversationHome
        let policy = codexApprovalPolicy, reviewer = codexApprovalsReviewer
        let sandbox = policy == "never" ? "danger-full-access" : policy == "untrusted" ? "read-only" : "workspace-write"
        isSubmitting = true; error = nil
        do {
            var started = false
            if sessionID == nil {
                let threadID = try await codex.start(cwd: codexProject, text: text,
                                                     model: codexModelID.isEmpty ? nil : codexModelID,
                                                     effort: codexEffort,
                                                     approvalPolicy: policy,
                                                     approvalsReviewer: reviewer,
                                                     sandbox: sandbox,
                                                     images: images)
                let id = codexSessionID(threadID)
                sessionID = id; sessionTitle = String(authored.prefix(60)).isEmpty ? "Codex" : String(authored.prefix(60)); workspace = codexProject
                metadata[id] = SessionMetadata(mode: .code, cwd: codexProject, title: sessionTitle, codeProvider: .codex)
                loadedSessionIDs.insert(id)
                started = true
            }
            guard let id = sessionID, let threadID = codexThreadID(id) else { throw RPCError("Codex 会话无法创建") }
            if !fileLinks.isEmpty { codexAttachmentContent[id, default: [:]][text] = fileLinks }
            transcript.user(text, content: fileLinks)
            if let userID = transcript.items.last(where: { $0.kind == .user })?.id {
                conversationSendMotion.admitted(userID, profile: owner, mode: .code, fromHome: fromHome)
            }
            draft = ""; attachments = []; parkCurrentConversation()
            if !started {
                try await codex.send(threadID, text: text, model: codexModelID.isEmpty ? nil : codexModelID,
                                     effort: codexEffort, approvalPolicy: policy, approvalsReviewer: reviewer,
                                     sandbox: sandbox,
                                     images: images)
            }
            guard profile == owner else { return }
            // `turn/start` already returns as soon as Codex accepts the turn.
            // Do not perform a second full-history read here. The workspace's
            // event stream projects deltas into this transcript immediately,
            // while this path makes the user's message visible without waiting
            // for model completion or history hydration.
            isRunning = true; isSubmitting = false
            codexTurnIDs[id] = codex.states[threadID]?.turnID
        } catch {
            if profile == owner {
                self.error = error.localizedDescription
                if draft.isEmpty && attachments.isEmpty { draft = authored; attachments = files }
                isSubmitting = false; isRunning = false
            }
        }
    }

    private func sendAntigravity(_ queued: QueuedPrompt?) async {
        let authored = (queued?.text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        let files = queued?.files ?? attachments
        guard !authored.isEmpty || !files.isEmpty, !isSubmitting, !isRunning, !isLoading, !isConnecting else { return }
        var text = authored
        if text.isEmpty { text = "请查看我附上的图片。" }
        let images = files.filter { $0.block["type"].string == "image" }.map(\.block)
        let localFiles = files.filter { $0.block["type"].string != "image" }.map(\.url.path)
        if !localFiles.isEmpty { text += "\n\n请读取这些本地附件并结合它们处理请求：\n" + localFiles.map { "- \($0)" }.joined(separator: "\n") }
        let fileLinks = files.map { file -> JSON in
            var link: [String: JSON] = ["type": .string("resource_link"), "uri": .string(file.url.absoluteString), "name": .string(file.url.lastPathComponent)]
            if file.block["type"].string == "image" { link["mimeType"] = file.block["mimeType"] }
            return .object(link)
        }
        let owner = profile, epoch = connectionEpoch, fromHome = showsConversationHome
        isSubmitting = true; error = nil
        if sessionID == nil {
            let id = antigravitySessionID()
            workspace = adoptUsableWorkspace()
            sessionID = id; sessionTitle = String(authored.prefix(60)).isEmpty ? "Antigravity" : String(authored.prefix(60))
            metadata[id] = SessionMetadata(mode: .code, cwd: workspace, title: sessionTitle, group: pendingCodeSection, codeProvider: .antigravity)
            pendingCodeSection = nil
            antigravitySessions.insert(.init(id: id, title: sessionTitle, cwd: workspace, updatedAt: ISO8601DateFormatter().string(from: .now)), at: 0)
            loadedSessionIDs.insert(id); registerWorkspaceSession(id)
        }
        guard let id = sessionID else { isSubmitting = false; return }
        let title = sessionTitle, model = currentModelID, preset = antigravityPermissionPreset
        let nativeSessionID = metadata[id]?.providerSessionID
        let effort = (reasoning?.level).flatMap { antigravityThoughtLevels.contains($0) ? $0 : nil }
        transcript.user(authored, content: fileLinks)
        if let userID = transcript.items.last(where: { $0.kind == .user })?.id { conversationSendMotion.admitted(userID, profile: owner, mode: .code, fromHome: fromHome) }
        draft = ""; attachments = []
        isRunning = true; isSubmitting = false; turnStartedAt = .now
        parkCurrentConversation()
        let key = AntigravityACPKey(profileID: owner, botID: id, workspace: workspace)
        await executeAntigravityTurn(key, epoch: epoch, title: title, text: text, images: images,
                                     nativeSessionID: nativeSessionID, model: model, effort: effort, preset: preset)
    }

    private func executeAntigravityTurn(_ key: AntigravityACPKey, epoch: UUID, title: String, text: String, images: [JSON],
                                        nativeSessionID: String?, model: String, effort: String?, preset: AntigravityPermissionPreset) async {
        let id = key.botID, owner = key.profileID
        cancelAntigravityContinuation(for: id)
        let events = AsyncStream<AntigravityACPEvent>.makeStream()
        let consume = Task { @MainActor [weak self] in
            for await event in events.stream {
                guard let self else { return }
                let ownsSession = self.profile == owner && self.connectionEpoch == epoch && !self.deletedSessionIDs.contains(id)
                if let generation = event.permissionGeneration {
                    if event.method == "elicitation/create" {
                        if ownsSession, self.admitAntigravityQuestion(key: key, generation: generation, event: event) { continue }
                        try? await self.antigravity.respondToQuestion(key: key, rpcID: event.requestID, generation: generation, result: .object(["action": .string("cancel")]))
                        continue
                    }
                    if ownsSession, self.admitAntigravityApproval(key: key, generation: generation, event: event) { continue }
                    try? await self.antigravity.respondToPermission(key: key, rpcID: event.requestID, generation: generation, optionID: nil)
                } else if ownsSession {
                    self.applyToConversation(id) { $0.applyAntigravity(event.params["update"], observedAt: .now) }
                }
            }
        }
        defer { events.continuation.finish(); consume.cancel() }
        do {
            let setup = try await antigravity.sessionSetup(key: key, restoring: nativeSessionID, permissionPreset: preset)
            guard profile == owner, connectionEpoch == epoch, !deletedSessionIDs.contains(id) else { return }
            if nativeSessionID == nil, !setup["sessionId"].string.isEmpty {
                metadata[id]?.providerSessionID = setup["sessionId"].string
                saveMetadata()
            }
            rememberAntigravityModes(setup, workspace: key.workspace)
            let configuration = setup["configOptions"].array
            let modelOption = configuration.first { $0["id"].string == "model" }
            let effortOption = configuration.first { $0["id"].string == "thought_level" }
            if !model.isEmpty, let modelOption, modelOption["currentValue"].string != model {
                _ = try await antigravity.setConfigOption(key: key, id: "model", value: model)
            }
            if let effort, let effortOption, effortOption["currentValue"].string != effort {
                _ = try await antigravity.setConfigOption(key: key, id: "thought_level", value: effort)
            }
            if sessionID == id ? isCancelling : liveConversations[id]?.isCancelling == true { throw CancellationError() }
            let result = try await antigravity.prompt(key: key, text: text, images: images, approvalPolicy: "on-request",
                                                     presentPermissions: true, permissionPreset: preset) { event in
                if event.method == "session/update" || event.permissionGeneration != nil { events.continuation.yield(event) }
            }
            events.continuation.finish()
            await consume.value
            guard profile == owner, connectionEpoch == epoch, !deletedSessionIDs.contains(id) else { return }
            metadata[id]?.providerSessionID = result.sessionID
            metadata[id]?.updatedAt = ISO8601DateFormatter().string(from: .now)
            metadata[id]?.model = model
            if !antigravitySessions.contains(where: { $0.id == id }) {
                antigravitySessions.insert(.init(id: id, title: title, cwd: key.workspace,
                                                 updatedAt: metadata[id]?.updatedAt ?? ""), at: 0)
            }
            saveMetadata()
            let cancelled = result.response["stopReason"].string == "cancelled"
            settleAntigravityTurn(id, toolStatus: cancelled ? "cancelled" : nil)
            if !cancelled {
                startAntigravityContinuationIfNeeded(id, workspace: key.workspace)
            }
        } catch {
            events.continuation.finish()
            await consume.value
            guard profile == owner, connectionEpoch == epoch, !deletedSessionIDs.contains(id) else { return }
            let cancelled = sessionID == id ? isCancelling : liveConversations[id]?.isCancelling == true
            if !cancelled && sessionID == id { self.error = error.localizedDescription }
            settleAntigravityTurn(id, toolStatus: cancelled ? "cancelled" : "failed")
        }
    }

    func nativeAntigravitySessionID(for id: String) -> String {
        if let stored = metadata[id]?.providerSessionID, !stored.isEmpty { return stored }
        if id.hasPrefix("antigravity:") { return String(id.dropFirst("antigravity:".count)) }
        return ""
    }

    private func cancelAntigravityContinuation(for id: String? = nil) {
        if let id {
            antigravityContinuationTasks.removeValue(forKey: id)?.cancel()
            if antigravityBackgroundSessions.remove(id) != nil { antigravityImageRevision &+= 1 }
        } else {
            for task in antigravityContinuationTasks.values { task.cancel() }
            antigravityContinuationTasks.removeAll()
            if !antigravityBackgroundSessions.isEmpty {
                antigravityBackgroundSessions.removeAll()
                antigravityImageRevision &+= 1
            }
        }
    }

    private func startAntigravityContinuationIfNeeded(_ id: String, workspace: String) {
        let nativeID = nativeAntigravitySessionID(for: id)
        guard !nativeID.isEmpty, workspace.hasPrefix("/") else { return }
        let items = codeConversationSnapshot(id).transcript.items
        let hasImageSubagent = items.contains(where: AntigravityImageArtifacts.isImageGeneratorSubagent)
        let pendingBackground = AntigravityImageArtifacts.hasPendingBackgroundWork(
            nativeSessionID: nativeID, items: items, workspace: workspace
        )
        guard hasImageSubagent && pendingBackground || pendingBackground else {
            cancelAntigravityContinuation(for: id)
            return
        }
        antigravityContinuationTasks[id]?.cancel()
        let owner = profile, epoch = connectionEpoch
        antigravityBackgroundSessions.insert(id)
        antigravityImageRevision &+= 1
        antigravityContinuationTasks[id] = Task { @MainActor [weak self] in
            defer {
                if let self {
                    self.antigravityContinuationTasks[id] = nil
                    if self.antigravityBackgroundSessions.remove(id) != nil {
                        self.antigravityImageRevision &+= 1
                    }
                }
            }
            var lastFingerprint = AntigravityImageArtifacts.sessionFingerprint(nativeSessionID: nativeID)
            var lastParentStamp = lastFingerprint.split(separator: "|").first.map(String.init) ?? ""
            var quietTicks = 0
            for _ in 0..<240 {
                do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
                guard let self, !Task.isCancelled,
                      self.profile == owner, self.connectionEpoch == epoch,
                      !self.deletedSessionIDs.contains(id) else { return }
                let snap = self.codeConversationSnapshot(id)
                if snap.isRunning || snap.isSubmitting { return }

                let currentFingerprint = AntigravityImageArtifacts.sessionFingerprint(nativeSessionID: nativeID)
                let parentStamp = currentFingerprint.split(separator: "|").first.map(String.init) ?? ""
                if currentFingerprint != lastFingerprint {
                    lastFingerprint = currentFingerprint
                    quietTicks = 0
                    self.antigravityImageRevision &+= 1
                    if parentStamp != lastParentStamp {
                        lastParentStamp = parentStamp
                        await self.reloadAntigravityTranscriptInPlace(id, nativeSessionID: nativeID, workspace: workspace, owner: owner, epoch: epoch)
                        self.antigravityImageRevision &+= 1
                    }
                } else {
                    quietTicks += 1
                    let refreshedItems = self.codeConversationSnapshot(id).transcript.items
                    let stillPending = AntigravityImageArtifacts.hasPendingBackgroundWork(
                        nativeSessionID: nativeID, items: refreshedItems, workspace: workspace
                    )
                    if !stillPending && quietTicks >= 5 {
                        // One final transcript sync in case a last assistant message landed just before quiet.
                        let checkFP = AntigravityImageArtifacts.sessionFingerprint(nativeSessionID: nativeID)
                        let checkParent = checkFP.split(separator: "|").first.map(String.init) ?? ""
                        if checkParent != lastParentStamp {
                            await self.reloadAntigravityTranscriptInPlace(id, nativeSessionID: nativeID, workspace: workspace, owner: owner, epoch: epoch)
                        }
                        self.antigravityImageRevision &+= 1
                        return
                    }
                }
            }
        }
    }

    private func reloadAntigravityTranscriptInPlace(_ id: String, nativeSessionID: String, workspace: String, owner: String, epoch: UUID) async {
        guard profile == owner, connectionEpoch == epoch, !deletedSessionIDs.contains(id) else { return }
        let snap = codeConversationSnapshot(id)
        guard !snap.isRunning, !snap.isSubmitting else { return }
        let events = AsyncStream<JSON>.makeStream()
        let replay = Task { @MainActor in
            var restored = Transcript()
            for await update in events.stream { restored.applyAntigravity(update) }
            restored.endTurn()
            return restored
        }
        defer { events.continuation.finish(); replay.cancel() }
        do {
            let key = antigravityKey(id, workspace: workspace)
            _ = try await antigravity.loadSession(key: key, sessionID: nativeSessionID,
                                                  permissionPreset: antigravityPermissionPreset(in: workspace)) { event in
                if event.method == "session/update" { events.continuation.yield(event.params["update"]) }
            }
            events.continuation.finish()
            let restored = await replay.value
            guard profile == owner, connectionEpoch == epoch, !deletedSessionIDs.contains(id), !restored.items.isEmpty else { return }
            let latest = codeConversationSnapshot(id)
            guard !latest.isRunning, !latest.isSubmitting else { return }
            if sessionID == id {
                transcript = restored
                lastCompletedAt = .now
                parkCurrentConversation()
            } else if liveConversations[id] != nil {
                liveConversations[id]?.transcript = restored
                liveConversations[id]?.lastCompletedAt = .now
            }
            metadata[id]?.updatedAt = ISO8601DateFormatter().string(from: .now)
            saveMetadata()
        } catch {
            // Transient load failures during active daemon write are benign; next tick retries.
        }
    }

    private func settleAntigravityTurn(_ id: String, toolStatus: String?) {
        applyToConversation(id) { $0.finishAntigravityTurn(toolStatus: toolStatus) }
        liveConversations[id]?.permissions.removeAll { $0.antigravityOwner != nil }
        liveConversations[id]?.questions.removeAll { $0.antigravityOwner != nil }
        if sessionID == id {
            permissions.removeAll { $0.antigravityOwner != nil }
            questions.removeAll { $0.antigravityOwner != nil }
            lastStopReason = toolStatus ?? "end_turn"
            isRunning = false; isCancelling = false; lastCompletedAt = .now
            parkCurrentConversation()
        } else {
            liveConversations[id]?.lastStopReason = toolStatus ?? "end_turn"
            liveConversations[id]?.isRunning = false
            liveConversations[id]?.isCancelling = false
            liveConversations[id]?.lastCompletedAt = .now
        }
    }

    private func admitAntigravityQuestion(key: AntigravityACPKey, generation: UUID, event: AntigravityACPEvent) -> Bool {
        var params = event.params
        if case .object(var object) = params {
            object["sessionId"] = .string(key.botID)
            params = .object(object)
        }
        guard let question = UserQuestionRequest(rpcID: event.requestID, params: params) else { return false }
        let itemID = "clarify-" + question.id
        let pending = PendingQuestion(request: question, itemID: itemID, antigravityOwner: .init(key: key, generation: generation))
        let toolItem = TranscriptItem(id: itemID, kind: .tool, title: "clarify", status: "in_progress",
                                      input: .object(["questions": .array([.object(["question": .string(question.message)])])]))
        if sessionID == key.botID {
            guard isRunning, !isCancelling else { return false }
            if !transcript.items.contains(where: { $0.id == itemID }) { transcript.items.append(toolItem) }
            questions.append(pending)
            status = "等待你的回答"
            return true
        }
        if var live = liveConversations[key.botID], live.isRunning, !live.isCancelling {
            if !live.transcript.items.contains(where: { $0.id == itemID }) { live.transcript.items.append(toolItem) }
            live.questions.append(pending)
            liveConversations[key.botID] = live
            return true
        }
        return false
    }

    private func admitAntigravityApproval(key: AntigravityACPKey, generation: UUID, event: AntigravityACPEvent) -> Bool {
        guard !Self.antigravityOptions(event.params).isEmpty else { return false }
        let request = PermissionRequest(rpcID: event.requestID, params: event.params,
                                        antigravityOwner: .init(key: key, generation: generation))
        if sessionID == key.botID {
            guard isRunning, !isCancelling else { return false }
            permissions.append(request)
            return true
        }
        if let live = liveConversations[key.botID], live.isRunning, !live.isCancelling {
            liveConversations[key.botID]?.permissions.append(request)
            return true
        }
        return false
    }

    private static func antigravityOptions(_ params: JSON) -> [JSON] {
        var unique = Set<String>()
        return params["options"].array.compactMap { raw in
            let choice = PermissionChoice(raw)
            guard !choice.id.isEmpty, ["allow_once", "allow_always", "reject_once", "reject_always"].contains(choice.kind),
                  unique.insert(choice.id).inserted else { return nil }
            let name = raw["name"].string.isEmpty ? choice.label : raw["name"].string
            return .object(["id": .string(choice.id), "kind": .string(choice.kind), "label": .string(name)])
        }
    }

    func antigravityApprovalRequests(for session: String) -> [JSON] {
        guard !deletedSessionIDs.contains(session) else { return [] }
        let requests = session == sessionID ? permissions : liveConversations[session]?.permissions ?? []
        return requests.compactMap { request in
            guard let owner = request.antigravityOwner, owner.key.profileID == profile, owner.key.botID == session else { return nil }
            let call = request.params["toolCall"], input = call["rawInput"]
            let title = call["title"].string
            let command = [input["command"].string, input["cmd"].string].first { !$0.isEmpty } ?? ""
            let path = [call["locations"].array.first?["path"].string ?? "", input["path"].string, input["file_path"].string].first { !$0.isEmpty } ?? ""
            var detailSeen = Set(["", title, command, path])
            let blocks = call["content"].array.map { block in
                block["type"].string == "content" ? block["content"]["text"].string : block["text"].string
            }
            let context = ([request.params["reason"].string, call["reason"].string] + blocks).filter { detailSeen.insert($0).inserted }.joined(separator: "\n")
            var options = Self.antigravityOptions(request.params)
            if !options.contains(where: { $0["kind"].string == "reject_once" }) {
                options.append(.object(["id": .string(""), "kind": .string("cancel"), "label": .string("拒绝")]))
            }
            return .object(["id": .string(request.id.uuidString), "kind": call["kind"], "toolItemID": call["toolCallId"],
                            "title": .string(title.isEmpty ? "Antigravity 请求运行权限" : title),
                            "command": .string(TerminalOutputPresentation.withoutControlSequences(command)), "path": .string(path),
                            "context": .string(TerminalOutputPresentation.withoutControlSequences(context)),
                            "options": .array(options)])
        }
    }

    func respondToAntigravityApproval(session: String, requestID: String, optionID: String) async throws {
        guard mode == .code, sessionID == session else { throw RPCError("权限请求已更新，请重试。") }
        try await resolveAntigravityApproval(session: session, requestID: requestID, optionID: optionID)
    }

    private func resolveAntigravityApproval(session: String, requestID: String, optionID: String) async throws {
        guard let request = permissionRequest(id: requestID, session: session), let owner = request.antigravityOwner,
              owner.key.profileID == profile, owner.key.botID == session else { throw RPCError("权限请求已更新，请重试。") }
        let options = Self.antigravityOptions(request.params)
        let valid = optionID.isEmpty ? !options.contains(where: { $0["kind"].string == "reject_once" }) :
            options.contains(where: { $0["id"].string == optionID })
        guard valid else { throw RPCError("权限请求已更新，请重试。") }
        let epoch = connectionEpoch
        try await antigravity.respondToPermission(key: owner.key, rpcID: request.rpcID, generation: owner.generation,
                                                 optionID: optionID.isEmpty ? nil : optionID)
        guard profile == owner.key.profileID, connectionEpoch == epoch else { return }
        if sessionID == session { permissions.removeAll { $0.id == request.id } }
        liveConversations[session]?.permissions.removeAll { $0.id == request.id }
    }

    private func releaseAntigravityPermissionSessions() {
        let requests = permissions + liveConversations.values.flatMap(\.permissions)
        let keys = Set(requests.compactMap { $0.antigravityOwner?.key })
        guard !keys.isEmpty else { return }
        Task { [antigravity] in
            for key in keys { await antigravity.cancel(key: key) }
        }
    }

    func send(queued: QueuedPrompt? = nil, replayContent: [JSON] = [], preserveWhitespace: Bool = false,
              spokenBy voiceOrigin: ConversationVoiceController? = nil) async {
        if let voiceOrigin, !voiceOrigin.current || queued == nil { return }
        if PlaudeEdition.isPublic, !canReplyToQuestion {
            let voice = voiceOrigin?.mode == .duet
            guard voice ? publicCallModelReady : publicChatModelReady else { modelConfigurationTarget = voice ? "call" : "chat"; showModelCLI = true; return }
        }
        if queued == nil, canReplyToQuestion {
            let text = draft.trimmingCharacters(in:.whitespacesAndNewlines)
            guard let payload=activeQuestionPayload else { return }
            let current=payload["pending"]["message"].string
            let directAnswer:JSON = payload["pending"]["multiple"] == .bool(true) ? .array([.string(text)]) : .string(text)
            let replies=payload["input"]["questions"].array.map { prompt -> JSON in
                .object(["question":prompt["question"],"answer":prompt["question"].string == current ? directAnswer : .null])
            }
            if await answerQuestionDockBatch(session: payload["sessionID"].string, requestID: payload["requestID"].string, itemID: payload["itemID"].string, replies: replies) {
                draft="";composerFocusRevision += 1
            }
            return
        }
        if codexMode {
            await sendCodex(queued)
            return
        }
        if antigravityMode {
            await sendAntigravity(queued)
            return
        }
        if queued == nil, mode == .bot, botRoomID != nil { await sendBotRoom(); return }
        if queued == nil, mode == .code, attachments.isEmpty, composerQuotes.isEmpty, await handleDesktopCodeCommand() { return }
        if queued == nil, mode == .code, !canReplyToQuestion,
           draft == "/btw" || draft.hasPrefix("/btw ") || draft.hasPrefix("/btw\n") {
            guard attachments.isEmpty, composerQuotes.isEmpty else {
                error = "侧聊只接受文字，请将附件发送到主会话。"; return
            }
            guard let id = sessionID, !transcript.items.isEmpty, isConnected else {
                error = "发送第一条消息后即可使用侧聊。"; return
            }
            let question = String(draft.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard codeSideChats[id]?.pending == nil else { return }
            var side = codeSideChats[id] ?? CodeSideChatState()
            side.isPresented = true; side.draft = question; codeSideChats[id] = side
            draft = ""
            if !question.isEmpty { await askCodeSideChat() }
            return
        }
        guard queued == nil ? canSend : isConnected && !busy else { return }
        if let task=selectedCallTask {
            let prompt=queued ?? QueuedPrompt(text:draft.trimmingCharacters(in:.whitespacesAndNewlines),files:attachments,artifactDraftInsertion:artifactDraftInsertion?.followingTrim(of:draft),quotes:composerQuotes)
            await sendCallTaskInput(prompt,to:task,clearComposer:queued == nil)
            return
        }
        // While a turn is streaming the composer stays live: hand the new text to
        // the running turn instead of demanding a stop first.
        if queued == nil, isRunning, canReplyToQuestion == false { await interject(); return }
        let source = queued?.text ?? draft
        let submittedInsertion = queued == nil ? artifactDraftInsertion : queued?.artifactDraftInsertion
        if let sessionID { companionEvents.removeValue(forKey: sessionID); companionRevision &+= 1 }
        let authored = preserveWhitespace ? source : source.trimmingCharacters(in: .whitespacesAndNewlines)
        let submittedQuotes = queued?.quotes ?? composerQuotes
        let text = SelectionQuote.prompt(authored, quotes: submittedQuotes), files = queued?.files ?? attachments
        let submissionEpoch = connectionEpoch
        let submissionSession = sessionID, submissionMode = mode
        let planTurn = mode == .code && (planning || text == "/plan" || text.hasPrefix("/plan "))
        var promptText = CodePrompt.text(text, planning: planTurn)
        if mode == .code, !codeAdditionalFolders.isEmpty {
            promptText += "\n\nAdditional folders selected for this task:\n" + codeAdditionalFolders.map { "- " + $0 }.joined(separator: "\n")
        }
        let sendsFromHome = page == .conversation && showsConversationHome
        isLoading = true; isSubmitting = true; error = nil; lastStopReason = ""; showModelPicker = false; showEffortPicker = false; showApprovalPicker = false
        editingUserID = nil
        turnStartedAt = Date(); lastTurnUsage = nil
        let fileLinks = files.map { file -> JSON in
            var link: [String: JSON] = ["type": .string("resource_link"), "uri": .string(file.url.absoluteString), "name": .string(file.url.lastPathComponent)]
            if file.block["type"].string == "image", !file.block["mimeType"].string.isEmpty { link["mimeType"] = file.block["mimeType"] }
            return .object(link)
        }
        transcript.user(text, content: replayContent + fileLinks)
        if let user = transcript.items.last, user.kind == .user, queued?.fromCompanion != true {
            conversationVoice?.admitted(user.id, spoken: voiceOrigin != nil)
            if voiceOrigin == nil { conversationSendMotion.admitted(user.id, profile: profile, mode: mode, fromHome: sendsFromHome) }
        }
        if queued == nil { draft = ""; attachments = []; quoteDrafts[composerQuoteKey] = [] }; page = .conversation
        let submittedUser = transcript.items.last
        defer {
            if let user = submittedUser, workspaceInkPending?.turn == user.id { workspaceInkPending = nil }
        }
        sessionTitle = sessionTitle.hasPrefix("New ") ? String(text.prefix(65)) : sessionTitle
        var turnID: String?
        var promptDispatched = false
        do {
            let id = try await ensureSession()
            turnID = id
            companionTurnIDs[id] = queued?.fromCompanion == true ? submittedUser?.id : nil
            if let submittedUser, !transcript.items.contains(where: { $0.id == submittedUser.id }) { transcript.items.append(submittedUser) }
            let selectedOutputStyle = codeOutputStyle
            if mode == .code, metadata[id]?.outputStyle == nil { metadata[id]?.outputStyle = selectedOutputStyle }
            desktopState = try await prepareDesktopTurn(id, fields: [
                "requireReady": .bool(true),
                "workspace": .string(workspace), "mode": .string(planTurn ? "plan" : "execute"),
                "outputStyle": mode == .code ? .string(selectedOutputStyle):.null,
                "ordinal": .number(Double(max(0, transcript.items.filter { $0.isDialogueBoundary }.count - 1))), "text": .string(text)])
            if planTurn { planning = true }
            recordSession(submitted: true)
            isLoading = false; isSubmitting = false; isRunning = true; status = "Pi is working"
            parkCurrentConversation()
            var blocks: [JSON] = []
            if !promptText.isEmpty { blocks.append(.object(["type": .string("text"), "text": .string(promptText)])) }
            blocks += files.map(\.block)
            blocks += replayContent
            var request: [String: JSON] = ["sessionId": .string(id), "planning": .bool(planTurn),
                "_plaudeDailyChat": .bool(metadata[id]?.mode == .chat && queued?.fromCompanion != true),
                "_plaudePublicVoice": .bool(voiceOrigin?.mode == .duet), "prompt": .array(blocks)]
            // Spoken workspace tasks keep the same model and approval policy
            // as typed work. Ending the call requires no desktop scope.
            if let voiceOrigin {
                guard voiceOrigin.current, voiceOrigin.session == id, voiceOrigin.ownsSpeech(submittedUser?.id), !authored.isEmpty,
                      metadata[id]?.dot?.task == nil else { throw CancellationError() }
                if voiceOrigin.mode == .duet {
                    addInteractiveDesktopScope(to: &request, lifetime: voiceOrigin.lifetime, userRequest: authored)
                }
                if let submittedUser {
                    request["_plaudeVoiceTurn"] = voiceTurn(lifetime: voiceOrigin.lifetime, token: submittedUser.id,
                        ordinal: transcript.items.filter(\.isDialogueBoundary).count - 1, revision: voiceOrigin.inputRevision)
                }
            } else if queued == nil, replayContent.isEmpty, !authored.isEmpty, !planTurn,
                      submissionMode == mode, submissionEpoch == connectionEpoch, localDesktopComposer(id) {
                let lifetime = composerDesktopLifetime ?? UUID().uuidString
                composerDesktopLifetime = lifetime
                addInteractiveDesktopScope(to: &request, lifetime: lifetime, userRequest: authored, composer: true)
            }
            promptDispatched = true
            if voiceOrigin == nil, queued == nil, let user = submittedUser,
               submissionEpoch == connectionEpoch, id == sessionID, page == .conversation {
                workspaceInkPending = (id, user.id)
                // This single wood contact also marks entry into waiting.
                playInterfaceCue(.send)
            }
            let response = try await client.request("session/prompt", params: request, timeout: 1800)
            let reason = response["stopReason"].string
            if sessionID == id { recordSession(usage: response["usage"]); lastStopReason = reason }
            else { liveConversations[id]?.lastStopReason = reason }
            if reason == "end_turn" {
                companionEvents[id] = (.attention, .now); companionRevision &+= 1
                if submissionEpoch == connectionEpoch, queued?.fromCompanion != true, let submittedUser {
                    announceWorkspaceResult(id, mode: submissionMode, turn: submittedUser.id, title: authored)
                }
                if sessionID == id && queued?.fromCompanion != true { playInterfaceCue(.complete) }
            }
            applyToConversation(id) { transcript in
                if reason == "cancelled" { transcript.notice("Stopped") }
                else if reason == "max_tokens" || reason == "max_turn_requests" { transcript.notice("Pi stopped: \(reason). Send a follow-up to continue.") }
                transcript.endTurn()
            }
            if sessionID == id {
                collectArtifacts()
                if reason == "end_turn", let turn = ConversationTurn.group(transcript.items).last {
                    let delivered = LocalArtifact.discover(in: turn.items, workspace: workspace)
                    let fresh = delivered.first { !seenDeliverableIDs.contains($0.id) }
                    seenDeliverableIDs.formUnion(delivered.map(\.id))
                    if mode == .chat, let file = fresh { previewFile = file }
                }
                lastCompletedAt = Date()
            } else { liveConversations[id]?.lastCompletedAt = Date() }
        } catch {
            if !promptDispatched, let voiceOrigin, let submittedUser {
                retractConversationSpeech(voiceOrigin, userID: submittedUser.id)
            }
            if !promptDispatched, connectionEpoch == submissionEpoch,
               sessionID == (turnID ?? submissionSession), mode == submissionMode, page == .conversation {
                // Preparation never admitted a model turn. Keep an unsent
                // message editable instead of leaving a sent-looking bubble.
                if let submittedUser { transcript.items.removeAll { $0.id == submittedUser.id } }
                if let voiceOrigin {
                    retainConversationSpeech(source, from: voiceOrigin, admittedSession: turnID)
                } else if queued == nil, draft.isEmpty, attachments.isEmpty, composerQuotes.isEmpty {
                    draft = source; artifactDraftInsertion = submittedInsertion; attachments = files; quoteDrafts[composerQuoteKey] = submittedQuotes
                } else {
                    queuedPrompts.insert(queued ?? QueuedPrompt(text: source, files: files, artifactDraftInsertion: submittedInsertion, quotes: submittedQuotes), at: 0)
                }
            } else if !promptDispatched, connectionEpoch == submissionEpoch, let owner = turnID ?? submissionSession,
                      var live = liveConversations[owner] {
                if let submittedUser { live.transcript.items.removeAll { $0.id == submittedUser.id } }
                if voiceOrigin != nil {
                    live.draft += (live.draft.isEmpty ? "" : "\n") + source
                } else if queued == nil, live.draft.isEmpty, live.attachments.isEmpty, quoteDrafts[owner].isEmpty {
                    live.draft = source; live.artifactDraftInsertion = submittedInsertion; live.attachments = files; quoteDrafts[owner] = submittedQuotes
                } else { live.queuedPrompts.insert(queued ?? QueuedPrompt(text: source, files: files, artifactDraftInsertion: submittedInsertion, quotes: submittedQuotes), at: 0) }
                liveConversations[owner] = live
            }
            if let turnID { companionEvents[turnID] = (.error, .now); companionRevision &+= 1 }
            let failure=turnID.flatMap { id in (id == sessionID ? transcript:liveConversations[id]?.transcript)?.currentFailure } ?? TurnFailure.admissionError(error)
            if let id=turnID,failure != nil {
                if id == sessionID { lastStopReason="error" }
                else { liveConversations[id]?.lastStopReason="error" }
            }
            if sessionID == turnID || turnID == nil { self.error = failure?.message ?? error.localizedDescription }
            if let turnID { applyToConversation(turnID) { $0.endTurn() } } else { transcript.endTurn() }
            if error.localizedDescription.contains("timed out") {
                client.stop(); isConnected = false
            }
        }
        if let turnID {
            if metadata[turnID]?.dot?.task != nil {
                let stop = sessionID == turnID ? lastStopReason : liveConversations[turnID]?.lastStopReason
                metadata[turnID]?.dot?.stopReason = stop
                metadata[turnID]?.dot?.resolved = false
                saveMetadata()
            }
            finishTurn(turnID)
            if sessionID == turnID { _ = try? await DesktopBridge.call("end", session: turnID); await refreshDesktopState() }
        } else {
            isLoading = false; isSubmitting = false; isRunning = false; isCancelling = false
        }
        status = isConnected ? "Pi connected" : "Disconnected"
        let shouldContinueQueue = sessionID == turnID && error == nil && (lastStopReason == "end_turn" || interruptForQueuedPrompt)
        interruptForQueuedPrompt = false; continueQueueAfterTurn = shouldContinueQueue
        if sessionID == turnID {
            isLoading = true
            await refreshSessions()
            isLoading = false
            if shouldContinueQueue { resumeQueuedPrompts() }
        } else {
            await refreshSessions()
            if var live=liveConversations[turnID ?? ""],live.lastStopReason == "end_turn",live.queuedPrompts.first?.fromCompanion == true,let id=turnID {
                let next=live.queuedPrompts.removeFirst();liveConversations[id]=live
                _ = try? await submitFromCompanion(next.text,session:id,expectedMode:live.mode,files:next.files)
            }
        }
    }
    func editMessage(_ user: TranscriptItem) {
        guard !busy, isConnected, user.kind == .user,
              transcript.items.contains(where: { $0.id == user.id && $0.botIncomingDelivery == nil && $0.botOperationalOrigin == nil }) else { return }
        error = nil; editingMessageText = user.text; editingUserID = user.id
    }
    func cancelMessageEdit(userID: String? = nil) {
        guard !busy, userID == nil || editingUserID == userID else { return }
        editingUserID = nil; editingMessageText = ""
    }
    func saveMessageEdit(userID: String, text: String) async {
        guard editingUserID == userID, let user = transcript.items.first(where: { $0.id == userID && $0.kind == .user }),
              text != user.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        editingMessageText = text
        await resubmitMessage(user, text: text)
    }
    func retryMessage(_ user: TranscriptItem) {
        guard user.kind == .user else { return }
        Task { await resubmitMessage(user, text: user.text) }
    }
    private func resubmitMessage(_ user: TranscriptItem, text: String) async {
        guard !busy, isConnected,
              transcript.items.contains(where: { $0.id == user.id && $0.kind == .user && $0.botIncomingDelivery == nil && $0.botOperationalOrigin == nil }) else { return }
        isLoading = true; error = nil
        do { try await forkBeforeEditing(userID: user.id) }
        catch { self.error = error.localizedDescription; isLoading = false; return }
        editingUserID = nil; isLoading = false
        // Inline editing never borrows or clears the main composer's draft or attachments.
        await send(queued: QueuedPrompt(text: text, files: []), replayContent: user.content, preserveWhitespace: true)
    }
    private func forkBeforeEditing(userID: String) async throws {
        guard let original = sessionID else { throw RPCError("No session to edit") }
        let users = transcript.items.filter { $0.isDialogueBoundary }
        guard let index = users.firstIndex(where: { $0.id == userID }) else { throw RPCError("This message is no longer in the conversation") }
        let previous = transcript
        do {
            let fork = try await client.request("session/fork", params: ["beforeUser":.number(Double(index)), "sessionId": .string(original), "cwd": .string(adoptUsableWorkspace()), "mcpServers": .array([])])
            let child = fork["sessionId"].string
            guard !child.isEmpty else { throw RPCError("Pi did not create a conversation branch") }
            if !(try await DesktopBridge.call("read", session: original))["mode"].isNull {
                _ = try await DesktopBridge.call("fork", session: original, fields: ["childID": .string(child), "ordinal": .number(Double(index))])
            }
            sessionID = child; transcript = Transcript()
            let restored = try await client.request("session/load", params: ["sessionId": .string(child), "cwd": .string(adoptUsableWorkspace()), "mcpServers": .array([])])
            applySessionState(restored); transcript.endTurn(); loadedSessionIDs.insert(child)
            var record = metadata[original] ?? SessionMetadata(mode: mode, cwd: workspace)
            record.title = nil; record.contextReport = nil; record.contextReportModelID = nil; record.intelligentUI = nil
            metadata[child] = record
            defaults.set(child, forKey: "lastSession.\(profile)")
        } catch { sessionID = original; transcript = previous; throw error }
    }
    func cancel() {
        if codexMode, let id = sessionID, let threadID = codexThreadID(id), let turnID = codexTurnIDs[id] {
            isCancelling = true
            playInterfaceCue(.cancelStop)
            Task { await stopCodex(id: id, threadID: threadID, turnID: turnID) }
            return
        }
        if antigravityMode, let id = sessionID {
            cancelAntigravityContinuation(for: id)
            guard isRunning, !isCancelling else { return }
            isCancelling = true
            playInterfaceCue(.cancelStop)
            let key = AntigravityACPKey(profileID: profile, botID: id, workspace: workspace)
            Task { await antigravity.cancel(key: key) }
            return
        }
        if mode == .bot, let room = activeBotRoom {
            let work=botRoomWorkIdentity(room)
            playInterfaceCue(.cancelStop)
            Task { await stopBotRoom(room.id,revision:room.revision,expectedWork:work) };return
        }
        submittedQuestionBatches = [:]
        if let task=selectedCallTask,task.active { playInterfaceCue(.cancelStop); _ = stopCallTask(task);return }
        if !isRunning, let id = sessionID, workSessionRunning(id) { playInterfaceCue(.cancelStop); Task { await stopWorkSession(id) }; return }
        guard let id = sessionID, isRunning, !isCancelling else { return }
        do {
            for p in permissions where p.antigravityOwner == nil { try client.permission(id: p.rpcID, optionID: nil) }; permissions = []
            try client.notify("session/cancel", params: ["sessionId": .string(id)])
            isCancelling = true; status = "Stopping Pi…"
            playInterfaceCue(.cancelStop)
        } catch { self.error = error.localizedDescription }
    }

    private func stopCodex(id: String, threadID: String, turnID: String) async {
        do {
            try await codex.stop(threadID, turn: turnID)
            codexTurnIDs[id] = nil
            isRunning = false
            isCancelling = false
            parkCurrentConversation()
        } catch {
            self.error = error.localizedDescription
            isCancelling = false
        }
    }
    private func sendPermission(id:JSON,optionID:String?) throws {
        if let permissionReply { try permissionReply(id,optionID) }
        else { try client.permission(id:id,optionID:optionID) }
    }
    @discardableResult func resolve(_ request: PermissionRequest, optionID: String?,onFailure:((String)->Void)? = nil) -> Bool {
        guard request.antigravityOwner == nil, permissions.contains(where: { $0.id == request.id }),
              optionID == nil || request.params["options"].array.contains(where: { $0["optionId"].string == optionID }) else { return false }
        do {
            try sendPermission(id:request.rpcID,optionID:optionID)
            let chosen = request.params["options"].array.first { $0["optionId"].string == optionID }.map(PermissionChoice.init)
            playInterfaceCue(chosen?.rejects == false ? .allow : .decline)
            permissions.removeAll { $0.id == request.id }
            return true
        } catch {
            if let onFailure { onFailure(error.localizedDescription) } else { self.error=error.localizedDescription }
            return false
        }
    }
    func selectModel(_ choice: ModelChoice) async {
        if PlaudeEdition.isPublic {
            guard isConnected, !busy, models.contains(where: { $0.id == choice.id }) else { return }
            let epoch = connectionEpoch, owner = profile
            isLoading = true; modelCatalogError = nil
            defer { if connectionEpoch == epoch { isLoading = false } }
            do {
                var params: [String: JSON] = ["modelId": .string(choice.id)]
                if let sessionID { params["sessionId"] = .string(sessionID) }
                let result = try await client.request("session/set_model", params: params, timeout: 20)
                guard connectionEpoch == epoch, owner == profile, !Task.isCancelled else { return }
                guard result["models"]["currentModelId"].string == choice.id else { throw RPCError(PiRuntime.publicModelMessage) }
                PiRuntime.publicChatSelection = choice.id
                publicChatModelID = choice.id; currentModelID = choice.id
                showModelPicker = false
            } catch { if connectionEpoch == epoch { modelCatalogError = error.localizedDescription } }
            return
        }
        guard mode != .bot else { return }
        if codexMode {
            guard !busy, models.contains(where: { $0.id == choice.id }) else { return }
            codexModelID = choice.id
            currentModelID = choice.id
            if !codexEffortLevels.contains(codexEffort) {
                codexEffort = codexModelEfforts[choice.id]?.first ?? "medium"
                reasoning = try? ReasoningState(level: codexEffort)
            }
            showModelPicker = false
            return
        }
        if antigravityMode {
            guard !busy, models.contains(where: { $0.id == choice.id }) else { return }
            currentModelID = choice.id; modelCatalogError = nil; showModelPicker = false
            guard let id = sessionID else { return }
            do { _ = try await antigravity.setConfigOption(key: antigravityKey(id), id: "model", value: choice.id) }
            catch { modelCatalogError = error.localizedDescription }
            return
        }
        guard !busy, isConnected, models.contains(where: { $0.id == choice.id }) else { return }
        let owner = profile, epoch = connectionEpoch, origin = sessionID
        let originMode = mode, originProvider = codeProvider
        func isCurrent() -> Bool {
            connectionEpoch == epoch && profile == owner && mode == originMode &&
                codeProvider == originProvider && !Task.isCancelled
        }
        let restorePicker = showModelPicker
        showModelPicker = false
        isLoading = true; modelCatalogError = nil
        defer { if connectionEpoch == epoch { isLoading = false } }
        do {
            let id: String
            let selected: String
            if let origin {
                guard conversationControlWrites.insert(origin).inserted else {
                    throw RPCError("当前会话正在更改设置，请稍后重试。")
                }
                defer { conversationControlWrites.remove(origin) }
                id = try await ensureSession()
                guard isCurrent(), id == origin, sessionID == id else { return }
                let response = try await companionRequest("session/set_model",
                    params: ["sessionId": .string(id), "modelId": .string(choice.id)], timeout: 120)
                let confirmed = response["_meta"]["plaude"]["modelId"].string
                guard confirmed == choice.id else { throw RPCError("Pi 未确认所选模型。") }
                guard connectionEpoch == epoch, profile == owner, !deletedSessionIDs.contains(id) else { return }
                selected = confirmed
                rememberPiModel(confirmed, in: originMode, owner: owner)
                if !isCurrent() || sessionID != id {
                    if var parked = liveConversations[id] {
                        parked.modelID = confirmed
                        parked.reasoning = nil
                        parked.transcript.clearContextUsage()
                        liveConversations[id] = parked
                        metadata[id]?.model = parked.models.first { $0.id == confirmed }?.displayName ?? confirmed
                        saveMetadata()
                    }
                    if originMode == .chat { _ = await followChatModel(confirmed, owner: owner, epoch: epoch) }
                    return
                }
                currentModelID = confirmed
                piThoughtLevels = response["thinkingLevels"].array.map(\.string)
                reasoning = try? ReasoningState(level: response["thinkingLevel"].string)
            } else {
                id = try await ensureSession(initialModelID: choice.id)
                guard isCurrent(), sessionID == id, !deletedSessionIDs.contains(id) else { return }
                selected = currentModelID
                rememberPiModel(selected, in: originMode, owner: owner)
            }
            transcript.clearContextUsage()
            reasoningError = nil
            playInterfaceCue(.menuSelect)
            if error == RPCError.modelResolutionMessage { error = nil }
            metadata[id]?.model = modelName
            saveMetadata()
            parkCurrentConversation()
            if originMode == .chat, let failure = await followChatModel(selected, owner: owner, epoch: epoch),
               isCurrent(), sessionID == id {
                modelCatalogError = failure
                if restorePicker { showModelPicker = true }
            }
        } catch {
            guard isCurrent(), sessionID == origin else { return }
            let data = (error as? RPCError)?.data ?? .null
            let code = data["code"].string.isEmpty ? data["details"].string : data["code"].string
            if code == "model_switch_deferred" {
                modelCatalogError = "模型切换已排队。当前轮次结束后，Pi 会确认切换结果。"
            } else if code != "model_switch_cancelled" {
                modelCatalogError = error.localizedDescription
            }
            if restorePicker { showModelPicker = true }
        }
    }
    private func followChatModel(_ model: String, owner: String, epoch: UUID) async -> String? {
        guard profile == owner, connectionEpoch == epoch, !model.isEmpty else { return nil }
        defaults.set(model, forKey: "botPendingChatModel." + owner)
        return await syncPendingBotChatModel(owner: owner, epoch: epoch)
    }
    private func syncPendingBotChatModel(owner: String, epoch: UUID) async -> String? {
        let key = "botPendingChatModel." + owner
        guard isConnected, profile == owner, connectionEpoch == epoch, let model = defaults.string(forKey: key) else { return nil }
        let previous = botChatModelSync?.task
        let task = Task { @MainActor [weak self] () -> String? in
            _ = await previous?.value
            guard let self, isConnected, profile == owner, connectionEpoch == epoch,
                  defaults.string(forKey: key) == model else { return nil }
            do {
                let receipt = try await companionRequest("_plaude/bot_model", params: ["modelId": .string(model)], timeout: 12)
                guard receipt["modelId"] == .string(model) else { throw RPCError("Pi 未确认所选模型。") }
                if profile == owner, connectionEpoch == epoch, defaults.string(forKey: key) == model {
                    defaults.set(true, forKey: "botChatModelEstablished." + owner)
                    defaults.removeObject(forKey: key)
                }
                return nil
            } catch {
                guard profile == owner, connectionEpoch == epoch, defaults.string(forKey: key) == model else { return nil }
                return InterfaceLanguage.format("未能同步 Bot 的对话模型（%@）", locale: interfaceLocale, error.localizedDescription)
            }
        }
        let id = UUID()
        botChatModelSync = (id, task)
        let error = await task.value
        if botChatModelSync?.id == id { botChatModelSync = nil }
        return error
    }
    private func seedBotChatModelFromOpenSession() {
        let owner = profile, epoch = connectionEpoch, selected = currentModelID
        let establishedKey = "botChatModelEstablished." + owner
        guard isConnected, mode == .chat, let id = sessionID, loadedSessionIDs.contains(id),
              !isCompanionSession(id), !selected.isEmpty, models.contains(where: { $0.id == selected }),
              !defaults.bool(forKey: establishedKey), defaults.string(forKey: "botPendingChatModel." + owner) == nil,
              botChatModelSeed?.owner != owner || botChatModelSeed?.epoch != epoch else { return }
        botChatModelSeed = (owner, epoch)
        Task { [weak self] in
            guard let self else { return }
            defer {
                if botChatModelSeed?.owner == owner, botChatModelSeed?.epoch == epoch { botChatModelSeed = nil }
            }
            guard isConnected, profile == owner, connectionEpoch == epoch, !defaults.bool(forKey: establishedKey),
                  defaults.string(forKey: "botPendingChatModel." + owner) == nil else { return }
            let receipt = try? await companionRequest("_plaude/bot_model", params: [
                "modelId": .string(selected), "seedIfAbsent": .bool(true)
            ], timeout: 12)
            if profile == owner, connectionEpoch == epoch, let receipt, case .string = receipt["modelId"] {
                defaults.set(true, forKey: establishedKey)
            }
        }
    }
    func requestCodexApprovalPreset(_ policy: String) {
        guard canChangeCodexPermission, policy != codexApprovalPreset,
              ["never", "on-request", "guardian-approvals"].contains(policy) else { return }
        guard policy == "never" else {
            selectCodexApprovalPolicy(policy)
            return
        }
        let owner = profile, conversation = sessionID, project = workspace, previous = codexApprovalPreset
        presentConfirmation(AppConfirmationRequest(
            title: "启用完全访问权限？",
            message: "完全访问权限允许 Codex 运行终端命令、访问互联网和已连接的应用，以及读写此电脑上的文件和文件夹。",
            detail: InterfaceLanguage.text("仅在你信任当前项目及其内容时启用此权限。", locale: interfaceLocale),
            confirmLabel: "确认", destructive: true
        ) { [weak self] _ in
            guard let self, canChangeCodexPermission, profile == owner, sessionID == conversation,
                  workspace == project, codexApprovalPreset == previous else {
                throw RPCError(InterfaceLanguage.text("权限模式已变更，请重新选择。"))
            }
            selectCodexApprovalPolicy(policy)
        })
    }
    private func selectCodexApprovalPolicy(_ policy: String) {
        codexApprovalPolicy = policy == "never" ? "never" : "on-request"
        codexApprovalsReviewer = policy == "guardian-approvals" ? .guardianSubagent : .user
        approval = codexApprovalState
        planning = false; showApprovalPicker = false
    }
    func selectAntigravityPermissionPreset(_ preset: AntigravityPermissionPreset) {
        guard canChangeAntigravityPermission, !antigravityPermissionProject.isEmpty,
              preset != .auto || antigravityAutoPermissionAvailable == true else { return }
        saveAntigravityPermissionPreset(preset, workspace: workspace)
        planning = false; showApprovalPicker = false
    }
    private func saveAntigravityPermissionPreset(_ preset: AntigravityPermissionPreset, workspace path: String) {
        var choices = defaults.dictionary(forKey: antigravityPermissionDefaultsKey) ?? [:]
        choices[SessionProjectPath.canonical(path)] = preset.rawValue
        defaults.set(choices, forKey: antigravityPermissionDefaultsKey)
        antigravityPermissionRevision &+= 1
        if antigravityMode, antigravityPermissionProject == SessionProjectPath.canonical(path) { approval = antigravityApprovalState }
    }
    func selectApprovalMode(_ selected: ApprovalMode) {
        guard !codexMode, !antigravityMode, !busy, isConnected else { return }
        do {
            if let id = sessionID { approval = try client.approvalState(sessionID: id, setting: selected) }
            else { approval = ApprovalState(mode: selected) }
            approvalError = nil
            planning = false
            showApprovalPicker = false
            playInterfaceCue(.menuSelect)
            if let id = sessionID {
                rememberDuetApproval(selected, session: id)
                liveConversations[id]?.approval = approval
                liveConversations[id]?.planning = false
                recordSession()
            }
            composerFocusRevision += 1
        } catch { approvalError = error.localizedDescription }
    }
    private func confirmedApproval(_ mode: ApprovalMode, session id: String,
                                   checkOwner: () throws -> Void = {}) async throws -> ApprovalState {
        guard !approvalWriteInFlight else { throw RPCError("权限模式正在更改，请稍后重试。") }
        approvalWriteInFlight = true
        defer { approvalWriteInFlight = false }
        try checkOwner()
        let applied = try client.approvalState(sessionID: id, setting: mode)
        try checkOwner()
        let confirmed = try client.approvalState(sessionID: id)
        try checkOwner()
        guard applied.mode == mode, confirmed.mode == mode else { throw RPCError("Pi 未确认权限模式已更改。") }
        return confirmed
    }
    private func applySessionState(_ state: JSON) {
        if let id = sessionID {
            commands = commandCatalogs[id] ?? state["availableCommands"].array
            approval = try? client.approvalState(sessionID: id)
        }
        piThoughtLevels = state["thinkingLevels"].array.map(\.string)
        reasoning = try? ReasoningState(level: state["thinkingLevel"].string)
        models = state["models"]["availableModels"].array.map(ModelChoice.init)
        currentModelID = PlaudeEdition.isPublic ? publicChatModelID : state["models"]["currentModelId"].string
    }
    private func receiveQuestion(rpcID: JSON, params: JSON) {
        guard let question = UserQuestionRequest(rpcID: rpcID, params: params) else {
            try? client.answerQuestion(id: rpcID, result: .object(["action": .string("cancel")]))
            return
        }
        if question.sessionID != sessionID {
            guard var live = liveConversations[question.sessionID] else {
                try? client.answerQuestion(id: rpcID, result: .object(["action": .string("cancel")]))
                return
            }
            let start = live.transcript.items.lastIndex(where:{$0.kind == .user}) ?? -1
            let itemID: String
            if let index=live.transcript.items.indices.last(where:{index in
                let item=live.transcript.items[index]
                return index>start && item.isQuestion && item.isToolPending && item.input["questions"].array.contains(where:{$0["question"].string == question.message})
            }) { itemID=live.transcript.items[index].id }
            else {
                itemID = "clarify-" + question.id
                live.transcript.items.append(.init(id:itemID,kind:.tool,title:"clarify",status:"in_progress",input:.object(["questions":.array([.object(["question":.string(question.message)])])])))
            }
            if let answer=live.submittedQuestionBatches[itemID]?[question.message] {
                do {
                    try replyToQuestion(id:question.rpcID,result:question.result(answer:answer.isNull ? nil:answer))
                    live.submittedQuestionBatches[itemID]?.removeValue(forKey:question.message)
                    live.questionAnswers[itemID,default:[:]][question.message] = answer.isNull ? "未回答" : answer.array.isEmpty ? answer.string : answer.array.map(\.string).joined(separator:"、")
                    defaults.set(live.questionAnswers,forKey:"questionAnswers."+question.sessionID)
                } catch { live.questions.append(.init(request:question,itemID:itemID)) }
            } else if !live.questions.contains(where:{$0.id == question.id}) { live.questions.append(.init(request:question,itemID:itemID)) }
            liveConversations[question.sessionID] = live
            if live.questions.contains(where: { $0.id == question.id }) {
                notifyNativeDecision(session: question.sessionID, revision: "question:" + question.id)
            }
            return
        }
        guard !questions.contains(where: { $0.id == question.id }) else { return }
        let itemID: String
        let turnStart = transcript.items.lastIndex(where: { $0.kind == .user }) ?? -1
        if let index = transcript.items.indices.last(where: {
            $0 > turnStart && transcript.items[$0].isQuestion && transcript.items[$0].isToolPending &&
            transcript.items[$0].input["questions"].array.contains(where:{$0["question"].string == question.message})
        }) {
            itemID = transcript.items[index].id
            var fields: [String: JSON] = [:]
            if case .object(let input) = transcript.items[index].input { fields = input }
            var prompts = fields["questions"]?.array ?? []
            if !prompts.contains(where: { $0["question"].string == question.message }) {
                prompts.append(.object(["question": .string(question.message)]))
                fields["questions"] = .array(prompts); transcript.items[index].input = .object(fields)
            }
        }
        else {
            itemID = "clarify-" + question.id
            transcript.items.append(.init(id: itemID, kind: .tool, title: "clarify", status: "in_progress", input: .object(["questions": .array([.object(["question": .string(question.message)])])])))
        }
        questions.append(.init(request: question, itemID: itemID))
        if let answer = submittedQuestionBatches[itemID]?[question.message],
           let pending = questions.first(where: { $0.id == question.id }) {
            if answerQuestion(pending, answer: answer.isNull ? nil : answer) { submittedQuestionBatches[itemID]?.removeValue(forKey:question.message) }
            return
        }
        status = "等待你的回答"
        notifyNativeDecision(session: question.sessionID, revision: "question:" + question.id)
    }
    private func pendingQuestionWire(_ request: UserQuestionRequest) -> JSON {
        var object: [String: JSON] = [
            "message": .string(request.message),
            "choices": .array(request.choices.map(JSON.string)),
            "multiple": .bool(request.multiple)
        ]
        for (key, value) in request.wireMeta { object[key] = value }
        return .object(object)
    }
    private func codexQuestionPayload(for session: String) -> JSON? {
        guard mode == .code, let threadID = codexThreadID(session),
              let prompt = codex.questionRequests(for: threadID).first else { return nil }
        let rawQuestions = prompt.questions.array
        guard !rawQuestions.isEmpty else { return nil }
        let normalized: [JSON] = rawQuestions.enumerated().map { index, entry in
            let qid = entry["id"].string.isEmpty ? "q\(index)" : entry["id"].string
            let questionText = entry["question"].string.isEmpty ? prompt.title : entry["question"].string
            let options: [JSON] = entry["options"].array.compactMap { option in
                let label = option["label"].string.isEmpty ? option.string : option["label"].string
                guard !label.isEmpty else { return nil }
                var obj: [String: JSON] = ["label": .string(label)]
                let desc = option["description"].string
                if !desc.isEmpty { obj["description"] = .string(desc) }
                return .object(obj)
            }
            let isSecret = entry["isSecret"] == .bool(true)
            let isOther = entry["isOther"].isNull ? !options.isEmpty : entry["isOther"] == .bool(true)
            let multi = entry["multiSelect"] == .bool(true) || entry["multi_select"] == .bool(true) || entry["multiple"] == .bool(true)
            let inputKind = !options.isEmpty ? (multi ? "multi" : "single") : (isSecret ? "secret" : "text")
            var item: [String: JSON] = [
                "id": .string(qid),
                "question": .string(questionText),
                "options": .array(options),
                "multiSelect": .bool(multi),
                "allowCustom": .bool(isOther),
                "isSecret": .bool(isSecret),
                "inputKind": .string(inputKind)
            ]
            let header = entry["header"].string
            if !header.isEmpty { item["header"] = .string(header) }
            let placeholder = entry["placeholder"].string
            if !placeholder.isEmpty { item["placeholder"] = .string(placeholder) }
            return .object(item)
        }
        let itemID = "codex-q:" + prompt.id
        let first = normalized[0]
        let pendingObj: [String: JSON] = [
            "message": first["question"],
            "choices": .array(first["options"].array.map { $0["label"] }),
            "multiple": first["multiSelect"],
            "inputKind": first["inputKind"],
            "allowCustom": first["allowCustom"],
            "isSecret": first["isSecret"]
        ]
        return .object([
            "itemID": .string(itemID),
            "requestID": .string(prompt.id),
            "sessionID": .string(session),
            "provider": .string("codex"),
            "input": .object(["questions": .array(normalized)]),
            "pending": .object(pendingObj),
            "answers": .object([:]),
            "draft": questionFormDrafts[session + ":" + itemID] ?? .null
        ])
    }
    var activeQuestionPayload: JSON? {
        if codexMode, let id = sessionID, let codexPayload = codexQuestionPayload(for: id) {
            return codexPayload
        }
        guard let pending = questions.first,
              let item = transcript.items.first(where:{ $0.id == pending.itemID && $0.isQuestion && $0.isToolPending }) else { return nil }
        var fields: [String:JSON] = ["itemID":.string(item.id),"requestID":.string(pending.id),"sessionID":.string(sessionID ?? ""),"input":item.input,
            "pending":pendingQuestionWire(pending.request)]
        if pending.antigravityOwner != nil { fields["provider"] = .string("antigravity") }
        fields["answers"] = .object((questionAnswers[item.id] ?? [:]).mapValues(JSON.string))
        fields["draft"] = questionFormDrafts[(sessionID ?? "")+":"+item.id] ?? .null
        return .object(fields)
    }
    func companionQuestionPayload(_ session: String?) -> JSON? {
        guard let session, session != sessionID else { return activeQuestionPayload }
        if let codexPayload = codexQuestionPayload(for: session) { return codexPayload }
        guard let live = liveConversations[session], let pending = live.questions.first,
              let item = live.transcript.items.first(where: { $0.id == pending.itemID && $0.isQuestion && $0.isToolPending }) else { return nil }
        var payload: [String: JSON] = ["itemID": .string(item.id), "requestID": .string(pending.id), "sessionID": .string(session), "input": item.input,
            "pending": pendingQuestionWire(pending.request),
            "answers": .object((live.questionAnswers[item.id] ?? [:]).mapValues(JSON.string)), "draft": questionFormDrafts[session+":"+item.id] ?? .null]
        if pending.antigravityOwner != nil { payload["provider"] = .string("antigravity") }
        return .object(payload)
    }
    func saveQuestionDraft(itemID:String,session:String,requestID:String,draft:JSON) {
        guard companionQuestionPayload(session)?["requestID"].string == requestID,
              companionQuestionPayload(session)?["itemID"].string == itemID,case .object = draft,
              let data=try? JSONEncoder().encode(draft),data.count<128_000 else { return }
        questionFormDrafts[session+":"+itemID] = draft
    }
    @discardableResult func answerQuestionDockBatch(session: String?, requestID: String, itemID: String, replies: [JSON]) async -> Bool {
        let targetSession = session ?? sessionID
        if let targetSession, itemID.hasPrefix("codex-q:"),
           let threadID = codexThreadID(targetSession),
           let payload = codexQuestionPayload(for: targetSession),
           payload["requestID"].string == requestID, payload["itemID"].string == itemID {
            let prompts = payload["input"]["questions"].array
            guard prompts.count == replies.count else { return false }
            var answerMap: [String: [String]] = [:]
            for (prompt, reply) in zip(prompts, replies) {
                let qid = prompt["id"].string
                guard !qid.isEmpty, reply["question"].string == prompt["question"].string else { return false }
                let raw = reply["answer"]
                switch raw {
                case .null:
                    answerMap[qid] = []
                case .string(let s):
                    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, s.utf8.count <= 32_000, !s.unicodeScalars.contains("\0") else { return false }
                    answerMap[qid] = [s]
                case .array(let items):
                    let strings = items.map(\.string).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    guard !strings.isEmpty, strings.count <= 100,
                          strings.allSatisfy({ $0.utf8.count <= 32_000 && !$0.unicodeScalars.contains("\0") }) else { return false }
                    answerMap[qid] = strings
                case .bool(let b):
                    answerMap[qid] = [b ? "true" : "false"]
                case .number(let n) where n.isFinite:
                    answerMap[qid] = [n.rounded() == n ? String(Int64(n)) : String(n)]
                default:
                    return false
                }
            }
            let owner = profile
            do {
                try await codex.answer(threadID, token: requestID, answers: answerMap) { [weak self] in
                    guard let self, self.profile == owner, self.mode == .code else {
                        throw RPCError("The Codex conversation has changed.")
                    }
                }
                questionFormDrafts.removeValue(forKey: targetSession + ":" + itemID)
                return true
            } catch {
                self.error = error.localizedDescription
                return false
            }
        }
        return answerCompanionQuestionBatch(session: session, requestID: requestID, itemID: itemID, replies: replies)
    }
    @discardableResult func answerCompanionQuestionBatch(session: String?, requestID: String, itemID: String, replies: [JSON]) -> Bool {
        guard let payload = companionQuestionPayload(session), payload["requestID"].string == requestID, payload["itemID"].string == itemID else { return false }
        guard let session, session != sessionID else { return answerQuestionBatch(itemID: itemID, replies: replies) }
        guard let live = liveConversations[session], let pending = live.questions.first(where: { $0.id == requestID && $0.itemID == itemID }),
              let answers = QuestionBatch.confirmed(input: payload["input"], replies: replies, pending: pending.request.message, pendingRequest: pending.request),
              let answer = answers[pending.request.message], pending.request.acceptsAnswer(answer) else { return false }
        do {
            try replyToQuestion(pending: pending, result: pending.request.result(answer: answer.isNull ? nil : answer))
            liveConversations[session]?.submittedQuestionBatches[itemID] = answers.filter { $0.key != pending.request.message }
            liveConversations[session]?.questions.removeAll { $0.id == requestID }
            liveConversations[session]?.questionAnswers[itemID, default: [:]][pending.request.message] = UserQuestionRequest.displayAnswer(answer.isNull ? nil : answer, secret: pending.request.isSecret)
            questionFormDrafts.removeValue(forKey: session+":"+itemID)
            playInterfaceCue(.questionSubmit)
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    @discardableResult func answerQuestionBatch(itemID: String, replies: [JSON]) -> Bool {
        guard let item = transcript.items.first(where: { $0.id == itemID && $0.isQuestion && $0.isToolPending }),
              let pending = questions.first(where: { $0.itemID == itemID }),
              let answers = QuestionBatch.confirmed(input: item.input, replies: replies, pending: pending.request.message, pendingRequest: pending.request) else { return false }
        submittedQuestionBatches[itemID] = answers
        guard let answer = submittedQuestionBatches[itemID]?[pending.request.message], pending.request.acceptsAnswer(answer) else {
            submittedQuestionBatches.removeValue(forKey: itemID)
            return false
        }
        guard answerQuestion(pending, answer: answer.isNull ? nil : answer) else { submittedQuestionBatches.removeValue(forKey:itemID); return false }
        submittedQuestionBatches[itemID]?.removeValue(forKey:pending.request.message)
        questionFormDrafts.removeValue(forKey:(sessionID ?? "")+":"+itemID)
        return true
    }
    @discardableResult func answerQuestion(_ pending: PendingQuestion, answer: JSON?) -> Bool {
        guard questions.contains(where: { $0.id == pending.id }),
              pending.request.acceptsAnswer(answer ?? .null) else { return false }
        do {
            try replyToQuestion(pending: pending, result: pending.request.result(answer: answer))
            questionAnswers[pending.itemID, default: [:]][pending.request.message] = UserQuestionRequest.displayAnswer(answer, secret: pending.request.isSecret)
            if let sessionID { defaults.set(questionAnswers, forKey: "questionAnswers." + sessionID) }
            questions.removeAll { $0.id == pending.id }
            status = pending.antigravityOwner != nil ? "Antigravity is working" : "Pi is working"
            playInterfaceCue(.questionSubmit)
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    private func replyToQuestion(pending: PendingQuestion, result: JSON) throws {
        if let owner = pending.antigravityOwner {
            let manager = antigravity
            let rpcID = pending.request.rpcID
            Task { try? await manager.respondToQuestion(key: owner.key, rpcID: rpcID, generation: owner.generation, result: result) }
            return
        }
        try replyToQuestion(id: pending.request.rpcID, result: result)
    }
    private func replyToQuestion(id:JSON,result:JSON) throws {
        if let questionReply { try questionReply(id,result) }
        else { try client.answerQuestion(id:id,result:result) }
    }
    private func receive(id: String, update: JSON) {
        guard !deletedSessionIDs.contains(id) else { return }
        let type = update["sessionUpdate"].string
        let callSwitch = update["_meta"]["plaude"]["callSwitch"]
        if !callSwitch.isNull {
            guard type == "agent_message_chunk", update["content"]["text"] == .string(""),
                  metadata[id]?.isCompanionHistory == true,
                  let token = companionTurnIDs[id], callSwitch["turnToken"] == .string(token),
                  let live = liveConversations[id], live.isRunning, !live.isCancelling else { return }
            let items = id == sessionID ? transcript.items : live.transcript.items
            guard items.last(where: \.isDialogueBoundary)?.id == token,
                  callSwitch["ordinal"] == .number(Double(items.filter { $0.isDialogueBoundary }.count - 1)) else { return }
            companionVoiceSwitchCommitted?(id, callSwitch)
            return
        }
        let callEnding = update["_meta"]["plaude"]["callEnding"]
        if !callEnding.isNull {
            // The local ACP adapter emits this from an acknowledged end tool,
            // separately from model text and the ordinary tool presentation.
            guard type == "agent_message_chunk", update["content"]["text"] == .string(""),
                  let token = companionTurnIDs[id], callEnding["turnToken"] == .string(token),
                  let live = liveConversations[id], live.isRunning, !live.isCancelling else { return }
            let items = id == sessionID ? transcript.items : live.transcript.items
            guard items.last(where: \.isDialogueBoundary)?.id == token,
                  callEnding["ordinal"] == .number(Double(items.filter { $0.isDialogueBoundary }.count - 1)) else { return }
            _ = companionEndingCommitted?(id, callEnding)
            return
        }
        let voiceWork = update["_meta"]["plaude"]["botWorkEvent"].string
        if !voiceWork.isEmpty, metadata[id]?.mode == .bot, metadata[id]?.botVoiceLifetime == nil {
            if voiceWork == "end" {
                applyToConversation(id) { $0.endTurn() }
                if id == sessionID { isRunning = false; collectArtifacts() }
                else { liveConversations[id]?.isRunning = false; collectArtifacts(in: id) }
                return
            }
            if voiceWork == "start" {
                if id == sessionID { isRunning = true }
                else { liveConversations[id]?.isRunning = true }
            }
        }
        if type == "tool_call_update", update["status"].string == "failed" {
            companionEvents[id] = (.error, .now); companionRevision &+= 1
        }
        let rawTitle = update["title"].string
        let displayTitle = metadata[id]?.backendTitle == rawTitle ? metadata[id]?.title ?? rawTitle : rawTitle
        if type == "session_info_update", !rawTitle.isEmpty, metadata[id]?.backendTitle != rawTitle {
            Task { await refreshSessions() }
        }
        if type == "agent_message_chunk", update["content"]["text"].string.contains(where: { !$0.isWhitespace }),
           let pending = workspaceInkPending, pending.session == id, !(id == sessionID && loadingTranscript != nil) {
            workspaceInkPending = nil
            if id == sessionID, page == .conversation, isRunning,
               transcript.items.last(where: \.isDialogueBoundary)?.id == pending.turn {
                playInterfaceCue(.firstInk)
            }
        }
        if type == "available_commands_update" { commandCatalogs[id] = update["availableCommands"].array }
        if type == "session_info_update", let i = sessions.firstIndex(where: { $0.id == id }), !update["title"].string.isEmpty {
            sessions[i].title = displayTitle
        }
        guard id == sessionID else {
            // The turn kept running after the user opened another conversation.
            guard var live = liveConversations[id] else { return }
            let image = nativeImagePresentation(update, items: live.transcript.items)
            live.transcript.apply(update, observedAt: .now)
            if let image { live.presentations[update["toolCallId"].string] = image }
            if type == "session_info_update", !rawTitle.isEmpty { live.title = displayTitle }
            if type == "available_commands_update" { live.commands = update["availableCommands"].array }
            liveConversations[id] = live
            syncBotCallConversation(id)
            if type == "tool_call_update", ["completed", "failed"].contains(update["status"].string),
               (metadata[id]?.botVoiceLifetime == nil && metadata[id]?.isCompanionHistory != true || live.transcript.items.first(where: { $0.id == update["toolCallId"].string })?.toolName == "image_generate") {
                collectArtifacts(in: id)
                if image == nil, let item = live.transcript.items.first(where: { $0.id == update["toolCallId"].string }), ["skills_list", "todo", "todo_list", "image_generate"].contains(item.toolName) {
                    Task { await refreshToolPresentations(in: id) }
                }
            }
            return
        }
        if loadingTranscript != nil {
            // ACP replays individual historical chunks. Publish once on load,
            // rather than rebuilding the entire WebKit/file table for each row.
            loadingTranscript?.apply(update)
            if type == "session_info_update", !rawTitle.isEmpty { sessionTitle = displayTitle }
            return
        }
        if type == "session_info_update", !rawTitle.isEmpty { sessionTitle = displayTitle; recordSession() }
        if type == "available_commands_update" { commands = update["availableCommands"].array }
        let image = nativeImagePresentation(update, items: transcript.items)
        transcript.apply(update, observedAt: .now)
        liveConversations[id]?.transcript = transcript
        if let image {
            toolPresentations[update["toolCallId"].string] = image
            liveConversations[id]?.presentations = toolPresentations
        }
        syncBotCallConversation(id)
        if type == "tool_call_update", ["completed", "failed"].contains(update["status"].string) {
            submittedQuestionBatches.removeValue(forKey: update["toolCallId"].string)
        }
        if type == "tool_call" { reconcileQuestionBridge(toolID: update["toolCallId"].string) }
        if type == "tool_call_update", ["completed", "failed"].contains(update["status"].string) {
            collectArtifacts()
            if image == nil, let item = transcript.items.first(where: { $0.id == update["toolCallId"].string }), ["skills_list", "todo", "todo_list", "image_generate"].contains(item.toolName) {
                Task { await refreshToolPresentations() }
            }
        }
    }
    private func nativeImagePresentation(_ update: JSON, items: [TranscriptItem]) -> JSON? {
        guard update["sessionUpdate"].string == "tool_call_update" else { return nil }
        let image = update["_meta"]["plaude"]["imagePresentation"]
        let id = update["toolCallId"].string
        guard ["completed", "failed"].contains(update["status"].string),
              image["type"].string == "image_generation",
              ["completed", "failed", "cancelled"].contains(image["status"].string),
              image["status"].string != "completed" || update["status"].string == "completed",
              items.reversed().contains(where: {
                  $0.id == id && $0.kind == .tool && $0.isToolPending && $0.toolName == "image_generate"
              }) else { return nil }
        return image
    }
    func refreshDesktopState() async {
        guard let id = sessionID else { desktopState = .null; return }
        let result = try? await DesktopBridge.call("read", session: id)
        guard sessionID == id else { return }
        desktopState = result ?? .null
        if metadata[id]?.planning == nil, !desktopState["mode"].isNull { planning = desktopState["mode"].string == "plan" }
        await refreshToolPresentations()
    }
    func refreshToolPresentations(in target: String? = nil) async {
        guard let id = target ?? sessionID, !deletedSessionIDs.contains(id) else { return }
        let owner = profile, epoch = connectionEpoch, historyOwner = metadata[id]?.botID ?? profile
        let items = id == sessionID ? transcript.items : liveConversations[id]?.transcript.items ?? []
        guard items.contains(where: { $0.kind == .tool && ["completed", "failed"].contains($0.status) && ["skills_list", "todo", "todo_list", "image_generate"].contains($0.toolName) }) else {
            if id == sessionID { toolPresentations = [:] } else { liveConversations[id]?.presentations = [:] }
            return
        }
        let request = UUID(), key = owner + ":" + id
        toolPresentationRequests[key] = request
        defer { if toolPresentationRequests[key] == request { toolPresentationRequests.removeValue(forKey: key) } }
        guard let records = try? await DesktopBridge.call("tool_presentations", session: id, fields: ["profile": .string(historyOwner)]),
              profile == owner, connectionEpoch == epoch, (metadata[id]?.botID ?? profile) == historyOwner,
              !deletedSessionIDs.contains(id), toolPresentationRequests[key] == request else { return }
        if id == sessionID {
            toolPresentations = ToolPresentationIndex.project(items: transcript.items, records: records, current: toolPresentations)
        } else if let current = liveConversations[id] {
            liveConversations[id]?.presentations = ToolPresentationIndex.project(items: current.transcript.items, records: records, current: current.presentations)
        }
        collectArtifacts(in: id)
    }
    func presentedSkills(itemID: String) -> JSON? {
        guard let item = transcript.items.last(where: { $0.id == itemID && $0.kind == .tool && $0.toolName == "skills_list" }) else { return nil }
        return ToolPresentationIndex.inlineSkills(item) ?? toolPresentations[itemID]
    }
    func tryPresentedSkill(itemID: String, name: String) {
        guard presentedSkills(itemID: itemID)?["skills"].array.contains(where: { $0["name"].string == name }) == true else { return }
        // Fill a draft; choosing a row never sends a prompt or runs a skill.
        // Pi reads this explicit instruction with any configured provider.
        let prefix = "请使用「\(name)」技能："
        if !draft.hasPrefix(prefix) { draft = prefix + draft }
        page = .conversation; composerFocusRevision += 1
    }
    var lastContextReport: JSON? {
        guard let id = sessionID, let record = metadata[id], record.contextReportModelID == currentModelID else { return nil }
        return record.contextReport
    }
    func rememberContextReport(_ report: JSON, session: String) {
        guard session == sessionID, let maximum = report["context_max"].integer, maximum > 0 else { return }
        var record = metadata[session] ?? SessionMetadata(mode: mode, cwd: workspace)
        record.contextReport = report; record.contextReportModelID = currentModelID
        metadata[session] = record; saveMetadata()
        transcript.apply(.object(["sessionUpdate": .string("usage_update"), "used": report["context_used"], "size": .number(Double(maximum))]))
    }
    func compactContext() async throws {
        guard !busy, let id = sessionID, isConnected else { throw RPCError("请等待当前任务完成后再压缩上下文。") }
        isLoading = true; companionOperation = .sweeping
        defer { isLoading = false; companionOperation = nil }
        let reply = try await client.compactContext(sessionID: id)
        guard sessionID == id else { return }
        transcript.notice(reply.text)
        guard reply.changed else { return }
        companionEvents[id] = (.attention, .now); companionRevision &+= 1
        // A successful compaction invalidates both the live count and the saved
        // category report. Do not restore the pre-compaction report on restart.
        transcript.clearContextUsage()
        metadata[id]?.contextReport = nil; metadata[id]?.contextReportModelID = nil; saveMetadata()
        if let report = try? await client.contextReport(sessionID: id),
           (report["context_max"].integer ?? 0) > 0 { rememberContextReport(report, session: id) }
    }
    func resolvePlan(decision: String, markdown: String? = nil) async {
        guard !busy, let id = sessionID, let version = desktopState["plan"]["version"].integer else { return }
        isLoading = true; error = nil
        var executionPrompt: QueuedPrompt?
        do {
            var fields: [String: JSON] = ["version": .number(Double(version)), "decision": .string(decision)]
            if let markdown { fields["markdown"] = .string(markdown) }
            desktopState = try await DesktopBridge.call("plan", session: id, fields: fields)
            planning = desktopState["mode"].string == "plan"; recordSession()
            if decision == "approved" {
                executionPrompt = QueuedPrompt(text: "执行我在桌面端批准的计划第 \(desktopState["plan"]["version"].integer ?? version) 版：\(desktopState["plan"]["path"].string)。先读取该文件，按计划实施并验证结果。", files: [])
            }
        } catch { self.error = error.localizedDescription }
        isLoading = false
        if let executionPrompt, error == nil { await send(queued: executionPrompt) }
    }
    func undoFileRestore() async {
        guard !busy, let id = sessionID else { return }
        isLoading = true; error = nil
        do { _ = try await DesktopBridge.call("undo", session: id); await refreshDesktopState(); collectArtifacts() }
        catch { self.error = error.localizedDescription }
        isLoading = false
    }
    private func reconcileQuestionBridge(toolID: String) {
        guard let actual = transcript.items.first(where: { $0.id == toolID && $0.isQuestion }), !toolID.hasPrefix("clarify-") else { return }
        let start = transcript.items.lastIndex(where: { $0.kind == .user }) ?? -1
        let prompts = actual.input["questions"].array.map { $0["question"].string }
        guard let index = transcript.items.indices.last(where: {
            let candidate = transcript.items[$0]
            return $0 > start && candidate.id.hasPrefix("clarify-") && candidate.isQuestion &&
                candidate.input["questions"].array.contains { prompts.contains($0["question"].string) || actual.title.contains($0["question"].string) }
        }) else { return }
        let bridge = transcript.items[index]
        if let answers = submittedQuestionBatches.removeValue(forKey: bridge.id) { submittedQuestionBatches[actual.id] = answers }
        questions = questions.map { $0.itemID == bridge.id ? .init(request: $0.request, itemID: actual.id) : $0 }
        if let answers = questionAnswers.removeValue(forKey: bridge.id) {
            questionAnswers[actual.id, default: [:]].merge(answers, uniquingKeysWith: { _, latest in latest })
            if let sessionID { defaults.set(questionAnswers, forKey: "questionAnswers." + sessionID) }
        }
        transcript.items.remove(at: index)
    }
    @discardableResult private func collectArtifacts(in session: String? = nil) -> Set<String> {
        let found: [LocalArtifact]
        if let session, session != sessionID {
            guard !deletedSessionIDs.contains(session), let live = liveConversations[session] else { return [] }
            found = LocalArtifact.discover(in: live.transcript.items, workspace: live.workspace)
        } else { found = LocalArtifact.discover(in: transcript.items, workspace: workspace) }
        let source = session.flatMap { $0 == sessionID ? nil : liveConversations[$0]?.presentations } ?? toolPresentations
        let directory = session.flatMap { $0 == sessionID ? nil : liveConversations[$0]?.workspace } ?? workspace
        let root = URL(fileURLWithPath: directory).standardizedFileURL.resolvingSymlinksInPath()
        let generated = source.values.compactMap { value -> LocalArtifact? in
            guard value["type"].string == "image_generation", value["status"].string == "completed" else { return nil }
            let url = URL(fileURLWithPath: value["path"].string).standardizedFileURL.resolvingSymlinksInPath()
            guard url.path.hasPrefix(root.path + "/") else { return nil }
            return LocalArtifact(url: url)
        }
        reconcileArtifactLibrary(discovered: found + generated)
        return Set((found + generated).map(\.id))
    }
    func reconcileArtifactLibrary(discovered: [LocalArtifact] = []) {
        applyArtifactLibrary(LocalArtifact.reconcile(artifactLibrary, discovered: discovered))
    }
    /// Visible gallery refreshes run filesystem work away from audio/UI. Reject
    /// a stale result if a tool or another refresh changed the index meanwhile.
    func refreshArtifactLibrary() async {
        let before = artifactLibrary, owner = profile, epoch = connectionEpoch
        let refreshed = await Task.detached(priority: .utility) { LocalArtifact.reconcile(before) }.value
        guard !Task.isCancelled, profile == owner, connectionEpoch == epoch, artifactLibrary == before else { return }
        applyArtifactLibrary(refreshed)
        // The native Bot owns this directory/list. Do not scan a Code project
        // and mistake all of its source files for generated deliverables.
        guard page == .artifacts, mode == .bot, let bot = activeBot, !bot.clearing, !bot.creating,
              let reply = try? await botRPC("artifacts", fields: ["bot_id": .string(bot.id)]),
              !Task.isCancelled, profile == owner, connectionEpoch == epoch, activeBot?.id == bot.id else { return }
        let paths = reply["artifacts"].array.map { $0["path"].string }, workspace = bot.workspace
        let files = await Task.detached(priority: .utility) {
            let root = URL(fileURLWithPath: workspace).standardizedFileURL.resolvingSymlinksInPath()
            return paths.compactMap { path -> LocalArtifact? in
                let file = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
                guard file.path.hasPrefix(root.path + "/") else { return nil }
                return LocalArtifact(url: file)
            }
        }.value
        guard !Task.isCancelled, profile == owner, connectionEpoch == epoch, activeBot?.id == bot.id else { return }
        reconcileArtifactLibrary(discovered: files)
    }
    private func applyArtifactLibrary(_ refreshed: [LocalArtifact]) {
        if artifactLibrary != refreshed { artifactLibrary = refreshed }
        let paths = refreshed.map(\.url.path)
        if defaults.stringArray(forKey: "independentArtifactPaths") != paths { defaults.set(paths, forKey: "independentArtifactPaths") }
        if let selected = previewFile {
            let current = refreshed.first { $0.id == selected.id } ?? LocalArtifact(url: selected.url)
            if current != selected { previewFile = current }
        }
    }
    func addCodeFolder() {
        guard !busy else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
        panel.message = "将其他文件夹作为此任务的上下文。"; panel.prompt = "添加文件夹"
        if panel.runModal() == .OK {
            for url in panel.urls where url.path != workspace && !codeAdditionalFolders.contains(url.path) { codeAdditionalFolders.append(url.path) }
        }
    }
    func forkCurrentSession() async {
        guard !busy, isConnected, let original = sessionID else { return }
        isLoading = true; error = nil
        do {
            let response = try await client.request("session/fork", params: ["sessionId": .string(original), "cwd": .string(adoptUsableWorkspace()), "mcpServers": .array([])])
            let child = response["sessionId"].string
            guard !child.isEmpty, child != original else { throw RPCError("Pi 未返回新的分支会话。") }
            if !(try await DesktopBridge.call("read", session: original))["mode"].isNull {
                _ = try await DesktopBridge.call("fork", session: original, fields: ["childID": .string(child), "ordinal": .number(Double(Int.max))])
            }
            metadata[child] = metadata[original] ?? SessionMetadata(mode: mode, cwd: workspace)
            metadata[child]?.contextReport = nil; metadata[child]?.contextReportModelID = nil
            metadata[child]?.title = sessionTitle + " · 分支"; metadata[child]?.pinned = false; saveMetadata()
            let row = SessionSummary(id: child, title: metadata[child]?.title ?? sessionTitle, cwd: workspace, updatedAt: "")
            isLoading = false; await openSession(row)
        } catch { self.error = error.localizedDescription; isLoading = false }
    }
    @discardableResult func chooseWorkspace() -> Bool {
        guard !isLoading, !isSubmitting, !isConnecting, !libraryWorking else { return false }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.prompt = "Use folder"; panel.message = "Pi will work in this folder."
        if panel.runModal() == .OK, let url = panel.url { useWorkspace(url.path); return true }
        return false
    }
    /// Pi refuses session.create unless cwd is an absolute path to a directory that still exists.
    @discardableResult
    private func adoptUsableWorkspace(missing blocked: String? = nil, notice: Bool = true) -> String {
        let current = workspace
        let blockedPath = blocked.map { LibraryItemMetadata.canonicalPath($0) }
        let currentIsBlocked = blockedPath != nil && blockedPath == LibraryItemMetadata.canonicalPath(current)
        if PiRuntime.isExistingDirectory(current) && !currentIsBlocked { return current }
        try? PiRuntime.prepareDirectories()
        let resolved = PiRuntime.workspace.path
        guard LibraryItemMetadata.canonicalPath(resolved) != LibraryItemMetadata.canonicalPath(current) else { return current }
        let label = blocked?.isEmpty == false ? blocked! : current
        workspace = resolved
        defaults.set(resolved, forKey: "workspace")
        recentWorkspaces.removeAll { item in
            let canonical = LibraryItemMetadata.canonicalPath(item)
            return canonical == blockedPath || canonical == LibraryItemMetadata.canonicalPath(current) || !PiRuntime.isUserProject(item)
        }
        defaults.set(recentWorkspaces, forKey: "recentWorkspaces")
        if notice { error = "工作目录已不存在（\(label)），已改用默认目录。" }
        return resolved
    }
    func useWorkspace(_ path: String) {
        guard !isLoading, !isSubmitting, !isConnecting, !libraryWorking else { return }
        guard PiRuntime.isExistingDirectory(path) else {
            forgetProject(path)
            error = "文件夹已不存在，已从项目列表移除。"
            return
        }
        if mode == .code { restoreProjectSection(path) }
        newConversation(); workspace = path
        if codexMode { selectCodexProject(path) }
        defaults.set(path, forKey: "workspace")
        let canonical = SessionProjectPath.canonical(path)
        recentWorkspaces.removeAll { LibraryItemMetadata.canonicalPath($0) == LibraryItemMetadata.canonicalPath(path) || PiRuntime.isInternalWorkspace($0) }
        if PiRuntime.isUserProject(path) { recentWorkspaces.insert(canonical, at: 0) }
        defaults.set(recentWorkspaces, forKey: "recentWorkspaces")
    }
    /// A folder removed in Finder must leave the project list without waiting for a restart.
    func reconcileProjects() {
        let before = recentWorkspaces
        recentWorkspaces.removeAll { !PiRuntime.isUserProject($0) }
        if recentWorkspaces != before { defaults.set(recentWorkspaces, forKey: "recentWorkspaces") }
        try? LibraryItemMetadata.shared.pruneMissingProjects()
        try? LibraryItemMetadata.shared.removeProject(PiRuntime.workspace.path)
        if !PiRuntime.isExistingDirectory(workspace) { _ = adoptUsableWorkspace(notice: false) }
    }
    /// Removes the project from the list immediately, then deletes its chats and folder.
    func deleteProject(_ path: String) async {
        let canonical = LibraryItemMetadata.canonicalPath(path)
        forgetProject(canonical)
        if LibraryItemMetadata.canonicalPath(workspace) == canonical {
            _ = adoptUsableWorkspace(missing: canonical, notice: false)
            if page == .conversation { newConversation() }
        }
        if sessions.isEmpty, isConnected { await refreshSessions() }
        let ids = Set((sessions.map(\.id) + metadata.keys)).filter { id in
            let cwd = sessions.first { $0.id == id }?.cwd ?? metadata[id]?.cwd ?? ""
            return !cwd.isEmpty && LibraryItemMetadata.canonicalPath(cwd) == canonical
        }
        if !ids.isEmpty, await performSessionLibraryAction("delete", ids: ids) != ids {
            error = error ?? "部分会话未能删除，已保留项目文件夹。"
            return
        }
        guard PiRuntime.isExistingDirectory(canonical), !PiRuntime.isInternalWorkspace(canonical) else { return }
        guard Self.deletableProject(canonical) else {
            error = "项目已从列表移除。该位置受保护，文件夹未删除。"
            return
        }
        do { try FileManager.default.removeItem(at: URL(fileURLWithPath: canonical)) }
        catch { self.error = "项目和对话已删除，但文件夹未能移除：" + error.localizedDescription }
    }
    private func stripInternalProjects() {
        recentWorkspaces.removeAll { !PiRuntime.isUserProject($0) }
        defaults.set(recentWorkspaces, forKey: "recentWorkspaces")
        try? LibraryItemMetadata.shared.removeProject(PiRuntime.workspace.path)
    }
    private func forgetProject(_ path: String) {
        let canonical = LibraryItemMetadata.canonicalPath(path)
        recentWorkspaces.removeAll { LibraryItemMetadata.canonicalPath($0) == canonical }
        defaults.set(recentWorkspaces, forKey: "recentWorkspaces")
        try? LibraryItemMetadata.shared.removeProject(canonical)
    }
    private static func deletableProject(_ path: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.resolvingSymlinksInPath().path
        let blocked = Set([home, "/", "/Users", "/tmp", "/private", "/private/tmp", "/var", "/var/tmp",
                           PiRuntime.root.standardizedFileURL.resolvingSymlinksInPath().path,
                           PiRuntime.home.standardizedFileURL.resolvingSymlinksInPath().path])
        return path.count > home.count + 1 && !blocked.contains(path) && !path.hasPrefix("/Applications")
    }
    func attachFiles() {
        guard !busy else { return }
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        panel.message = "Attach UTF-8 text or an image. Files are sent to your Pi provider when you send the message."
        playInterfaceCue(.panelOpen)
        if panel.runModal() == .OK { addAttachments(panel.urls) }
    }
    func addAttachments(_ urls: [URL]) {
        guard !isLoading,!isSubmitting else { return }
        for url in urls where !attachments.contains(where: { $0.url == url }) {
            do {
                attachments.append(try Attachment.read(url))
                playInterfaceCue(.shared)
            } catch { self.error = error.localizedDescription }
        }
    }
    func pasteAttachments(from board:NSPasteboard)->Bool {
        guard !isLoading,!isSubmitting else { return false }
        do {
            guard let files=try ComposerClipboard.files(from:board,directory:PiRuntime.root.appendingPathComponent("Attachments/Pasted",isDirectory:true)) else { return false }
            addAttachments(files);composerFocusRevision += 1
            return true
        } catch { self.error=error.localizedDescription;return true }
    }
    func exportConversation() {
        guard !transcript.items.isEmpty else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.plainText]; panel.nameFieldStringValue = "\(sessionTitle.prefix(50)).md"
        if panel.runModal() == .OK, let url = panel.url {
            let body = "# \(sessionTitle)\n\n" + transcript.items.map { item in
                item.kind == .tool ? "### Tool: \(item.title) · \(item.status)\n\n\(item.input.pretty)\n\n\(item.content.map(\.pretty).joined(separator: "\n"))" : "### \(item.kind.rawValue.capitalized)\n\n\(item.text)"
            }.joined(separator: "\n\n")
            do { try body.write(to: url, atomically: true, encoding: .utf8) } catch { self.error = error.localizedDescription }
        }
    }
    func shutdown() {
        guard !shuttingDown else { return }
        shuttingDown = true
        closePots()
        releaseAntigravityPermissionSessions()
        connectionEpoch = UUID()
        startupTask?.cancel()
        historyRefreshTask?.cancel()
        cancelSkillTrial()
        cancelCustomizationIntegration()
        conversationVoice?.end()
        botVoice?.end()
        botCalls.flush()
        workSessionsTask?.cancel(); workSessionsTask = nil
        botTeamUpdatesTask?.cancel(); botTeamUpdatesTask = nil
        cancelBotRoomObservations()
        codeSideChatSaveTask?.cancel(); persistCodeSideChats()
        intelligentUISaveTask?.cancel(); intelligentUISaveTask = nil; saveMetadata()
        codeShells.stop()
        codexProjectionTask?.cancel()
        codexProjectionTask = nil
        codex.shutdown()
        scheduledTasks.stop()
        if isRunning, let sessionID { try? client.notify("session/cancel", params: ["sessionId": .string(sessionID)]) }
        for permission in permissions where permission.antigravityOwner == nil { try? client.permission(id: permission.rpcID, optionID: nil) }
        for question in questions { try? client.answerQuestion(id: question.request.rpcID, result: question.request.result(answer: nil)) }
        client.stop()
    }
    private func recordSession(submitted: Bool = false, usage: JSON = .null) {
        guard let id = sessionID else { return }
        var record = metadata[id] ?? SessionMetadata(mode: mode, cwd: workspace)
        record.title = sessionTitle
        // Reading a task does not constitute new activity in the task list.
        if submitted || !usage.isNull { record.updatedAt = ISO8601DateFormatter().string(from: Date()) }
        else if record.updatedAt == nil { record.updatedAt = sessions.first { $0.id == id }?.updatedAt }
        let turns = ConversationTurn.group(transcript.items)
        record.messageCount = turns.reduce(0) { $0 + ($1.user == nil ? 0 : 1) + ($1.items.contains { $0.kind == .assistant } ? 1 : 0) }
        if submitted, let timestamp = turns.last?.user?.timestamp?.timeIntervalSince1970 {
            record.userTimes = (record.userTimes ?? []) + [timestamp]
            record.messageTimes = (record.messageTimes ?? []) + [timestamp]
            record.responseTimes = (record.responseTimes ?? []) + [nil]
        }
        if !usage.isNull {
            record.messageTimes = (record.messageTimes ?? []) + [Date().timeIntervalSince1970]
            if var times = record.responseTimes, !times.isEmpty { times[times.count - 1] = Date().timeIntervalSince1970; record.responseTimes = times }
        }
        record.model = modelName
        record.planning = planning
        record.additionalFolders = codeAdditionalFolders
        if let counts = TokenUsage(wire: usage) {
            let baseline = record.usageCumulative ?? (record.totalTokens.map { TokenUsage(input: record.inputTokens ?? $0, output: record.outputTokens ?? 0, total: $0) })
            let delta = counts.delta(since: baseline)
            lastTurnUsage = delta
            record.totalTokens = counts.total; record.inputTokens = counts.input; record.outputTokens = counts.output
            record.usageCumulative = counts; record.usageSampleVersion = 2
            record.usageSamples = (record.usageSamples ?? []) + [CodeUsageSample(timestamp: Date().timeIntervalSince1970, model: modelName, usage: delta)]
        }
        if submitted {
            let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd"
            let key = formatter.string(from: Date()); var activity = record.activity ?? [:]
            activity[key, default: 0] += 1; record.activity = activity
            var hours = record.hours ?? [:]; hours[String(Calendar.current.component(.hour, from: Date())), default: 0] += 1; record.hours = hours
        }
        if transcript.contextSize > 0, record.contextReport == nil || !usage.isNull {
            var fields: [String: JSON] = [:]
            if record.contextReportModelID == currentModelID, case .object(let old)? = record.contextReport { fields = old }
            fields["context_max"] = .number(Double(transcript.contextSize)); fields["context_used"] = .number(Double(transcript.usedTokens))
            record.contextReport = .object(fields); record.contextReportModelID = currentModelID
        }
        metadata[id] = record; saveMetadata()
        if (record.messageCount ?? 0) > 0 {
            let row = SessionSummary(id: id, title: record.title ?? sessionTitle, cwd: record.cwd, updatedAt: record.updatedAt ?? "")
            if submitted || pendingCatalogRows[id] != nil || !sessions.contains(where:{ $0.id == id }) { pendingCatalogRows[id] = row }
            if let index = sessions.firstIndex(where: { $0.id == id }) { sessions[index] = row }
            else { sessions.insert(row, at: 0) }
        }
    }
    func saveIntelligentState(itemID: String, block: IntelligentUI.Block, state: JSON) -> Bool {
        guard let sessionID, block.closed, block.program.utf8.count <= IntelligentUI.maximumProgramBytes,
              IntelligentUI.accepts(state: state) else { return false }
        var record = metadata[sessionID] ?? SessionMetadata(mode: mode, cwd: workspace)
        var values = record.intelligentUI ?? [:]
        let key = itemID + ":" + String(block.index)
        guard values[key] != nil || values.count < 128 else { return false }
        values[key] = IntelligentUIRecord(programID: block.programID, state: state)
        guard let data = try? JSONEncoder().encode(values), data.count <= 1024 * 1024 else { return false }
        record.intelligentUI = values; metadata[sessionID] = record; sessionRecords = metadata
        // Slider drags update the authoritative projection immediately. Coalesce
        // disk writes; shutdown explicitly flushes the latest accepted values.
        intelligentUISaveTask?.cancel()
        intelligentUISaveTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            guard let self else { return }; self.saveMetadata(); self.intelligentUISaveTask = nil
        }
        return true
    }
    func composeIntelligentReply(_ text: String, state: JSON) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 16000,
              IntelligentUI.accepts(state: state) else { return false }
        let suffix = state == .object([:]) ? text : text + "\n\n" + InterfaceLanguage.text("表单内容") + ":\n" + state.pretty
        guard draft.utf8.count + suffix.utf8.count <= 128 * 1024 else { return false }
        draft += (draft.isEmpty ? "" : "\n\n") + suffix
        composerFocusRevision += 1
        return true
    }
    private func evictDeletedSessions(_ ids:Set<String>) {
        if let pots { retirePots(potsJobs.filter { ids.contains($0.session) }, from: pots) }
        workspaceCompletions.removeAll { ids.contains($0.session) }
        botCalls.remove(owner: profile, sessionIDs: ids); publishBotCallRevision()
        if let id = dot.returnChat?.id, ids.contains(id) { dot.returnChat = nil }
        if let call = conversationVoice, let session = call.session, ids.contains(session) { call.end() }
        for id in ids {
            quoteDrafts[id] = []
            for mode in WorkspaceMode.allCases { var state=navigationState(mode);state.remove(id);saveNavigation(state,mode:mode) }
            // This journal does not own channel-level Cuet history or sibling sessions.
            deletedSessionIDs.insert(id)
            let removedTaskIDs=Set(callBackgroundTasks.filter{$0.sessionID == id}.map(\.id))
            callBackgroundTasks.removeAll{$0.sessionID == id}
            if removedTaskIDs.contains(callTaskOpenError["id"].string) { callTaskOpenError = .null }
            if let opening=callTaskOpeningID,removedTaskIDs.contains(opening) { callTaskOpeningID=nil }
            transcriptPositions.removeValue(forKey:id);pendingCatalogRows.removeValue(forKey:id)
            metadata.removeValue(forKey:id);sessions.removeAll{$0.id == id}
            companionTurnIDs.removeValue(forKey:id);companionEvents.removeValue(forKey:id)
            commandCatalogs.removeValue(forKey:id);loadedSessionIDs.remove(id);liveConversations.removeValue(forKey:id)
            codeSideChats.removeValue(forKey:id)
            codePaneSessionIDs.removeAll { $0 == id }; if codePaneSessionIDs.count < 2 { codePaneSessionIDs = [] }
            defaults.removeObject(forKey:"questionAnswers."+id)
            if defaults.string(forKey:"lastSession.\(profile)") == id { defaults.removeObject(forKey:"lastSession.\(profile)") }
        }
        defaults.set(deletedSessionIDs.sorted(),forKey:"deletedSessions."+profile)
        for id in metadata.keys where metadata[id]?.callParentID.map(deletedSessionIDs.contains) == true { metadata[id]?.callParentID=nil }
        companionRevision &+= 1;sessionCatalogRevision &+= 1;saveMetadata()
    }
    private func reconcileDeletedCallHistory(catalogIDs:Set<String>,owner:String,epoch:UUID,requestEpoch:UUID) async throws {
        // Absence from a paginated catalog is not deletion. Query the actual
        // store before removing legacy parent records reconstructed by workers.
        let candidates=Array(metadata.keys.filter { id in
            let live=liveConversations[id]
            return metadata[id]?.isCompanionHistory == true && !catalogIDs.contains(id) && pendingCatalogRows[id] == nil &&
                live?.isRunning != true && live?.isSubmitting != true && !(id == sessionID && (isRunning || isSubmitting))
        }.sorted().prefix(1000))
        guard !candidates.isEmpty else { return }
        var existing=Set<String>()
        if let sessionLibraryTransport {
            for id in candidates where try await sessionLibraryTransport.exists(id) { existing.insert(id) }
        } else {
            let reply=try await DesktopBridge.call("session_library",fields:["profile":.string(owner),"action":.string("exists"),"ids":.array(candidates.map(JSON.string))])
            guard case .array(let values)=reply["existingIDs"],values.allSatisfy({ candidates.contains($0.string) }) else { throw RPCError("Pi 未能核对通话是否仍存在") }
            existing=Set(values.map(\.string))
        }
        guard isConnected, profile == owner, connectionEpoch == epoch, listEpoch == requestEpoch, !Task.isCancelled else { return }
        let missing=Set(candidates).subtracting(existing)
        guard !missing.isEmpty else { return }
        evictDeletedSessions(missing)
        if let id=sessionID,missing.contains(id) { resetDeletedActiveConversation(duetChannelID: mode == .duet ? dotThread?.channelID : nil) }
    }

    /// Unconditionally detach a deleted active conversation across Chat, Code,
    /// and Duet. Never gated by `hasBlockingDialog` (confirmation/deletion sheet)
    /// or `canCreateConversation` so a deleted session can never remain on screen.
    private func resetDeletedActiveConversation(duetChannelID: String?) {
        let keepPage = page != .conversation ? page : nil
        conversationVoice?.end()
        conversationSendMotion.invalidate()
        antigravityHistoryNavigation = nil
        pendingCodeSection = nil
        codePaneSessionIDs = []
        pendingComposerRevision = UUID().uuidString
        if mode == .duet {
            dot.findOpen = false
            dot.callHistory = nil
            let targetChannel = duetChannelID.flatMap { id in
                dot.channels.first(where: { $0.id == id && !$0.archived })?.id
            } ?? (dotChannel.archived ? DotChannel.main.id : dotChannel.id)
            dot.pending = .init(profile: profile, channelID: targetChannel)
        } else {
            dot.pending = nil
        }
        nativeMenuDepth = 0
        if mode == .code, let origin = codeOriginWorkspace { workspace = origin }
        showModelPicker = false; showEffortPicker = false; showApprovalPicker = false
        modelCatalogError = nil; approvalError = nil; planning = false
        homeSuggestion = nil; draftPreview = nil; showChatActivity = false
        reasoning = nil; reasoningError = nil
        editingUserID = nil; editingMessageText = ""
        page = keepPage ?? (mode == .bot ? .botHome : .conversation)
        approval = nil; piThoughtLevels = []
        sessionID = nil; sessionTitle = mode == .code ? "New code session" : "New chat"
        desktopState = .null; toolPresentations = [:]; showContextUsage = false
        defaults.removeObject(forKey: "lastSession.\(profile)")
        queuedPrompts = []; interruptForQueuedPrompt = false
        keepCodeAwake = false; codeUseWorktree = false; codeAdditionalFolders = []
        codeOriginWorkspace = nil; lastTurnUsage = nil
        transcript = Transcript(); seenDeliverableIDs = []
        questions = []; submittedQuestionBatches = [:]; questionAnswers = [:]
        attachments = []; draft = ""; resetArtifactPreview(); lastStopReason = ""
        showInspector = false; showCodeChanges = false; showCodeTerminal = false
        showCodeSubagents = false; codeExpandedPane = nil
        turnStartedAt = nil; lastCompletedAt = nil
        isLoading = false; loadingTranscript = nil
        isRunning = false; isSubmitting = false; isCancelling = false
        commands = []; permissions = []
        if mode == .duet, let destination = dot.pending?.channelID {
            restorePrompt(dot.drafts.removeValue(forKey: destination))
        }
        composerFocusRevision += 1
    }
    private func restoreDeletedSessions() {
        deletedSessionIDs=Set(defaults.stringArray(forKey:"deletedSessions."+profile) ?? [])
        for id in deletedSessionIDs { metadata.removeValue(forKey:id) }
        for id in metadata.keys where metadata[id]?.callParentID.map(deletedSessionIDs.contains) == true { metadata[id]?.callParentID=nil }
    }
    private func saveMetadata() {
        for id in deletedSessionIDs { metadata.removeValue(forKey:id) }
        sessionRecords = metadata
        if let data = try? JSONEncoder().encode(metadata) {
            defaults.set(data, forKey: "sessionMetadata")
            try? data.write(to: sessionIndexURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sessionIndexURL.path)
        }
    }
}

extension AppStore {
    var desktopCodeCommands: [JSON] {
        let local: [(String, String)] = [("btw", "侧聊"), ("recap", "回顾当前会话"), ("rewind", "审阅对话回退"),
            ("rewind-files", "审阅文件检查点"), ("doctor", "检查 Pi 配置"), ("skill-doctor", "查看技能与上下文用量"), ("insights", "查看实际用量统计"), ("mods", "管理界面模组"), ("output-style", "设置回复风格")]
        let names = Set(local.map(\.0))
        return local.map { .object(["name": .string($0.0), "description": .string(InterfaceLanguage.text($0.1, locale: interfaceLocale))]) } + commands.filter { !names.contains($0["name"].string) }
    }
    func refreshDesktopMods() {
        desktopModAcknowledgements = []; desktopModError = nil
        let directory = DesktopUIMod.directory(profile: profile)
        var found = DesktopUIMod.bundled
        for folder in ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard found.count < 8, let values = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]), values.isDirectory == true, values.isSymbolicLink != true else { continue }
            do { let mod = try DesktopUIMod.read(folder); guard !found.contains(where: { $0.id == mod.id }) else { continue }; found.append(mod) }
            catch { desktopModError = folder.lastPathComponent + ": " + error.localizedDescription }
        }
        desktopUIMods = found; desktopModsRevision &+= 1
    }
    func desktopModEnabled(_ id: String) -> Bool {
        guard let mod = desktopUIMods.first(where: { $0.id == id }) else { return false }
        return defaults.dictionary(forKey: "uiMods.enabled." + profile)?[id] as? String == mod.revision
    }
    var hasEnabledDesktopMods: Bool { desktopUIMods.contains { desktopModEnabled($0.id) } }
    var desktopModStores: [String: JSON] {
        defaults.data(forKey: "uiMods.stores." + profile).flatMap { try? JSONDecoder().decode([String: JSON].self, from: $0) } ?? [:]
    }
    func handleDesktopModAction(_ action: String, value: String, manager: Bool) {
        switch action {
        case "modToggle" where manager:
            guard let mod = desktopUIMods.first(where: { $0.id == value }) else { return }
            var enabled = defaults.dictionary(forKey: "uiMods.enabled." + profile) as? [String: String] ?? [:]
            if desktopModEnabled(mod.id) { enabled.removeValue(forKey: mod.id) } else { enabled[mod.id] = mod.revision }
            defaults.set(enabled, forKey: "uiMods.enabled." + profile); desktopModsRevision &+= 1
        case "modReload" where manager: refreshDesktopMods()
        case "modCreate" where manager:
            let destination = DesktopUIMod.directory(profile: profile)
            newCodeConversation(in: workspace)
            draft = "帮我创建一个本地界面模组。先问我希望如何改变界面，再在 \(destination.path) 下创建独立模组目录。使用 .claude-plugin/plugin.json（name、displayName、description），hooks/hooks.json（modules: [\"./register.js\"]）和单文件 hooks/register.js，导出 register(on)。这是 Pi 的 UI Mods 适配器：支持 session.start/end/measure、turn.start/complete、command.run、ui.render/press/input/select/close；$.ui.resolve 返回 Box、Text、Button、Input、Select、Svg，支持 ui.open/close/invalidate('ui.render')、command.register、store.get/set/delete/keys、session.id/cwd/model/usage/turns、agent.list、clock.now。用 AbovePrompt 或 Pane 渲染，交互控件使用稳定 key。store 写入须等待 await。只能扩展界面，不能调用模型、工具、进程、网络、权限或修改主提示词；不要 import 外部模块。完成后提醒我在模组管理中重新加载并启用。"
            composerFocusRevision += 1; showDesktopMods = false
        case "modImport" where manager:
            let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = false
            panel.message = InterfaceLanguage.text("选择界面模组目录", locale: interfaceLocale)
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            do {
                let mod = try DesktopUIMod.read(folder)
                guard !desktopUIMods.contains(where: { $0.id == mod.id && $0.builtin }) else { throw RPCError("内置模组不能被覆盖，请使用其他名称。") }
                let destination = DesktopUIMod.directory(profile: profile).appendingPathComponent(mod.id)
                guard destination.resolvingSymlinksInPath() == destination.standardizedFileURL else { throw RPCError("模组安装路径无效。") }
                for name in [".claude-plugin", "hooks"] { try FileManager.default.createDirectory(at: destination.appendingPathComponent(name), withIntermediateDirectories: true) }
                let manifest = JSON.object(["name": .string(mod.id), "displayName": .string(mod.name), "description": .string(mod.description)])
                try Data(manifest.pretty.utf8).write(to: destination.appendingPathComponent(".claude-plugin/plugin.json"), options: .atomic)
                try Data("{\"modules\":[\"./register.js\"]}".utf8).write(to: destination.appendingPathComponent("hooks/hooks.json"), options: .atomic)
                try Data(mod.source.utf8).write(to: destination.appendingPathComponent("hooks/register.js"), options: .atomic)
                refreshDesktopMods()
            } catch { desktopModError = error.localizedDescription }
        case "modStore" where !manager:
            guard let data = value.data(using: .utf8), let request = try? JSONDecoder().decode(JSON.self, from: data) else { return }
            let requestID = request["requestID"].string
            guard !requestID.isEmpty, requestID.utf8.count <= 120 else { return }
            var ack: [String: JSON] = ["requestID": .string(requestID)]
            do {
                let id = request["modID"].string, key = request["key"].string
                guard desktopModEnabled(id), desktopUIMods.contains(where: { $0.id == id && $0.revision == request["revision"].string }), !key.isEmpty, key.utf8.count <= 128 else { throw RPCError("模组或存储请求已失效。") }
                var all = desktopModStores
                var own: [String: JSON] = [:]; if case .object(let saved) = all[id] { own = saved }
                if request["remove"] == .bool(true) { own.removeValue(forKey: key) } else { own[key] = request["value"] }
                guard own.count <= 128 else { throw RPCError("模组存储最多包含 128 个键。") }
                all[id] = .object(own)
                let saved = try JSONEncoder().encode(all); guard saved.count <= 256 * 1024 else { throw RPCError("界面模组存储已达到上限。") }
                defaults.set(saved, forKey: "uiMods.stores." + profile); ack["value"] = .object([:])
            } catch { ack["error"] = .string(error.localizedDescription) }
            desktopModAcknowledgements = Array((desktopModAcknowledgements + [.object(ack)]).suffix(32))
        case "modHeight" where !manager:
            guard let height = Double(value), height.isFinite else { return }
            desktopModsHeight = min(360, max(24, height))
        case "error": desktopModError = value
        default: break
        }
    }
    func codeEscape() -> Bool {
        let now = Date.timeIntervalSinceReferenceDate, double = now - codeEscapeAt < 0.45
        codeEscapeAt = now
        guard double else { return false }
        Task { await reviewCodeRewind(files: false, count: 1) }; return true
    }
    private func handleDesktopCodeCommand() async -> Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
        guard let command = parts.first else { return false }
        switch command {
        case "/output-style":
            let owner = profile, session = sessionID
            let set: (String) throws -> Void = { [weak self] value in
                guard let self, self.profile == owner, self.sessionID == session, self.mode == .code, !self.busy else { throw RPCError("会话已改变，请重新选择回复风格。") }
                guard value.count <= 1000 else { throw RPCError("回复风格最多包含 1000 个字符。") }
                let presets = ["default": "", "concise": "Keep responses brief and direct. Include the result and essential caveats; expand when the user asks.", "explanatory": "Explain the reasoning and relevant concepts with concrete examples, scaled to the user's question."]
                let style = presets[value.lowercased()] ?? value
                self.defaults.set(style, forKey: "code.outputStyle." + owner)
                if let session { self.metadata[session]?.outputStyle = style; self.saveMetadata() }
            }
            if parts.count > 1 { do { try set(parts[1]); draft = "" } catch { self.error = error.localizedDescription } }
            else {
                draft = ""
                presentConfirmation(.init(title: "回复风格", message: "输入 default、concise、explanatory，或自定义风格。下次发送时生效。", confirmLabel: "应用", field: .init(label: "风格", value: codeOutputStyle.isEmpty ? "default":codeOutputStyle, maximum: 1000)) { value in try set(value) })
            }
            return true
        case "/mods": draft = ""; showDesktopMods = true; return true
        case "/btw": return false // The existing non-interrupting side-question path owns this command.
        case "/recap":
            guard codeSideChatAvailable else { return true }
            updateCodeSideChatDraft("请根据当前会话的实际上下文，简要回顾目标、已完成的工作、尚未解决的问题和下一步。不要执行任务或调用工具。")
            draft = ""; await askCodeSideChat(); return true
        case "/doctor": draft = ""; cliRequest = .init(title: "Pi Doctor", arguments: ["doctor"]); return true
        case "/skill-doctor":
            draft = ""; showContextUsage = true; showCodeEnvironment = true
            if let id = sessionID { updateCodeRailPreferences(JSON.object(["kind": .string("open"), "scope": .string(id), "section": .string("context"), "open": .bool(true)]).pretty, session: id) }
            return true
        case "/insights": draft = ""; openSettings("usage"); return true
        case "/rewind", "/rewind-files":
            let count = parts.count == 1 ? 1:Int(parts[1]) ?? 0
            guard count > 0 else { error = "请输入要回退的轮数。"; return true }
            draft = ""; await reviewCodeRewind(files: command == "/rewind-files", count: count); return true
        default: return false
        }
    }
    var codeOutputStyle: String { sessionID.flatMap { metadata[$0]?.outputStyle } ?? defaults.string(forKey: "code.outputStyle." + profile) ?? "" }
    private func reviewCodeRewind(files: Bool, count: Int) async {
        guard mode == .code, !busy, !isSubmitting, isConnected, let id = sessionID else { return }
        let users = transcript.items.filter { $0.isDialogueBoundary }, epoch = connectionEpoch, owner = profile
        guard count > 0, count <= users.count else { error = "没有对应的对话轮次。"; return }
        let ordinal = users.count - count, user = users[ordinal]
        do {
            if files {
                let preview = try await DesktopBridge.call("preview", session: id, fields: ["ordinal": .number(Double(ordinal)), "text": .string(user.text)])
                guard connectionEpoch == epoch, profile == owner, sessionID == id else { return }
                let rows = preview["files"].array
                guard !rows.isEmpty else { error = "此轮没有可恢复的文件检查点。"; return }
                let detail = rows.map { $0["path"].string + ($0["conflict"] == .bool(true) ? " · " + $0["error"].string:"") }.joined(separator: "\n")
                presentConfirmation(.init(title: "恢复文件检查点？", message: "恢复所选轮次之前由文件工具修改的内容。外部改动会保留；终端命令和外部操作不在文件检查点内。", detail: detail, confirmLabel: "恢复文件") { [weak self] _ in
                    guard let self, self.connectionEpoch == epoch, self.profile == owner, self.sessionID == id, !self.busy else { throw RPCError("会话已改变，请重新审阅。") }
                    _ = try await DesktopBridge.call("restore", session: id, fields: ["ordinal": .number(Double(ordinal)), "fingerprint": preview["fingerprint"]])
                    await self.refreshDesktopState(); self.collectArtifacts()
                })
            } else {
                presentConfirmation(.init(title: "回退这段对话？", message: "在新分支中移除最近 \(count) 轮。原对话仍会保留；工作区文件保持当前状态。", detail: String(user.text.prefix(1000)), confirmLabel: "创建回退分支") { [weak self] _ in
                    guard let self, self.connectionEpoch == epoch, self.profile == owner, self.sessionID == id, !self.busy else { throw RPCError("会话已改变，请重新审阅。") }
                    try await self.forkBeforeEditing(userID: user.id)
                    self.sessionTitle = self.sessionTitle + " · " + InterfaceLanguage.text("回退", locale: self.interfaceLocale)
                    self.registerWorkspaceSession(self.sessionID!); self.recordSession(); self.parkCurrentConversation()
                })
            }
        } catch { self.error = error.localizedDescription }
    }
    var activeBot: BotCoworker? { botCoworkers.first { $0.sessionID == sessionID } }
    var activeBotRoom: BotRoom? { botRooms.first { $0.id == botRoomID } }
    var activeCoworkers: [BotCoworker] { botCoworkers.filter { !$0.archived }.sorted { $0.pinned != $1.pinned ? $0.pinned : $0.createdAt < $1.createdAt } }
    var botRoomSessions: Set<String> { Set(activeBotRoom?.sessions.values.map { $0 } ?? []) }
    var botPendingDecisions: [ClawdCallPermission] { companionPermissions(sessions: botRoomSessions) }
    func botIsWorking(_ bot: BotCoworker) -> Bool {
        navigationActivity(bot.sessionID).running || botTasks.contains { $0["targetID"].string == bot.id && ["running", "stopping"].contains($0["status"].string) } ||
        botActivity.contains { $0["sessionID"].string == bot.sessionID && !$0["pending"].array.isEmpty }
    }
    func botAvatarState(_ bot: BotCoworker, at date: Date = .now, activity: DesktopClawdActivity? = nil) -> String {
        if bot.creating { return "spawning" }
        if bot.clearing { return "retiring" }
        if !bot.readError.isEmpty { return "error" }
        if bot.createdAt > 0, date.timeIntervalSince1970 - bot.createdAt < 1.2 { return "spawning" }
        let outgoing = botLinks.first { $0["sourceID"].string == bot.id && ["queued", "claimed"].contains($0["status"].string) }
        let incoming = botLinks.first { $0["targetID"].string == bot.id && ["queued", "claimed"].contains($0["status"].string) }
        if outgoing?["status"].string == "queued" { return "sending" }
        if incoming?["status"].string == "queued" { return "receiving" }
        if outgoing != nil || incoming != nil { return "collaborating" }
        if botTasks.contains(where: { $0["targetID"].string == bot.id && ["queued", "running", "stopping"].contains($0["status"].string) }) { return "collaborating" }
        if let activity = activity ?? companionConversation(bot.sessionID, at: date)?.activity {
            switch activity.phase {
            case .notification: return "approval"
            case .error: return "error"
            case .thinking: return "thinking"
            case .working, .juggling, .carrying: return "working"
            default: break
            }
        }
        if botActivity.contains(where: { $0["sessionID"].string == bot.sessionID && !$0["pending"].array.isEmpty }) { return "thinking" }
        if botLinks.contains(where: { $0["sourceID"].string == bot.id && $0["status"].string == "settled" && date.timeIntervalSince1970 - Double($0["updatedAt"].integer ?? 0) < 4 }) { return "receiving" }
        return "idle"
    }
    func botCollaborationName(_ bot: BotCoworker) -> String? {
        guard activeCoworkers.contains(where: { $0.id == bot.id }),
              let link = botLinks.filter({ [$0["sourceID"].string, $0["targetID"].string].contains(bot.id) && ["queued", "claimed"].contains($0["status"].string) }).sorted(by: {
                  ($0["updatedAt"].integer ?? 0, $0["id"].string) > ($1["updatedAt"].integer ?? 0, $1["id"].string)
              }).first else { return nil }
        let other = link["sourceID"].string == bot.id ? link["targetID"].string : link["sourceID"].string
        return activeCoworkers.first { $0.id == other }?.name
    }
    private func botRPC(_ action: String, fields: [String: JSON] = [:], requestID: String? = nil) async throws -> JSON {
        var params = fields; params["action"] = .string(action)
        if let requestID { params["request_id"] = .string(requestID) }
        do {
            if let botTransport { return try await botTransport(params) }
            let timeout: TimeInterval = ["room_snapshot", "private_exchange"].contains(action) ? 12 : ["create", "bootstrap", "clear", "delete", "message"].contains(action) ? 120 : 30
            return try await client.request("_plaude/bots", params: params, timeout: timeout)
        } catch let failure as RPCError where failure.data["code"].string == "bot_gateway_unavailable" ||
            (failure.data["code"].string.isEmpty && failure.data["error"].string.hasPrefix("Gateway could not start:")) {
            throw RPCError(botGatewayUnavailableMessage, data: .object(["code": .string("bot_gateway_unavailable")]))
        } catch let failure as RPCError where failure.data["code"].string == "bot_lifecycle_busy" {
            throw RPCError(InterfaceLanguage.text("同事的管理操作仍在进行，请稍后重试。", locale: interfaceLocale))
        } catch let failure as RPCError where failure.data["code"].string == "bot_room_ambiguous_mention" {
            throw RPCError(InterfaceLanguage.text("群内有同名成员，请在群详情里选中具体同事后再发送。", locale: interfaceLocale))
        }
    }
    private var botGatewayUnavailableMessage: String {
        InterfaceLanguage.text("Pi 的 Bot 服务暂时不可用，请重试。", locale: interfaceLocale)
    }
    var botGatewayBannerCanRetry: Bool { botError == botGatewayUnavailableMessage }
    private func botReadErrorMessage(_ diagnostic: String) -> String {
        diagnostic.hasPrefix("Gateway could not start:") ? botGatewayUnavailableMessage : diagnostic
    }
    func retryBotGatewayBanner() async {
        guard mode == .bot, isConnected, botGatewayBannerCanRetry, !botWorking else { return }
        let bootstrap = botBootstrapRetry
        botError = nil
        if bootstrap?.owner == profile, bootstrap?.epoch == connectionEpoch, bootstrap?.page == page {
            await beginBotTeam()
        } else if botRoomReadFailed {
            retryBotRoomRead()
        } else {
            await refreshBotTeam()
        }
    }
    func observeBotOperation(_ bot: BotCoworker) async {
        let ticket = UUID(), owner = profile, connection = connectionEpoch
        botOperationEpoch = ticket; botOperation = .init(botID: bot.id, sessionID: bot.sessionID)
        defer {
            if botOperationEpoch == ticket { botOperation = .init(botID: bot.id, sessionID: bot.sessionID); botOperationExpanded = false }
        }
        while !Task.isCancelled {
            guard profile == owner, connectionEpoch == connection, botOperationEpoch == ticket,
                  botInspectedCoworker?.id == bot.id, botInspectedCoworker?.sessionID == bot.sessionID, !bot.archived, !bot.clearing, !bot.creating else { return }
            await refreshBotOperation(bot, ticket: ticket, owner: owner, connection: connection)
            do { try await Task.sleep(for: .seconds(botOperation.isRunning ? 0.75 : 1.4)) } catch { return }
        }
    }
    private func refreshBotOperation(_ bot: BotCoworker, ticket: UUID, owner: String, connection: UUID) async {
        guard isConnected else {
            let unavailable = BotOperationSnapshot(botID: bot.id, sessionID: bot.sessionID, phase: "unavailable")
            if botOperation != unavailable { botOperation = unavailable }
            return
        }
        do {
            let response = try await botRPC("operation_snapshot", fields: ["bot_id": .string(bot.id), "session_id": .string(bot.sessionID), "known_frame_id": .string(botOperation.frameID)])
            guard !Task.isCancelled, botOperationEpoch == ticket, profile == owner, connectionEpoch == connection,
                  botInspectedCoworker?.id == bot.id, botInspectedCoworker?.sessionID == bot.sessionID else { return }
            let next = BotOperationSnapshot.decode(response, bot: bot, previous: botOperation)
                ?? .init(botID: bot.id, sessionID: bot.sessionID, phase: "unavailable")
            if botOperation != next { botOperation = next }
        } catch {
            guard !Task.isCancelled, botOperationEpoch == ticket, profile == owner, connectionEpoch == connection,
                  botInspectedCoworker?.id == bot.id, botInspectedCoworker?.sessionID == bot.sessionID else { return }
            let unavailable = BotOperationSnapshot(botID: bot.id, sessionID: bot.sessionID, phase: "unavailable")
            if botOperation != unavailable { botOperation = unavailable }
        }
    }
    private func botMutationRequest(_ action: String, fields: [String: JSON]) -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        let payload = (try? encoder.encode(fields)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let key = "botMutation." + profile + "." + action
        if let pending = defaults.dictionary(forKey: key), pending["payload"] as? String == payload, let id = pending["id"] as? String { return id }
        let id = UUID().uuidString
        defaults.set(["id": id, "payload": payload], forKey: key); return id
    }
    private var pendingBotCreation: [String: JSON]? {
        guard let payload = defaults.dictionary(forKey: "botMutation." + profile + ".create")?["payload"] as? String else { return nil }
        return try? JSONDecoder().decode([String: JSON].self, from: Data(payload.utf8))
    }
    private func cancelBotRoomObservations() {
        for task in botRoomObservations.values { task.cancel() }
        botRoomObservations.removeAll()
    }
    private func reconcileBotRoomObservations(refresh roomID: String? = nil) {
        guard isConnected, !shuttingDown else { cancelBotRoomObservations(); return }
        var watched = Set([botRoomID].compactMap { $0 })
        if let call = botVoice, call.active, call.owner == profile, case .room(let id, _) = call.target {
            watched.insert(id)
        }
        watched.formIntersection(botRooms.map(\.id))
        for id in Array(botRoomObservations.keys) where !watched.contains(id) || id == roomID {
            botRoomObservations.removeValue(forKey: id)?.cancel()
        }
        let owner = profile, epoch = connectionEpoch
        for id in watched where botRoomObservations[id] == nil {
            botRoomObservations[id] = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self, self.isConnected, self.profile == owner, self.connectionEpoch == epoch,
                          let room = self.botRooms.first(where: { $0.id == id }) else { return }
                    await self.readBotRoom(room, owner: owner, epoch: epoch)
                    let interval: Duration = self.botRoomIsWorking(room) ? .milliseconds(600) : .seconds(2)
                    do { try await Task.sleep(for: interval) } catch { return }
                }
            }
        }
    }
    private enum BotRoomReadResult { case loaded, revisionChanged, unavailable }

    @discardableResult private func readBotRoom(_ room: BotRoom, owner: String, epoch: UUID,
                                                authorized: () -> Bool = { true }) async -> BotRoomReadResult {
        func current() -> Bool {
            authorized() && !Task.isCancelled && isConnected && profile == owner && connectionEpoch == epoch &&
                botRooms.contains { $0.id == room.id && $0.revision == room.revision }
        }
        guard current() else { return .unavailable }
        let id = room.id, cursor = botRoomLogs[room.id]["cursor"].integer ?? 0
        do {
            let result = try await botRPC("room_snapshot", fields: ["room_id": .string(id),
                "room_revision": .string(room.revision), "after_seq": .number(Double(cursor))])
            guard current() else { return .unavailable }
            let receivedRevision = result["roomRevision"].string
            guard result["roomID"].string == id, !receivedRevision.isEmpty else {
                if !botRoomReadFailures.contains(id) { botRoomReadFailures.insert(id) }
                return .unavailable
            }
            guard receivedRevision == room.revision else {
                let updated = BotRoom(result["room"])
                if updated.id == id, updated.revision == receivedRevision,
                   let revision = Int(updated.revision), let previous = Int(room.revision), revision > previous,
                   let index = botRooms.firstIndex(where: { $0.id == id }) {
                    botRoomReadVersions[id] = UUID()
                    botRooms[index] = updated
                    reconcileBotRoomInspector()
                    reconcileBotRoomStops()
                    reconcileBotRoomObservations(refresh: id)
                    return .revisionChanged
                }
                if !botRoomReadFailures.contains(id) { botRoomReadFailures.insert(id) }
                Task { await refreshBotTeam() }
                return .revisionChanged
            }
            let log = result["roomLog"]
            guard let next = log["cursor"].integer, next >= cursor,
                  case .array(let events) = log["events"], case .object = result["roomState"],
                  case .array(let tasks) = result["tasks"], tasks.allSatisfy({ $0["roomID"].string == id }) else {
                if !botRoomReadFailures.contains(id) { botRoomReadFailures.insert(id) }
                return .unavailable
            }
            guard botRoomLogs[id]["cursor"].integer ?? 0 == cursor else { return .loaded }
            if botRoomReadFailures.contains(id) { botRoomReadFailures.remove(id) }
            botRoomReadVersions[id] = UUID()
            let existing = botRoomLogs[id]
            let previous = cursor == 0 ? [] : existing["events"].array
            let combined = cursor > 0 && events.isEmpty ? existing :
                JSON.object(["cursor": .number(Double(next)), "events": .array(previous + events)])
            let updatedLogs = mergedBotRoomValues(botRoomLogs, .object([id: combined]))
            let updatedStates = mergedBotRoomValues(botRoomStates, .object([id: result["roomState"]]))
            let byRoom = Dictionary(grouping: botTasks, by: { $0["roomID"].string })
            let updatedTasks = botRooms.flatMap { $0.id == id ? tasks : byRoom[$0.id, default: []] }
            guard botRoomLogs != updatedLogs || botRoomStates != updatedStates || botTasks != updatedTasks else { return .loaded }
            if botRoomLogs != updatedLogs { botRoomLogs = updatedLogs }
            if botRoomStates != updatedStates { botRoomStates = updatedStates }
            if botTasks != updatedTasks { playDeliveryChange(botTasks, updatedTasks); botTasks = updatedTasks }
            reconcileBotRoomStops()
            syncBotCallRooms(roomID: id)
            return .loaded
        } catch {
            if current(), !botRoomReadFailures.contains(id) { botRoomReadFailures.insert(id) }
            return .unavailable
        }
    }
    private func mergedBotRoomValues(_ previous: JSON, _ replacement: JSON, keeping included: (String) -> Bool = { _ in true }) -> JSON {
        var values: [String: JSON] = [:]
        if case .object(let saved) = previous { values = saved.filter { included($0.key) } }
        if case .object(let incoming) = replacement { values.merge(incoming) { _, latest in latest } }
        return .object(values)
    }
    var botRoomReadFailed: Bool { activeBotRoom.map { botRoomReadFailures.contains($0.id) } ?? false }
    func retryBotRoomRead() { if let id = botRoomID { reconcileBotRoomObservations(refresh: id) } }

    func refreshBotTeam() async {
        guard isConnected, !botRefreshRunning else { return }
        botRefreshRunning = true
        let epoch = connectionEpoch, owner = profile, readVersions = botRoomReadVersions, rosterVersions = botRosterWriteVersions
        let roomRosterRevision = botRoomRosterRevision
        defer { if connectionEpoch == epoch { botRefreshRunning = false } }
        do {
            let response = try await botRPC("list")
            guard connectionEpoch == epoch, profile == owner else { return }
            await applyBotTeam(response, epoch: epoch, roomReadVersions: readVersions, rosterWriteVersions: rosterVersions,
                               roomRosterRevision: roomRosterRevision)
            if connectionEpoch == epoch, profile == owner, botTeamReadError != nil { botTeamReadError = nil }
        } catch {
            let message = error.localizedDescription
            if connectionEpoch == epoch, profile == owner, botTeamReadError != message { botTeamReadError = message }
        }
    }
    private func startBotTeamUpdates() {
        botTeamUpdatesTask?.cancel()
        let owner = profile, epoch = connectionEpoch
        botTeamUpdatesTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isConnected, self.profile == owner, self.connectionEpoch == epoch else { return }
                await self.refreshBotTeam()
                let busy = self.mode == .bot || self.botRooms.contains(where: self.botRoomIsWorking) ||
                    self.botLinks.contains { ["queued", "claimed"].contains($0["status"].string) }
                do { try await Task.sleep(for: .seconds(busy ? 2 : 5)) } catch { return }
            }
        }
    }
    private func applyBotTeam(_ response: JSON, epoch: UUID, roomReadVersions: [String: UUID],
                              rosterWriteVersions: [String: UUID], roomRosterRevision: UUID) async {
        guard connectionEpoch == epoch else { return }
        if botTeamSnapshotScope?.profile != profile || botTeamSnapshotScope?.epoch != epoch {
            botTeamSnapshotScope = (profile, epoch)
        }
        let previousBots = botCoworkers
        let retired = Set(response["retiredSessionIDs"].array.map(\.string))
        if !retired.isEmpty {
            let selected = sessionID.map(retired.contains) == true
            evictDeletedSessions(retired)
            if selected { newConversation(.bot); page = .botTeam; scheduledTasks.configure(profile: profile) }
        }
        var coworkers = response["bots"].array.map(BotCoworker.init)
        for saved in previousBots where botRosterWriteVersions[saved.id] != rosterWriteVersions[saved.id] && !retired.contains(saved.sessionID) {
            if let index = coworkers.firstIndex(where: { $0.id == saved.id }) { coworkers[index] = saved }
            else { coworkers.append(saved) }
        }
        if botCoworkers != coworkers { botCoworkers = coworkers }
        if let exchange = botPrivateExchangeSelection, !ownsBotPrivateExchange(exchange) { dismissBotPrivateExchange() }
        let remaining = Set(botCoworkers.map(\.id))
        botRosterWriteVersions = botRosterWriteVersions.filter { remaining.contains($0.key) }
        for old in previousBots where !remaining.contains(old.id) || retired.contains(old.sessionID) { botInspectorEditing.discard(owner: profile, bot: old.id) }
        var roomsBehindFocusedRead = Set<String>()
        let staleRoomRoster = roomRosterRevision != botRoomRosterRevision
        let rooms = staleRoomRoster ? botRooms : response["rooms"].array.map { row in
            let room = BotRoom(row)
            if let focused = botRooms.first(where: { $0.id == room.id }), botRoomReadVersions[room.id] != nil,
               let newest = Int(focused.revision), let received = Int(room.revision), newest > received {
                roomsBehindFocusedRead.insert(room.id)
                return focused
            }
            return room
        }
        if botRooms != rooms { botRooms = rooms }
        if page == .artifacts, mode == .bot, let previous = artifactGalleryContext {
            let current = captureArtifactGallery()
            if previous.targetRevision != current.targetRevision {
                artifactGalleryContext = current; creativeRequest = nil
            }
        }
        if let peek = botPeekID, let old = previousBots.first(where: { $0.id == peek }),
           botConversationPreview?.sessionID != old.sessionID { dismissBotConversationPreview() }
        // Identical polls keep their maintenance work but leave the shared
        // view tree and already-loaded web documents alone.
        let validRoomIDs = Set(rooms.map(\.id))
        let preserved = validRoomIDs.filter { id in
            if staleRoomRoster || roomsBehindFocusedRead.contains(id) { return true }
            guard let version = botRoomReadVersions[id] else { return false }
            return botRoomObservations[id] != nil && !botRoomReadFailures.contains(id) || roomReadVersions[id] != version
        }
        botRoomReadVersions = botRoomReadVersions.filter { validRoomIDs.contains($0.key) }
        let incomingTasks = response["tasks"].array.filter { !preserved.contains($0["roomID"].string) }
        let tasksByRoom = Dictionary(grouping: incomingTasks + botTasks.filter { preserved.contains($0["roomID"].string) }, by: { $0["roomID"].string })
        let tasks = rooms.flatMap { tasksByRoom[$0.id, default: []] }
        let activity = response["activity"].array, linksWire = response["links"].array
        func incomingRoomValues(_ key: String) -> JSON {
            guard case .object(let values) = response[key] else { return .null }
            return .object(values.filter { validRoomIDs.contains($0.key) && !preserved.contains($0.key) })
        }
        let roomLogs = mergedBotRoomValues(botRoomLogs, incomingRoomValues("roomLogs"), keeping: validRoomIDs.contains)
        let roomStates = mergedBotRoomValues(botRoomStates, incomingRoomValues("roomStates"), keeping: validRoomIDs.contains)
        if botTasks != tasks { playDeliveryChange(botTasks, tasks); botTasks = tasks }
        if botActivity != activity { botActivity = activity }
        if botLinks != linksWire {
            let previous = botLinks
            playDeliveryChange(previous, linksWire)
            botLinks = linksWire
            if let exchange = botPrivateExchangeSelection, exchange.state == .loaded, exchange.phase?.active != true,
               privateExchangeLinks(previous, exchange: exchange) != privateExchangeLinks(linksWire, exchange: exchange) {
                botPrivateExchangeTask?.cancel()
                loadBotPrivateExchange(exchange)
            }
        }
        if botRoomLogs != roomLogs { botRoomLogs = roomLogs }
        if botRoomStates != roomStates { botRoomStates = roomStates }
        reconcileBotRoomObservations()
        reconcileBotRoomInspector()
        reconcileBotRoomStops()
        syncBotCallRooms()
        var links = botCoworkers.map { ($0.sessionID, $0, "") }
        for room in botRooms {
            for (id, sid) in room.sessions {
                if let bot = botCoworkers.first(where: { $0.id == id }) { links.append((sid, bot, room.id)) }
            }
        }
        var changed = false
        for (sid, bot, room) in links where !sid.isEmpty && !deletedSessionIDs.contains(sid) {
            if registerBotSession(sid, bot: bot, room: room.isEmpty ? nil : room) { changed = true }
            let active = botActivity.contains { $0["sessionID"].string == sid && !$0["pending"].array.isEmpty }
            guard active, sid != sessionID, liveConversations[sid] == nil, botTransport == nil else { continue }
            var live = LiveConversation(); live.mode = .bot; live.title = bot.name; live.workspace = bot.workspace
            liveConversations[sid] = live
            do {
                let result = try await client.request("session/load", params: ["sessionId": .string(sid), "cwd": .string(bot.workspace), "mcpServers": .array([])])
                guard connectionEpoch == epoch, !deletedSessionIDs.contains(sid) else { return }
                liveConversations[sid]?.loaded = true; loadedSessionIDs.insert(sid)
                liveConversations[sid]?.models = result["models"]["availableModels"].array.map(ModelChoice.init)
                liveConversations[sid]?.modelID = result["models"]["currentModelId"].string
            } catch { liveConversations.removeValue(forKey: sid) }
        }
        if changed { saveMetadata() }
    }
    @discardableResult private func registerBotSession(_ id: String, bot: BotCoworker, room: String? = nil) -> Bool {
        guard !id.isEmpty, !deletedSessionIDs.contains(id) else { return false }
        let title = room.map { key in bot.name + " · " + (botRooms.first { $0.id == key }?.name ?? "") } ?? bot.name
        var record = metadata[id] ?? SessionMetadata(mode: .bot, cwd: bot.workspace)
        let changed = record.title != title || record.mode != .bot || record.botID != bot.id || record.botRoomID != room
        if changed {
            record.mode = .bot; record.title = title; record.botID = bot.id; record.botRoomID = room
            metadata[id] = record
        }
        if !sessions.contains(where: { $0.id == id }) {
            let summary = SessionSummary(id: id, title: title, cwd: bot.workspace, updatedAt: "")
            sessions.append(summary); pendingCatalogRows[id] = summary
        }
        return changed
    }
    func openBot(_ id: String, userInitiated: Bool = false) async {
        guard let bot = activeCoworkers.first(where: { $0.id == id }), !bot.sessionID.isEmpty else { return }
        guard bot.readError.isEmpty else { botError = botReadErrorMessage(bot.readError); return }
        if userInitiated, page == .conversation, sessionID != bot.sessionID, isConnected, !isLoading, !isSubmitting, !isConnecting { playInterfaceCue(.workspaceTab) }
        if botPrivateExchangeSelection != nil { dismissBotPrivateExchange(); dismissBotConversationPreview() }
        let owner = profile, epoch = connectionEpoch
        await openSession(.init(id: bot.sessionID, title: bot.name, cwd: bot.workspace, updatedAt: ""))
        if profile == owner, connectionEpoch == epoch, sessionID == bot.sessionID { mode = .bot; page = .conversation; botRoomID = nil; scheduledTasks.configure(profile: bot.id); restoreBotVoiceInput(.coworker(id: bot.id, session: bot.sessionID)); composerFocusRevision += 1 }
    }

    func showBotPrivateExchange(_ deliveryID: String, peerID: String, sourceSessionID: String,
                                viewerID: String, returnFocus: @escaping () -> Void) {
        guard botPrivateExchangeConnectionEpoch != nil, !hasBlockingDialog,
              BotPrivateExchangeSelection.validDeliveryID(deliveryID) else { return }
        let matching = botLinks.filter {
            $0["id"].string == deliveryID && $0["kind"].string == "message"
        }
        guard matching.count <= 1 else { return }
        let linked = matching.first
        let roster = activeCoworkers.filter { !$0.creating && !$0.clearing && !$0.sessionID.isEmpty && !deletedSessionIDs.contains($0.sessionID) }
        // The transcript bridge can supply both coordinates from a verified
        // historical tool receipt outside the roster's bounded live links.
        guard let source = roster.first(where: { $0.sessionID == sourceSessionID }),
              let peer = roster.first(where: { $0.id == peerID }), source.id != peer.id,
              linked.map({ $0["sourceID"].string == source.id && $0["targetID"].string == peer.id }) ?? true else { return }
        let selection = BotPrivateExchangeSelection(deliveryID: deliveryID, source: source, peer: peer,
                                                    viewerID: viewerID == peer.id ? peer.id : source.id)
        dismissBotPrivateExchange()
        botPrivateExchangeReturnFocus = returnFocus
        botPrivateExchangeSelection = selection
        ClaudeUIAudio.shared.play(.panelOpen)
        loadBotPrivateExchange(selection)
    }

    func dismissBotPrivateExchange() {
        botPrivateExchangeTask?.cancel()
        botPrivateExchangeTask = nil
        botPrivateExchangeReturnFocus = nil
        if botPrivateExchangeSelection != nil { botPrivateExchangeSelection = nil }
    }

    func closeBotPrivateExchange() {
        let hadSelection = botPrivateExchangeSelection != nil
        let restore = botPrivateExchangeReturnFocus
        dismissBotPrivateExchange()
        if hadSelection { ClaudeUIAudio.shared.play(.panelClose) }
        DispatchQueue.main.async { restore?() }
    }

    func retryBotPrivateExchange() {
        guard let selection = botPrivateExchangeSelection, selection.state == .unavailable else { return }
        var reading = selection
        reading.state = .loading
        botPrivateExchangeSelection = reading
        botPrivateExchangeTask?.cancel()
        loadBotPrivateExchange(reading)
    }

    private func ownsBotPrivateExchange(_ selection: BotPrivateExchangeSelection) -> Bool {
        botPrivateExchangeConnectionEpoch != nil && [selection.source, selection.peer].allSatisfy { bot in
            !deletedSessionIDs.contains(bot.sessionID) && botCoworkers.contains {
                $0.id == bot.id && $0.sessionID == bot.sessionID && $0.revision == bot.revision && !$0.archived && !$0.creating && !$0.clearing
            }
        }
    }

    private func privateExchangeLinks(_ links: [JSON], exchange: BotPrivateExchangeSelection) -> [JSON] {
        let source = exchange.source.id, peer = exchange.peer.id
        return links.filter { link in
            let sender = link["sourceID"].string, recipient = link["targetID"].string
            return link["kind"].string == "message" && (sender == source && recipient == peer || sender == peer && recipient == source)
        }
    }

    private func loadBotPrivateExchange(_ selection: BotPrivateExchangeSelection) {
        guard let epoch = botPrivateExchangeConnectionEpoch else { return }
        let source = selection.source, peer = selection.peer
        let fields: [String: JSON] = ["delivery_id": .string(selection.deliveryID),
            "source_id": .string(source.id), "source_session_id": .string(source.sessionID), "source_revision": .string(source.revision),
            "peer_id": .string(peer.id), "peer_session_id": .string(peer.sessionID), "peer_revision": .string(peer.revision)]
        botPrivateExchangeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.botPrivateExchangeSelection?.id == selection.id,
                      self.botPrivateExchangeConnectionEpoch == epoch, self.ownsBotPrivateExchange(selection) else { return }
                let response = try? await self.botRPC("private_exchange", fields: fields)
                guard !Task.isCancelled, var current = self.botPrivateExchangeSelection, current.id == selection.id,
                      self.botPrivateExchangeConnectionEpoch == epoch, self.ownsBotPrivateExchange(selection) else { return }
                guard let response, response["deliveryID"].string == selection.deliveryID,
                      response["sourceID"].string == source.id, response["sourceSessionID"].string == source.sessionID,
                      response["sourceRevision"].string == source.revision, response["peerID"].string == peer.id,
                      response["peerSessionID"].string == peer.sessionID, response["peerRevision"].string == peer.revision,
                      let phase = BotPrivateExchangeSelection.Phase(status: response["status"].string),
                      case .array(let rows) = response["entries"] else {
                    current.state = .unavailable
                    self.botPrivateExchangeSelection = current
                    return
                }
                let participants: Set<String> = [source.id, peer.id]
                var seen = Set<String>()
                current.entries = rows.prefix(48).compactMap { BotPrivateExchangeEntry($0, participantIDs: participants) }
                    .filter { seen.insert($0.id).inserted }
                current.state = .loaded
                current.phase = phase == .replied && !current.entries.contains(where: {
                    $0.deliveryID == selection.deliveryID && $0.id.hasSuffix(":reply")
                }) ? nil : phase
                if self.botPrivateExchangeSelection != current { self.botPrivateExchangeSelection = current }
                guard phase.active else { return }
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            }
        }
    }

    private func botRailPreviewTarget(kind: String, id: String) -> BotRailPreviewTarget? {
        guard mode == .bot, !botWorking else { return nil }
        if kind == "coworker", let bot = activeCoworkers.first(where: { $0.id == id }),
           !bot.creating, !bot.clearing, bot.readError.isEmpty, !bot.sessionID.isEmpty,
           !deletedSessionIDs.contains(bot.sessionID) {
            return .init(profile: profile, kind: kind, id: id, revision: bot.revision, session: bot.sessionID, name: bot.name)
        }
        if kind == "room", let room = botRooms.first(where: { $0.id == id }) {
            return .init(profile: profile, kind: kind, id: id, revision: room.revision, session: "", name: room.name)
        }
        return nil
    }
    private func botRailPreviewLocal(_ target: BotRailPreviewTarget) -> (BotRailPreviewEntry, Bool) {
        var latest: BotRailPreviewEntry?
        if target.kind == "coworker" {
            let live = liveConversations[target.session]
            let question = target.session == sessionID ? questions.last : live?.questions.last
            let pending = target.session == sessionID ? permissions : live?.permissions ?? []
            if let question {
                let items = target.session == sessionID ? transcript.items : live?.transcript.items ?? []
                let prompt = items.first(where: { $0.id == question.itemID })?.input["questions"].array.first?["question"].string ?? ""
                let text = [question.request.message, prompt, question.request.schema["description"].string]
                    .first(where: { !BotRailPreviewEntry.excerpt($0).isEmpty })
                    ?? InterfaceLanguage.text("等待你的回答", locale: interfaceLocale)
                return (.init(source: "pending", text: text), false)
            }
            if !pending.isEmpty { return (.init(source: "pending", text: InterfaceLanguage.text("等待你的批准", locale: interfaceLocale)), false) }
            let value = target.session == sessionID ? draft : live?.draft ?? ""
            let files = target.session == sessionID ? attachments : live?.attachments ?? []
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (.init(source: "draft", text: value, role: "user"), false) }
            if let file = files.first { return (.init(source: "draft", text: file.url.lastPathComponent, role: "user"), false) }
            if let quote = quoteDrafts[target.session].first { return (.init(source: "draft", text: quote.text, role: "user"), false) }
            if botHomeTarget == .coworker(target.id) {
                if !botSetup.goal.isEmpty { return (.init(source: "draft", text: botSetup.goal, role: "user"), false) }
                if let file = botSetup.files.first { return (.init(source: "draft", text: file.url.lastPathComponent, role: "user"), false) }
            }
            let items = target.session == sessionID ? transcript.items : live?.transcript.items ?? []
            latest = BotRailPreviewEntry.latest(items: items, speaker: target.id, name: target.name)
        } else {
            let actions = botRoomStates[target.id]["driver_status"]["pending_actions"].array
            if actions.contains(where: { $0["kind"].string == "approval" }) {
                return (.init(source: "pending", text: InterfaceLanguage.text("等待你的批准", locale: interfaceLocale)), false)
            }
            let value = botRoomID == target.id ? draft : botRoomDrafts[target.id]?.0 ?? ""
            let files = botRoomID == target.id ? attachments : botRoomDrafts[target.id]?.1 ?? []
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (.init(source: "draft", text: value, role: "user"), false) }
            if let file = files.first { return (.init(source: "draft", text: file.url.lastPathComponent, role: "user"), false) }
            if let quote = quoteDrafts["room:" + profile + ":" + target.id].first { return (.init(source: "draft", text: quote.text, role: "user"), false) }
            if botHomeTarget == .room(target.id) {
                if !botSetup.goal.isEmpty { return (.init(source: "draft", text: botSetup.goal, role: "user"), false) }
                if let file = botSetup.files.first { return (.init(source: "draft", text: file.url.lastPathComponent, role: "user"), false) }
            }
            let members = Set(botRooms.first(where: { $0.id == target.id })?.memberIDs ?? [])
            for event in botRoomLogs[target.id]["events"].array.suffix(96).reversed() {
                let kind = event["kind"].string, payload = event["payload"], speaker = payload["member_id"].string
                guard kind == "message.user" || kind == "message.member" && members.contains(speaker) else { continue }
                let timestamp = event["timestamp"].isNull ? event["created_at"] : event["timestamp"]
                let role = BotOperationalOrigin(roomEvent: event) != nil ? "system" : kind == "message.user" ? "user" : "assistant"
                let line = BotRailPreviewEntry(source: "reply", text: payload["text"].string,
                    atMs: BotRailPreviewEntry.number(timestamp) * 1000, role: role,
                    speakerID: kind == "message.member" ? speaker : "", speakerName: kind == "message.member" ? botCoworkers.first(where: { $0.id == speaker })?.name ?? "" : "")
                if line.visible { latest = line; break }
            }
        }
        let localKnown = latest.map { $0.atMs > 0 } ?? false
        if let cached = botRailPreviewCache[target.key], cached.target == target,
           Date.now.timeIntervalSince(cached.at) < 15, cached.value.visible,
           latest == nil || cached.value.atMs > latest!.atMs { latest = cached.value }
        let allowedSpeakers = target.kind == "room" ? Set(botRooms.first(where: { $0.id == target.id })?.memberIDs ?? []) : nil
        if let archived = botCalls.latestVisibleLine(owner: target.profile, targetKey: target.archiveKey, allowedSpeakers: allowedSpeakers),
           latest == nil || archived.atMs > latest!.atMs { latest = archived }
        return (latest ?? .init(source: "empty", text: ""), !localKnown)
    }
    func botRailPreview(kind: String, id: String) -> [String: Any]? {
        guard let target = botRailPreviewTarget(kind: kind, id: id) else { return nil }
        return botRailPreviewLocal(target).0.snapshot(target)
    }
    func cancelBotRailPreview(requestID: String) { botRailPreviewRequests.removeValue(forKey: requestID) }
    func loadBotRailPreview(kind: String, id: String, revision: String, requestID: String) async {
        guard isConnected, UUID(uuidString: requestID) != nil,
              let target = botRailPreviewTarget(kind: kind, id: id), target.revision == revision else { return }
        let local = botRailPreviewLocal(target)
        guard local.1 else { return }
        if let cached = botRailPreviewCache[target.key], cached.target == target, Date.now.timeIntervalSince(cached.at) < 15 { return }
        // A new request for the same target retires older reads, while other
        // already cached contacts remain cheap read-only values.
        botRailPreviewRequests = botRailPreviewRequests.filter { $0.value.key != target.key }
        botRailPreviewRequests[requestID] = target
        let epoch = connectionEpoch
        defer { if botRailPreviewRequests[requestID] == target { botRailPreviewRequests[requestID] = nil } }
        var fields: [String: JSON] = ["revision": .string(revision)]
        if kind == "room" { fields["room_id"] = .string(id) }
        else { fields["bot_id"] = .string(id); fields["session_id"] = .string(target.session) }
        guard let response = try? await botRPC("rail_preview", fields: fields), !Task.isCancelled,
              connectionEpoch == epoch, botRailPreviewRequests[requestID] == target,
              botRailPreviewTarget(kind: kind, id: id) == target,
              response["kind"].string == kind, response["id"].string == id,
              response["revision"].string == revision,
              kind == "room" || response["sessionID"].string == target.session else { return }
        let speaker = response["speakerID"].string
        if kind == "room", response["role"].string != "user",
           botRooms.first(where: { $0.id == id })?.memberIDs.contains(speaker) != true { return }
        let value = BotRailPreviewEntry(source: response["source"].string == "reply" ? "reply" : "empty", text: response["text"].string,
            atMs: BotRailPreviewEntry.number(response["atMs"]), role: response["role"].string == "user" ? "user" : "assistant",
            speakerID: speaker, speakerName: botCoworkers.first(where: { $0.id == speaker })?.name ?? "")
        botRailPreviewCache[target.key] = .init(target: target, value: value, at: .now)
        if botRailPreviewCache.count > 64, let oldest = botRailPreviewCache.min(by: { $0.value.at < $1.value.at })?.key { botRailPreviewCache[oldest] = nil }
        botRailPreviewRevision &+= 1
    }
    func loadBotConversation(_ bot: BotCoworker) async {
        let sid = bot.sessionID, epoch = connectionEpoch
        guard isConnected, !sid.isEmpty, !deletedSessionIDs.contains(sid), sid != sessionID, liveConversations[sid]?.loaded != true else { return }
        // Reuse the exact canonical ACP route without changing the active
        // conversation, draft, pending permissions or main-window selection.
        if liveConversations[sid] != nil { return }
        var live = LiveConversation(); live.mode = .bot; live.title = bot.name; live.workspace = bot.workspace
        liveConversations[sid] = live; codePaneLoads.insert(sid)
        defer { if connectionEpoch == epoch { codePaneLoads.remove(sid) } }
        do {
            let result = try await client.request("session/load", params: ["sessionId": .string(sid), "cwd": .string(bot.workspace), "mcpServers": .array([])])
            guard connectionEpoch == epoch, !deletedSessionIDs.contains(sid), botCoworkers.contains(where: { $0.id == bot.id && $0.sessionID == sid }) else { return }
            liveConversations[sid]?.loaded = true; loadedSessionIDs.insert(sid)
            liveConversations[sid]?.models = result["models"]["availableModels"].array.map(ModelChoice.init)
            liveConversations[sid]?.modelID = result["models"]["currentModelId"].string
        } catch {
            guard connectionEpoch == epoch else { return }
            liveConversations.removeValue(forKey: sid)
            if botConversationPreview?.id == bot.id, botConversationPreview?.sessionID == sid { botPeekError = error.localizedDescription }
        }
    }
    func openBotRoom(_ id: String, userInitiated: Bool = false) {
        guard botRooms.contains(where: { $0.id == id }), !isLoading, !isSubmitting, !isConnecting, !libraryWorking else { return }
        if botPrivateExchangeSelection != nil { dismissBotPrivateExchange(); dismissBotConversationPreview() }
        if botRoomID == id, mode == .bot, page == .conversation { return }
        if userInitiated, page == .conversation { playInterfaceCue(.workspaceTab) }
        botInspectorVisible=false;botInspectorRoomSelection=nil
        newConversation(.bot)
        botRoomID = id; page = .conversation
        let kept = botRoomDrafts[id]; draft = kept?.0 ?? ""; artifactDraftInsertion = kept?.2; attachments = kept?.1 ?? []
        previewFile = botRoomPreviewStates[id]?.file.flatMap { LocalArtifact(url: $0.url) }
        previewExpanded = previewFile != nil && botRoomPreviewStates[id]?.expanded == true
        if let room = activeBotRoom { restoreBotVoiceInput(.room(id: room.id, members: room.memberIDs.sorted())) }
        composerFocusRevision += 1
        Task { await refreshBotTeam() }
    }
    func beginBotTeam() async {
        guard isConnected, !botWorking else { return }
        botWorking = true; defer { botWorking = false }
        let owner = profile, epoch = connectionEpoch, source = page
        if botGatewayBannerCanRetry { botError = nil }
        do {
            guard let bot = try await resolveAutomaticBot(), profile == owner, connectionEpoch == epoch,
                  page == source, mode == .bot else { return }
            await openBot(bot.id)
        } catch {
            guard profile == owner, connectionEpoch == epoch, page == source, mode == .bot else { return }
            botError = error.localizedDescription
            if botGatewayBannerCanRetry { botBootstrapRetry = (owner, epoch, source) }
        }
    }
    private func resolveAutomaticBot() async throws -> BotCoworker? {
        let owner = profile, epoch = connectionEpoch
        let rosterVersions = botRosterWriteVersions, roomRosterRevision = botRoomRosterRevision, readVersions = botRoomReadVersions
        // The native management transaction owns this identity across renames,
        // lost ACKs and deletion. Neither list order nor a local keyword router
        // decides which profile will coordinate the conversation.
        let response = try await botRPC("bootstrap", requestID: "automatic")
        guard profile == owner, connectionEpoch == epoch else { return nil }
        let id = response["coordinatorID"].string
        guard !id.isEmpty, let native = response["bots"].array.map(BotCoworker.init).first(where: { $0.id == id }),
              !native.archived, !native.sessionID.isEmpty, !native.creating, !native.clearing, native.readError.isEmpty else {
            throw RPCError(InterfaceLanguage.text("暂时无法打开对话，请重试。", locale: interfaceLocale))
        }
        await applyBotTeam(response, epoch: epoch, roomReadVersions: readVersions, rosterWriteVersions: rosterVersions,
                           roomRosterRevision: roomRosterRevision)
        guard profile == owner, connectionEpoch == epoch,
              let bot = activeCoworkers.first(where: { $0.id == id && $0.sessionID == native.sessionID && $0.revision == native.revision }) else { return nil }
        return bot
    }
    @discardableResult func createBot(name: String, role: String, instructions: String, avatarShape: String = "none", avatarColor: String = "clay", aiTool: CoworkerAITool = .pi, model: String = "", effort: String = "medium", approvalPolicy: String? = nil) async -> Bool {
        guard let id = await createBotIdentity(name: name, role: role, instructions: instructions, avatarShape: avatarShape, avatarColor: avatarColor, aiTool: aiTool, model: model, effort: effort, approvalPolicy: approvalPolicy) else { return false }
        await openBot(id); return true
    }
    private func applyBotMutationReceipt(_ result: JSON, replacing prior: BotCoworker? = nil) throws -> BotCoworker {
        guard case .object(var row) = result["bot"], let id = row["id"]?.string, !id.isEmpty,
              prior == nil || prior?.id == id, let revision = row["revision"], !revision.string.isEmpty || revision.integer != nil else {
            throw RPCError(InterfaceLanguage.text("Pi 未确认同事身份。", locale: interfaceLocale))
        }
        let index = botCoworkers.firstIndex { $0.id == id }
        let current = index.map { botCoworkers[$0] } ?? prior
        // Profile-only mutations have no canonical-session observation. Keep
        // the roster's last session and error until its next native list.
        if row["sessionID"] == nil, let current { row["sessionID"] = .string(current.sessionID) }
        if row["readError"] == nil, let current { row["readError"] = .string(current.readError) }
        let saved = BotCoworker(.object(row))
        guard prior != nil || !saved.sessionID.isEmpty else {
            throw RPCError(InterfaceLanguage.text("Pi 未确认同事身份。", locale: interfaceLocale))
        }
        if let index {
            let old = botCoworkers[index]
            if let prior, old.revision != prior.revision, old.revision != saved.revision { return saved }
            if old != saved { botCoworkers[index] = saved }
        } else {
            guard prior == nil else { return saved }
            botCoworkers.append(saved)
        }
        botRosterWriteVersions[id] = UUID()
        if registerBotSession(saved.sessionID, bot: saved) { saveMetadata() }
        if let exchange = botPrivateExchangeSelection, !ownsBotPrivateExchange(exchange) { dismissBotPrivateExchange() }
        return saved
    }
    func createBotIdentity(name: String, role: String, instructions: String, avatarShape: String, avatarColor: String, aiTool: CoworkerAITool = .pi, model: String = "", effort: String = "medium", approvalPolicy: String? = nil) async -> String? {
        guard !botWorking else { return nil }; botWorking = true; botCreationName = name; botCreationShape = avatarShape; defer { botWorking = false; botCreationName = nil }
        let owner = profile, epoch = connectionEpoch
        do {
            var fields: [String: JSON] = ["name": .string(name), "role": .string(role), "instructions": .string(instructions), "workspace": .string(workspace), "avatar_shape": .string(avatarShape), "avatar_color": .string(avatarColor), "ai_tool": .string("pi"), "model": .string(model), "effort": .string(effort), "approval_policy": .string(approvalPolicy ?? "on-request")]
            if let pending = pendingBotCreation, let stored = pending["avatar_shape"],
               let accessory = BotAvatarAccessory(stored: stored.string), accessory.rawValue == avatarShape {
                // Retransmit the original payload if a previous build already submitted it.
                let retry = fields.merging(["avatar_shape": stored]) { _, original in original }
                if retry == pending { fields = retry }
            }
            let result = try await botRPC("create", fields: fields, requestID: botMutationRequest("create", fields: fields))
            guard profile == owner, connectionEpoch == epoch else { return nil }
            let bot = try applyBotMutationReceipt(result)
            playInterfaceCue(.teammate)
            defaults.removeObject(forKey: "botMutation." + profile + ".create")
            botEditor = nil
            Task { await refreshBotTeam() }
            return bot.id
        } catch { if profile == owner, connectionEpoch == epoch { botError = error.localizedDescription }; return nil }
    }
    @discardableResult func saveBot(_ bot: BotCoworker, name: String, role: String, instructions: String, archived: Bool? = nil, avatarShape: String? = nil, avatarColor: String? = nil, pinned: Bool? = nil, aiTool: CoworkerAITool? = nil, model: String? = nil, effort: String? = nil, approvalPolicy: String? = nil) async -> Bool {
        guard !botWorking else { return false }; botWorking = true; defer { botWorking = false }
        let owner = profile, epoch = connectionEpoch
        var fields: [String: JSON] = ["bot_id": .string(bot.id), "revision": .string(bot.revision), "name": .string(name), "role": .string(role), "instructions": .string(instructions)]
        if let archived { fields["archived"] = .bool(archived) }
        if let avatarShape { fields["avatar_shape"] = .string(avatarShape) }
        if let avatarColor { fields["avatar_color"] = .string(avatarColor) }
        if let pinned { fields["pinned"] = .bool(pinned) }
        fields["ai_tool"] = .string("pi")
        fields["model"] = .string(model ?? bot.model)
        fields["effort"] = .string(effort ?? bot.effort)
        fields["approval_policy"] = .string(approvalPolicy ?? bot.approvalPolicy)
        do {
            let result = try await botRPC("update", fields: fields, requestID: botMutationRequest("update", fields: fields))
            guard profile == owner, connectionEpoch == epoch else { return false }
            _ = try applyBotMutationReceipt(result, replacing: bot)
            defaults.removeObject(forKey: "botMutation." + profile + ".update")
            botEditor = nil
            Task { await refreshBotTeam() }
            return true
        } catch { if profile == owner, connectionEpoch == epoch { botError = error.localizedDescription }; return false }
    }
    func queueBotInspectorAppearance(_ bot: BotCoworker, token: UUID) {
        let state = botInspectorEditing, owner = profile, epoch = connectionEpoch
        guard state.owns(owner, bot.id), state.token == token, botInspectedCoworker?.id == bot.id, botInspectorVisible else { return }
        state.rememberAppearance()
        guard !state.appearanceSaving, state.appearanceDirty else { return }
        state.appearanceSaving = true; state.appearanceError = nil
        Task { @MainActor in
            defer { if state.owns(owner, bot.id), state.token == token { state.appearanceSaving = false } }
            do {
                while state.owns(owner, bot.id), state.token == token, state.appearanceDirty, profile == owner, connectionEpoch == epoch {
                    let shape = state.shape, color = state.originalColor
                    let fields: [String: JSON] = ["bot_id": .string(bot.id), "revision": .string(state.appearanceRevision), "avatar_shape": .string(shape), "avatar_color": .string(color)]
                    let response = try await botRPC("appearance", fields: fields, requestID: botMutationRequest("appearance", fields: fields))
                    guard profile == owner, connectionEpoch == epoch else { return }
                    let saved = BotCoworker(response["bot"])
                    guard saved.id == bot.id, saved.avatarShape == shape, saved.avatarColor == color, !saved.revision.isEmpty else { throw RPCError("Pi 未确认同事身份。") }
                    var existing = botCoworkers.first { $0.id == bot.id }
                    if existing?.revision != fields["revision"]?.string && existing?.revision != saved.revision { existing = nil }
                    if let existing { _ = try applyBotMutationReceipt(response, replacing: existing) }
                    defaults.removeObject(forKey: "botMutation." + owner + ".appearance")
                    if state.owns(owner, bot.id), state.token == token { state.confirmAppearance(saved, submittedShape: shape) }
                    await refreshBotTeam()
                    guard botInspectedCoworker?.id == bot.id, botInspectorVisible else { return }
                }
            } catch {
                if profile == owner, state.owns(owner, bot.id), state.token == token { state.appearanceError = error.localizedDescription }
            }
        }
    }
    func retryBotInspectorAppearance(_ bot: BotCoworker) async {
        let owner = profile, token = botInspectorEditing.token
        await refreshBotTeam()
        guard profile == owner, botInspectorEditing.owns(owner, bot.id), botInspectorEditing.token == token,
              let current = botInspectedCoworker, current.id == bot.id else { return }
        botInspectorEditing.rebaseAppearance(current); queueBotInspectorAppearance(current, token: token)
    }
    func openBotInspectorField(_ field: BotInspectorEditingState.Field, bot: BotCoworker) {
        guard botInspectedCoworker?.id == bot.id, botInspectorVisible, botCoworkers.first(where: { $0.id == bot.id })?.revision == bot.revision else { return }
        let text: String, revision: String
        switch field {
        case .role: text = bot.role; revision = bot.revision
        case .instructions: text = bot.instructions; revision = bot.revision
        case .piModel: text = bot.piModel; revision = bot.revision
        case .memory:
            guard botMemoryOwnerID == bot.id, !botMemoryLoading, !botMemory.isNull else { return }
            text = botMemoryDraft; revision = botMemory["revision"].string
        }
        botInspectorEditing.open(field, owner: profile, bot: bot, text: text, revision: revision)
    }
    func loadBotModelCatalog(botID: String) async throws -> [ModelChoice] {
        let owner = profile, epoch = connectionEpoch
        guard isConnected, botInspectedCoworker?.id == botID else { throw CancellationError() }
        let catalog = try await companionRequest("_plaude/model_catalog", params: [:], timeout: 20)
        guard owner == profile, epoch == connectionEpoch, botInspectedCoworker?.id == botID, botInspectorVisible else { throw CancellationError() }
        try Task.checkCancellation()
        var modelIDs = Set<String>()
        let choices = catalog["availableModels"].array.map(ModelChoice.init)
            .filter { !$0.id.isEmpty && modelIDs.insert($0.id).inserted }
        guard !choices.isEmpty else { throw RPCError(InterfaceLanguage.text("Pi 暂未返回可用模型", locale: interfaceLocale)) }
        return choices
    }
    func saveBotInspectorField() async {
        let state = botInspectorEditing
        guard let transaction = state.editor, transaction.owner == profile, botInspectedCoworker?.id == transaction.botID, botInspectorVisible,
              state.editorDirty, !state.editorSaving else { return }
        let epoch = connectionEpoch, text = state.editorText
        state.editorSaving = true; state.editorError = nil
        defer { if state.editor?.id == transaction.id { state.editorSaving = false } }
        do {
            var fields: [String: JSON] = ["bot_id": .string(transaction.botID), "revision": .string(transaction.revision)]
            fields[transaction.field.wireKey] = .string(text)
            let action = transaction.field == .memory ? "memory" : "update"
            let result = try await botRPC(action, fields: fields, requestID: botMutationRequest("inspector-" + action, fields: fields))
            guard profile == transaction.owner, connectionEpoch == epoch else { return }
            if transaction.field == .piModel && (result["bot"]["id"] != .string(transaction.botID) || result["bot"]["piModel"] != .string(text)) {
                throw RPCError(InterfaceLanguage.text("Pi 未确认所选模型。", locale: interfaceLocale))
            }
            if transaction.field == .memory {
                let key = profile + ":" + transaction.botID
                botMemoryViews[key] = result["memory"]
                if botMemoryOwnerID == transaction.botID { botMemory = result["memory"]; botMemoryDraft = result["memory"]["text"].string }
            } else {
                if let current = botCoworkers.first(where: { $0.id == transaction.botID }),
                   current.revision == transaction.revision || current.revision == result["bot"]["revision"].string {
                    _ = try applyBotMutationReceipt(result, replacing: current)
                }
                Task { await refreshBotTeam() }
            }
            defaults.removeObject(forKey: "botMutation." + profile + ".inspector-" + action)
            state.confirmEditor(transaction, text: text, revision: transaction.field == .memory ? result["memory"]["revision"].string : result["bot"]["revision"].string)
        } catch { if profile == transaction.owner, state.editor?.id == transaction.id { state.editorError = error.localizedDescription } }
    }
    func retryBotInspectorField() async {
        let state = botInspectorEditing
        guard let transaction = state.editor, transaction.owner == profile, botInspectedCoworker?.id == transaction.botID, !state.editorSaving else { return }
        await refreshBotTeam()
        guard state.editor?.id == transaction.id, profile == transaction.owner, let bot = botInspectedCoworker, bot.id == transaction.botID else { return }
        if transaction.field == .memory { await loadBotMemory(bot, refresh: true) }
        guard state.editor?.id == transaction.id, profile == transaction.owner else { return }
        var rebased = transaction
        rebased.revision = transaction.field == .memory ? botMemory["revision"].string : bot.revision
        state.editor = rebased
        await saveBotInspectorField()
    }
    @discardableResult func createBotRoom(name: String, members: [String]) async -> Bool {
        guard !botWorking else { return false }; botWorking = true; defer { botWorking = false }
        let owner = profile, epoch = connectionEpoch, editor = botEditor, source = page, selected = botRoomID, session = sessionID
        do {
            let fields: [String: JSON] = ["name": .string(name), "member_ids": .array(members.map(JSON.string))]
            let response = try await botRPC("group", fields: fields, requestID: botMutationRequest("group", fields: fields))
            guard profile == owner, connectionEpoch == epoch else { return false }
            let room = BotRoom(response["room"])
            guard !room.id.isEmpty, (Int(room.revision) ?? 0) > 0, Set(room.memberIDs) == Set(members) else {
                throw RPCError(InterfaceLanguage.text("群聊尚未更新，请重试。", locale: interfaceLocale))
            }
            playInterfaceCue(.teammate)
            defaults.removeObject(forKey: "botMutation." + profile + ".group")
            if !botRooms.contains(where: { $0.id == room.id }) {
                botRoomRosterRevision = UUID()
                botRooms.append(room)
            }
            if mode == .bot, page == source, botEditor == editor, botRoomID == selected, sessionID == session {
                botEditor = nil
                openBotRoom(room.id)
            }
            return true
        } catch { if profile == owner, connectionEpoch == epoch { botError = error.localizedDescription }; return false }
    }
    private func sendBotRoom() async {
        guard let room = activeBotRoom, canSend, !isSubmitting else { return }
        let owner = profile, epoch = connectionEpoch, source = draft, files = attachments, quotes = composerQuotes
        let text = SelectionQuote.prompt(source, quotes: quotes), attachmentIDs = files.map(\.id)
        let key = owner + "|" + room.id
        let requestID: String
        if let previous = botRoomSends[key], previous.revision == room.revision,
           previous.text == text, previous.attachmentIDs == attachmentIDs { requestID = previous.requestID }
        else { requestID = UUID().uuidString }
        botRoomSends[key] = BotRoomSend(revision: room.revision, text: text, attachmentIDs: attachmentIDs, requestID: requestID)
        isSubmitting = true; botError = nil
        defer { if connectionEpoch == epoch { isSubmitting = false } }
        do {
            try await submitBotRoomInput(text, files: files, room: room, requestID: requestID)
            guard profile == owner, connectionEpoch == epoch else { return }
            playInterfaceCue(.handoff)
            botRoomSends[key] = nil
            if botRoomID == room.id, draft == source, attachments.map(\.id) == attachmentIDs, composerQuotes == quotes {
                draft = ""; attachments = []; quoteDrafts[composerQuoteKey] = []
                botRoomDrafts[room.id] = nil
            }
            reconcileBotRoomObservations(refresh: room.id)
        } catch { if profile == owner, connectionEpoch == epoch { botError = error.localizedDescription } }
    }
    func loadBotMemory(_ bot: BotCoworker, refresh: Bool = false) async {
        let owner = profile, epoch = connectionEpoch, key = profile + ":" + bot.id
        guard botInspectedCoworker?.id == bot.id else { return }
        if botMemoryOwnerKey == key, !botMemory.isNull, !refresh { return }
        botMemoryOwnerKey = key; botMemoryOwnerID = bot.id
        botMemory = botMemoryViews[key] ?? .null
        botMemoryDraft = botMemory["text"].string
        let request = UUID(); botMemoryLoadID = request; botMemoryLoading = true
        defer { if botMemoryLoadID == request { botMemoryLoading = false } }
        do {
            let result = try await botRPC("memory", fields: ["bot_id": .string(bot.id)])
            guard profile == owner, connectionEpoch == epoch, botMemoryLoadID == request else { return }
            botMemoryViews[key] = result["memory"]
            guard botInspectedCoworker?.id == bot.id, botMemoryOwnerKey == key else { return }
            botMemory = result["memory"]
            botMemoryDraft = botMemory["text"].string
        } catch { if profile == owner, connectionEpoch == epoch, botMemoryLoadID == request { botError = error.localizedDescription } }
    }
    func botRoomMembers(_ room: BotRoom) -> [BotCoworker] {
        var seen = Set<String>()
        return room.memberIDs.compactMap { id in
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            return botCoworkers.first { $0.id == id }
        }
    }
    func botRoomIsWorking(_ room: BotRoom) -> Bool {
        botRoomStates[room.id]["driver_status"]["working"] == .bool(true) || botTasks.contains { $0["roomID"].string == room.id && ["queued", "running", "stopping"].contains($0["status"].string) }
    }
    private func reconcileBotRoomStops() {
        let work = Set(botRooms.filter(botRoomIsWorking).map { profile + "|" + botRoomWorkIdentity($0) })
        let acknowledgements = botRoomStopAcknowledged.intersection(work)
        if botRoomStopAcknowledged != acknowledgements { botRoomStopAcknowledged = acknowledgements }
        botRoomStopRequestIDs = botRoomStopRequestIDs.filter { work.contains($0.key) || botRoomStopPending.contains($0.key) }
    }
    func botRoomWorkIdentity(_ room:BotRoom)->String {
        let source=botRoomLogs[room.id]["events"].array.last(where:{$0["kind"].string=="message.user"})?["event_id"].string ?? ""
        let work=botTasks.filter{$0["roomID"].string==room.id && ["queued","running","stopping"].contains($0["status"].string)}
            .map{$0["id"].string+":"+String($0["executionGeneration"].integer ?? 0)}.sorted().joined(separator:",")
        return room.id+"|"+room.revision+"|"+source+"|"+work
    }
    func botRoomIsStopping(_ room:BotRoom)->Bool {
        let key=profile+"|"+botRoomWorkIdentity(room)
        return botRoomStopPending.contains(key) || botRoomStopAcknowledged.contains(key) || botTasks.contains{$0["roomID"].string==room.id && $0["status"].string=="stopping"}
    }
    func canStopBotRoom(_ room:BotRoom)->Bool {
        isConnected && botRooms.contains(where:{$0.id==room.id && $0.revision==room.revision}) && botRoomIsWorking(room) && !botRoomIsStopping(room)
    }
    func botRoomHasVideoLink(_ link: VideoLink, eventID: String) -> Bool {
        guard let room = activeBotRoom,
              let event = botRoomLogs[room.id]["events"].array.first(where: {
                  $0["event_id"].string == eventID && $0["kind"].string == "message.user"
              }) else { return false }
        return TranscriptVideoCards.contains(link, in: event["payload"]["text"].string)
    }
    private func botRoomViewportKey(_ roomID: String) -> String { "bot-room\u{0}" + profile + "\u{0}" + roomID }
    func saveBotRoomViewport(top: Double, pinned: Bool) {
        guard mode == .bot, page == .conversation, let room = activeBotRoom, top.isFinite, top >= 0 else { return }
        transcriptPositions[botRoomViewportKey(room.id)] = ["top": top, "pinned": pinned]
    }
    func botRoomSurfaceSnapshot() -> [String: Any] {
        let rid = botRoomID ?? ""
        let items: [[String: Any]] = botRoomLogs[rid]["events"].array.compactMap { event in
            let kind = event["kind"].string, payload = event["payload"]
            guard ["message.user", "message.member", "turn.failed", "turn.cancelled", "turn.deferred"].contains(kind) else { return nil }
            let id = payload["member_id"].string
            let bot = botCoworkers.first { $0.id == id }
            let notice = kind.hasPrefix("turn.")
            let text = notice ? payload["error"].string.isEmpty ? payload["reason"].string : payload["error"].string : payload["text"].string
            var row: [String: Any] = ["id": event["event_id"].string, "botID": id, "memberID":id,"nativeEventKind":kind,
                    "taskID":payload["task_id"].string,"executionGeneration":payload["execution_generation"].integer ?? 0,
                    "retryable":botRoomEventCanRetry(event,roomID:rid),
                    "kind": notice ? "notice" : "message", "human": kind == "message.user",
                    "timestamp": BotRailPreviewEntry.number(event["timestamp"].isNull ? event["created_at"] : event["timestamp"]) * 1000,
                    "name": bot?.name ?? id, "role": bot?.role ?? "", "text": text, "avatarShape": bot?.avatarShape ?? "none", "avatarColor": bot?.avatarColor ?? "clay",
                    "attachments": payload["attachments"].array.compactMap { attachment -> [String: String]? in
                        guard !attachment["attachment_id"].string.isEmpty else { return nil }
                        return ["id": attachment["attachment_id"].string, "name": attachment["name"].string]
                    }]
            if let origin = BotOperationalOrigin(roomEvent: event) { row["botOperationalOrigin"] = origin.rawValue }
            return row
        }
        let calls = botCalls.projection(owner: profile, targetKey: "room:" + rid)
        var snapshot: [String: Any] = ["roomID": rid, "name": activeBotRoom?.name ?? "", "items": items,
                "callRecords": calls.records, "suppressedItemIDs": calls.suppressed,
                "loading": activeBotRoom != nil && isConnected && botRoomLogs[rid].isNull && !botRoomReadFailed,
                "working": activeBotRoom.map(botRoomIsWorking) ?? false,
                "stopping":activeBotRoom.map(botRoomIsStopping) ?? false,
                "waitingApproval": !botRoomApprovalActions.isEmpty,
                "coworkers": (activeBotRoom.map(botRoomMembers) ?? []).map { coworker in ["id": coworker.id, "name": coworker.name, "avatarShape": coworker.avatarShape, "avatarColor": coworker.avatarColor, "working": botTasks.contains { task in task["roomID"].string == rid && task["targetID"].string == coworker.id && ["queued", "running", "stopping"].contains(task["status"].string) }] as [String: Any] }]
        if let room = activeBotRoom {
            if let viewport = transcriptPositions[botRoomViewportKey(room.id)] { snapshot["viewport"] = viewport }
            let active = botTasks.filter { $0["roomID"].string == rid && ["running", "stopping", "queued"].contains($0["status"].string) }
            let task = active.first { $0["status"].string == "stopping" || $0["status"].string == "running" } ?? active.first
            if botRoomIsStopping(room) {
                snapshot["workState"] = "stopping"
            } else if let approval = botRoomApprovalActions.first {
                snapshot["workState"] = "approval"
                snapshot["workMemberID"] = approval["member_id"].string
                snapshot["workTaskID"] = approval["task_id"].string
            } else if let task {
                snapshot["workState"] = task["status"].string
            }
            if snapshot["workMemberID"] == nil, let task {
                snapshot["workMemberID"] = task["targetID"].string
                snapshot["workTaskID"] = task["id"].string
            }
        }
        return snapshot
    }
    var botRoomApprovalActions: [JSON] { botRoomStates[botRoomID ?? ""]["driver_status"]["pending_actions"].array.filter { $0["kind"].string == "approval" } }
    func botRoomApprovalKey(_ action: JSON) -> String {
        [profile, activeBotRoom?.id ?? "", activeBotRoom?.revision ?? "", action["request_id"].string,
         action["task_id"].string, action["member_id"].string, String(action["execution_generation"].integer ?? 0)]
            .joined(separator: "\0")
    }
    func botRoomOwnsMessage(_ eventID: String) -> Bool {
        guard let room = activeBotRoom, !eventID.isEmpty else { return false }
        return botRoomLogs[room.id]["events"].array.contains {
            $0["event_id"].string == eventID && ["message.user", "message.member"].contains($0["kind"].string)
        }
    }
    func botRoomEventCanRetry(_ event:JSON,roomID:String)->Bool {
        let payload=event["payload"],task=payload["task_id"].string,member=payload["member_id"].string
        guard ["turn.failed","turn.deferred"].contains(event["kind"].string),!task.isEmpty,!member.isEmpty,
              let generation=payload["execution_generation"].integer,generation>0,
              botTasks.contains(where:{$0["roomID"].string==roomID && $0["id"].string==task && $0["targetID"].string==member && $0["executionGeneration"].integer==generation && $0["status"].string=="deferred"}),
              botRoomStates[roomID]["driver_status"]["pending_actions"].array.contains(where:{$0["kind"].string=="retry" && $0["task_id"].string==task && $0["member_id"].string==member && $0["execution_generation"].integer==generation}) else { return false }
        return !botRoomRetryPending.contains(profile+"|"+roomID+"|"+task+"|"+String(generation))
    }
    func retryBotRoomEvent(eventID:String,taskID:String,memberID:String,generation:Int,room:BotRoom) async {
        guard isConnected,mode == .bot,page == .conversation,activeBotRoom?.id==room.id,activeBotRoom?.revision==room.revision,
              let event=botRoomLogs[room.id]["events"].array.first(where:{$0["event_id"].string==eventID}),
              event["payload"]["task_id"].string==taskID,event["payload"]["member_id"].string==memberID,event["payload"]["execution_generation"].integer==generation,
              botRoomEventCanRetry(event,roomID:room.id) else { return }
        let owner=profile,epoch=connectionEpoch,key=profile+"|"+room.id+"|"+taskID+"|"+String(generation)
        let fields:[String:JSON]=["room_id":.string(room.id),"room_revision":.string(room.revision),"member_id":.string(memberID),"task_id":.string(taskID),"execution_generation":.number(Double(generation))]
        let mutation="room-retry:"+room.id+":"+taskID+":"+String(generation)
        botError = nil
        botRoomRetryPending.insert(key);defer { botRoomRetryPending.remove(key) }
        do {
            let result=try await botRPC("room_retry",fields:fields,requestID:botMutationRequest(mutation,fields:fields))
            guard profile==owner,connectionEpoch==epoch else { return }
            guard result["retried"] == .bool(true) else { throw RPCError("群聊协作尚未重试，请重试。") }
            defaults.removeObject(forKey:"botMutation."+owner+"."+mutation)
            reconcileBotRoomObservations(refresh: room.id)
            await refreshBotTeam()
        } catch { if profile==owner,connectionEpoch==epoch { botError=error.localizedDescription } }
    }
    func stopBotRoom(_ id: String? = nil,revision:String?=nil,expectedWork:String?=nil) async {
        let target = id == nil ? activeBotRoom : botRooms.first { $0.id == id }
        guard let room=target,revision==nil || revision==room.revision,canStopBotRoom(room) else { return }
        let work=botRoomWorkIdentity(room)
        guard expectedWork==nil || expectedWork==work else { return }
        let owner=profile,epoch=connectionEpoch,key=profile+"|"+work
        let request=botRoomStopRequestIDs[key] ?? UUID().uuidString
        botError = nil
        botRoomStopRequestIDs[key]=request;botRoomStopPending.insert(key)
        defer { botRoomStopPending.remove(key) }
        do {
            _ = try await botRPC("stop",fields:["room_id":.string(room.id), "room_revision": .string(room.revision)],requestID:request)
            guard profile==owner,connectionEpoch==epoch else { return }
            if let current=botRooms.first(where:{$0.id==room.id}),botRoomWorkIdentity(current)==work { botRoomStopAcknowledged.insert(key) }
            reconcileBotRoomObservations(refresh: room.id)
            await refreshBotTeam()
        } catch { if profile==owner,connectionEpoch==epoch { botError=error.localizedDescription } }
    }
    func stopBotWork(_ bot: BotCoworker) async {
        guard isConnected, !botWorking, botCoworkers.contains(where: { $0.id == bot.id && $0.revision == bot.revision }) else { return }
        let owner = profile, epoch = connectionEpoch
        botWorking = true
        defer { if profile == owner && connectionEpoch == epoch { botWorking = false } }
        do {
            _ = try await botRPC("stop", fields: ["bot_id": .string(bot.id), "revision": .string(bot.revision)], requestID: UUID().uuidString)
            guard profile == owner, connectionEpoch == epoch else { return }
            await refreshBotTeam()
        } catch {
            if profile == owner && connectionEpoch == epoch { botError = error.localizedDescription }
        }
    }
    func changeBotRoom(_ room: BotRoom, name: String? = nil, disband: Bool = false) async throws {
        let owner = profile, epoch = connectionEpoch, action = disband ? "room_disband" : "room_rename"
        var fields: [String: JSON] = ["room_id": .string(room.id), "room_revision": .string(room.revision)]
        if let name { fields["name"] = .string(name) }
        let mutation = action + ":" + room.id
        let result = try await botRPC(action, fields: fields, requestID: botMutationRequest(mutation, fields: fields))
        guard result["verified"] == .bool(true), result["room_id"].string == room.id else { throw RPCError("群聊尚未更新，请重试。") }
        defaults.removeObject(forKey: "botMutation." + owner + "." + mutation)
        if disband { botCalls.remove(owner: owner, roomID: room.id); publishBotCallRevision() }
        guard profile == owner, connectionEpoch == epoch else { return }
        if disband {
            botRoomRosterRevision = UUID()
            botRooms.removeAll { $0.id == room.id }
            if botRoomID == room.id { newConversation(.bot); page = .botTeam }
            botRoomDrafts.removeValue(forKey: room.id)
            botRoomPreviewStates.removeValue(forKey: room.id)
            botRoomSends.removeValue(forKey: owner + "|" + room.id)
            transcriptPositions.removeValue(forKey: botRoomViewportKey(room.id))
            reconcileBotRoomObservations()
        }
        await refreshBotTeam()
    }
    @discardableResult func answerBotRoomApproval(_ action: JSON, allow: Bool) async -> Bool {
        guard let room = activeBotRoom, botRoomApprovalActions.contains(action), let generation = action["execution_generation"].integer else { return false }
        let owner = profile, epoch = connectionEpoch
        do {
            let choice = allow ? "once" : "deny"
            guard !action["request_id"].string.isEmpty, action["approval"]["choices"].array.contains(.string(choice)) else { return false }
            let receipt = try await botRPC("approve", fields: ["room_id": .string(room.id), "room_revision": .string(room.revision), "member_id": action["member_id"], "task_id": action["task_id"], "execution_generation": .number(Double(generation)), "choice": .string(choice)], requestID: action["request_id"].string)
            guard profile == owner, connectionEpoch == epoch, receipt["approved"] == .bool(true) else { return false }
            reconcileBotRoomObservations(refresh: room.id)
            return true
        } catch { if profile == owner, connectionEpoch == epoch { botError = error.localizedDescription }; return false }
    }
    func openBotAttachment(eventID: String, attachmentID: String, roomID: String) async {
        let epoch = connectionEpoch
        guard botRoomID == roomID,
              let event = botRoomLogs[roomID]["events"].array.first(where: { $0["event_id"].string == eventID }),
              event["payload"]["attachments"].array.contains(where: { $0["attachment_id"].string == attachmentID }) else { return }
        do {
            let result = try await botRPC("attachment", fields: ["room_id": .string(roomID), "event_id": .string(eventID), "attachment_id": .string(attachmentID)])
            guard connectionEpoch == epoch, botRoomID == roomID,
                  let data = Data(base64Encoded: result["data_base64"].string), data.count <= 5 * 1024 * 1024,
                  result["attachment_id"].string == attachmentID, result["size"].integer == data.count else { return }
            let folder = PiRuntime.root.appendingPathComponent("Attachments/Bot", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = URL(fileURLWithPath: result["name"].string).lastPathComponent
            let file = folder.appendingPathComponent(UUID().uuidString + "-" + name)
            try data.write(to: file, options: .atomic)
            if let artifact = LocalArtifact(url: file) { presentAttachment(artifact) }
        } catch { if connectionEpoch == epoch { botError = error.localizedDescription } }
    }
    func requestBotCleanup(_ bot: BotCoworker, deleting: Bool) {
        let title = InterfaceLanguage.format(deleting ? "删除 %@？" : "清空 %@ 的数据？", bot.name)
        presentConfirmation(.init(title: title, message: deleting ? "记忆、对话、产物和定时任务也会删除。" : "记忆、对话、产物和定时任务都会清空。", confirmLabel: deleting ? "删除" : "清空", destructive: true, bot: bot) { [weak self] _ in
            guard let self else { return }
            try await self.cleanupBot(bot, deleting: deleting)
        })
    }
    func cleanupBot(_ bot: BotCoworker, deleting: Bool) async throws {
        let owner = profile, epoch = connectionEpoch
        let key = "botCleanup." + profile + "." + bot.id + (deleting ? ".delete" : ".clear")
        let request = defaults.string(forKey: key) ?? UUID().uuidString
        defaults.set(request, forKey: key)
        let result = try await client.withReleasedSessions([bot.sessionID]) {
            try await self.botRPC(deleting ? "delete" : "clear", fields: [
                "bot_id": .string(bot.id), "revision": .string(bot.revision), "sessionID": .string(bot.sessionID),
                "scopes": .array(["memory", "history", "artifacts", "routines"].map(JSON.string))
            ], requestID: request)
        }
        guard result["cleanup"]["verified"] == .bool(true) else { throw RPCError("同事数据尚未清理完成，请重试。") }
        defaults.removeObject(forKey: key)
        reconcileArtifactLibrary()
        botCalls.remove(owner: owner, sessionIDs: [bot.sessionID]); publishBotCallRevision()
        let memoryKey = owner + ":" + bot.id
        botMemoryViews.removeValue(forKey: memoryKey)
        botInspectorEditing.discard(owner: owner, bot: bot.id)
        guard profile == owner, connectionEpoch == epoch else { return }
        if botMemoryOwnerKey == memoryKey { botMemoryLoadID = UUID(); botMemoryLoading = false; botMemory = .null; botMemoryOwnerKey = nil; botMemoryOwnerID = nil; botMemoryDraft = "" }
        await refreshBotTeam()
    }
    private func startWorkSessionUpdates() {
        workSessionsTask?.cancel()
        let epoch = connectionEpoch, owner = profile
        workSessionsTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isConnected, self.connectionEpoch == epoch, self.profile == owner else { return }
                do {
                    let watch = Array(Set(self.codePaneSessionIDs + [self.sessionID].compactMap { $0 })).filter { self.loadedSessionIDs.contains($0) && self.metadata[$0]?.mode != .bot }.prefix(8).map(JSON.string)
                    let response = try await self.client.request("_plaude/work_sessions", params: ["action": .string("list"), "watch": .array(watch)], timeout: 25)
                    guard !Task.isCancelled, self.connectionEpoch == epoch, self.profile == owner else { return }
                    await self.applyWorkSessions(response["sessions"].array, epoch: epoch)
                    guard !Task.isCancelled, self.connectionEpoch == epoch, self.profile == owner else { return }
                    let previousActivity = self.workSessionActivity
                    let activity = response["activity"].array
                    if activity != previousActivity {
                        self.workSessionActivity = activity
                        let previouslyPending = Set(previousActivity.filter { !$0["pending"].array.isEmpty }.map { $0["sessionID"].string })
                        for row in activity where row["pending"].array.isEmpty {
                            let id = row["sessionID"].string
                            guard previouslyPending.contains(id) else { continue }
                            if id == self.sessionID, !self.isRunning, !self.isSubmitting { self.transcript.endTurn(); self.lastCompletedAt = .now }
                            else if self.liveConversations[id]?.isRunning != true, self.liveConversations[id]?.isSubmitting != true { self.liveConversations[id]?.transcript.endTurn(); self.liveConversations[id]?.lastCompletedAt = .now }
                        }
                    }
                    await self.applyWorkSessionOrganizations(response["organizations"].array, epoch: epoch)
                } catch { if self.connectionEpoch == epoch { self.logs = String((self.logs + "\nWork session refresh: " + error.localizedDescription).suffix(12000)) } }
                let busy = self.workSessionActivity.contains { !$0["pending"].array.isEmpty } ||
                    self.workSessions.contains { !["completed", "cancelled", "failed"].contains($0["status"].string) || $0["reportStatus"].string == "started" }
                do { try await Task.sleep(for: .seconds(busy ? 2 : 5)) }
                catch { return }
            }
        }
    }
    private func applyWorkSessions(_ rows: [JSON], epoch: UUID) async {
        if workSessions != rows { workSessions = rows }
        var changed = false
        for row in rows {
            let id = row["sessionID"].string, parent = row["parentID"].string
            guard !id.isEmpty, !parent.isEmpty, metadata[parent] != nil, !deletedSessionIDs.contains(id), !deletedSessionIDs.contains(parent),
                  row["readError"].isNull else { continue }
            if metadata[id] == nil {
                var record = SessionMetadata(mode: .code, cwd: row["workspace"].string)
                record.title = row["title"].string; record.workParentID = parent; record.group = metadata[parent]?.group; record.outputStyle = metadata[parent]?.outputStyle
                if case .number(let created) = row["createdAt"] { record.createdAt = created }
                metadata[id] = record; changed = true
            }
            if !sessions.contains(where: { $0.id == id }) {
                let record = metadata[id]!
                let summary = SessionSummary(id: id, title: record.title ?? row["title"].string, cwd: record.cwd, updatedAt: record.updatedAt ?? "")
                sessions.append(summary); pendingCatalogRows[id] = summary
            }
            if liveConversations[id] == nil {
                var live = LiveConversation(); live.mode = .code; live.title = row["title"].string; live.workspace = row["workspace"].string
                liveConversations[id] = live
                do {
                    let result = try await client.request("session/load", params: ["sessionId": .string(id), "cwd": .string(live.workspace), "mcpServers": .array([])])
                    guard connectionEpoch == epoch, !deletedSessionIDs.contains(id) else { return }
                    liveConversations[id]?.loaded = true; loadedSessionIDs.insert(id)
                    liveConversations[id]?.models = result["models"]["availableModels"].array.map(ModelChoice.init)
                    liveConversations[id]?.modelID = result["models"]["currentModelId"].string
                    if row["pending"].array.isEmpty, ["completed", "cancelled", "failed"].contains(row["status"].string) { liveConversations[id]?.transcript.endTurn() }
                } catch { liveConversations.removeValue(forKey: id) }
            }
        }
        if changed { saveMetadata() }
    }
    private func applyWorkSessionOrganizations(_ requests: [JSON], epoch: UUID) async {
        let receiptKey = "work.organizations." + profile
        for request in requests {
            guard connectionEpoch == epoch else { return }
            let identity = request["id"].string
            guard identity.count == 32 else { continue }
            var failure = "", applied = defaults.stringArray(forKey: receiptKey) ?? []
            if !applied.contains(identity) {
                let groups = request["groups"].array, parent = request["parentID"].string
                let ids = groups.flatMap { $0["sessionIDs"].array.map(\.string) }
                guard request["status"].string == "pending" else { continue }
                if groups.isEmpty || groups.count > 20 || ids.isEmpty || ids.count > 20 || Set(ids).count != ids.count || metadata[parent] == nil || deletedSessionIDs.contains(parent) ||
                    ids.contains(where: { metadata[$0] == nil || deletedSessionIDs.contains($0) || metadata[$0]?.isCompanionHistory == true || metadata[$0]?.callParentID?.isEmpty == false }) ||
                    groups.contains(where: { $0["name"].string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0["name"].string.count > 80 }) {
                    failure = "会话或分区已改变，请重新获取实际会话列表。"
                } else {
                    for group in groups {
                        let name = group["name"].string
                        for id in group["sessionIDs"].array.map(\.string) {
                            guard let record = metadata[id] else { continue }
                            metadata[id]?.group = name
                            let key = "sessionSections." + profile + "." + record.mode.rawValue
                            var sections = defaults.stringArray(forKey: key) ?? []
                            if !sections.contains(name) { sections.append(name); defaults.set(sections, forKey: key) }
                        }
                    }
                    saveMetadata(); sessionSectionRevision &+= 1
                    applied.append(identity); defaults.set(Array(applied.suffix(256)), forKey: receiptKey)
                }
            }
            do { _ = try await client.request("_plaude/work_sessions", params: ["action": .string("organizeAck"), "requestId": .string(identity), "error": .string(failure)]) }
            catch { logs = String((logs + "\nWork organization receipt: " + error.localizedDescription).suffix(12000)) }
        }
    }
    func workSessionRunning(_ id: String?) -> Bool {
        guard let id else { return false }
        if let row = workSessionActivity.first(where: { $0["sessionID"].string == id }) { return row["pending"].array.contains { ["queued", "started"].contains($0["status"].string) } }
        return workSessions.contains { row in
            row["sessionID"].string == id && row["pending"].array.contains { ["queued", "started"].contains($0["status"].string) } ||
            row["parentID"].string == id && ["queued", "started"].contains(row["reportStatus"].string)
        }
    }
    func stopWorkSession(_ id: String) async {
        if let admission = workSessionActivity.first(where: { $0["sessionID"].string == id })?["pending"].array.first(where: { ["started", "queued"].contains($0["status"].string) })?["admission_id"].string, !admission.isEmpty, isConnected {
            do { _ = try await client.request("_plaude/work_sessions", params: ["action": .string("stop"), "sessionId": .string(id), "admissionId": .string(admission)]) }
            catch { self.error = error.localizedDescription }; return
        }
        guard let row = workSessions.first(where: {
            $0["sessionID"].string == id && $0["pending"].array.contains { ["started", "queued"].contains($0["status"].string) } ||
            $0["parentID"].string == id && ["started", "queued"].contains($0["reportStatus"].string)
        }), isConnected else { return }
        let admission = row["sessionID"].string == id ? row["pending"].array.first(where: { ["started", "queued"].contains($0["status"].string) })?["admission_id"].string ?? "":row["reportAdmissionID"].string
        guard !admission.isEmpty else { return }
        do { _ = try await client.request("_plaude/work_sessions", params: ["action": .string("stop"), "sessionId": .string(id), "admissionId": .string(admission)]) }
        catch { self.error = error.localizedDescription }
    }
    func codeConversationSnapshot(_ requested: String? = nil) -> CodeConversationSnapshot {
        if requested == nil || requested == sessionID {
            let provider = mode == .code ? sessionID.map(codeProviderForSession) ?? codeProvider : .pi
            return .init(sessionID: sessionID, sessionTitle: sessionTitle, workspace: workspace, mode: mode, codeProvider: provider, transcript: transcript, draft: draft,
                isRunning: isRunning || workSessionRunning(sessionID), isSubmitting: isSubmitting, isCancelling: isCancelling, isLoading: isLoading,
                permissions: permissions, questions: questions, questionAnswers: questionAnswers, toolPresentations: toolPresentations,
                lastTurnUsage: lastTurnUsage, turnStartedAt: turnStartedAt, lastCompletedAt: lastCompletedAt)
        }
        let id = requested!, live = liveConversations[id]
        return .init(sessionID: id, sessionTitle: live?.title ?? metadata[id]?.title ?? "Code", workspace: live?.workspace ?? metadata[id]?.cwd ?? "", mode: .code, codeProvider: codeProviderForSession(id),
            transcript: live?.transcript ?? Transcript(), draft: live?.draft ?? "", isRunning: (live?.isRunning ?? false) || workSessionRunning(id), isSubmitting: live?.isSubmitting ?? false,
            isCancelling: live?.isCancelling ?? false, isLoading: codePaneLoads.contains(id), permissions: live?.permissions ?? [], questions: live?.questions ?? [],
            questionAnswers: live?.questionAnswers ?? [:], toolPresentations: live?.presentations ?? [:], lastTurnUsage: live?.lastTurnUsage,
            turnStartedAt: live?.turnStartedAt, lastCompletedAt: live?.lastCompletedAt)
    }
    func openCodeSplit(_ id: String) async {
        guard declaredLegacyProvider(id).map(canUseCodeProvider) != false else { return }
        guard mode == .code, let current = sessionID, id != current, !isLoading, !isSubmitting, !isConnecting,
              metadata[id]?.mode == .code, metadata[id]?.callParentID?.isEmpty != false, !deletedSessionIDs.contains(id), isConnected else { return }
        guard !codePaneLoads.contains(id) else { return }
        guard codePaneSessionIDs.count < 4 || codePaneSessionIDs.contains(id) else { error = "最多同时显示 4 个分屏，请先关闭一个分屏。"; return }
        let epoch = connectionEpoch, ownerProfile = profile
        parkCurrentConversation()
        do {
            if liveConversations[id]?.loaded != true {
                codePaneLoads.insert(id); defer { codePaneLoads.remove(id) }
                var live = liveConversations[id] ?? LiveConversation(); live.mode = .code
                live.workspace = metadata[id]?.cwd ?? workspace; live.title = metadata[id]?.title ?? "Code"
                guard PiRuntime.isExistingDirectory(live.workspace) else { throw RPCError("会话文件夹已不存在，请先重新选择文件夹。") }
                liveConversations[id] = live
                let result = try await client.request("session/load", params: ["sessionId": .string(id), "cwd": .string(live.workspace), "mcpServers": .array([])])
                guard connectionEpoch == epoch, profile == ownerProfile, !deletedSessionIDs.contains(id), !result.isNull else { throw CancellationError() }
                liveConversations[id]?.loaded = true; liveConversations[id]?.transcript.endTurn(); loadedSessionIDs.insert(id)
                liveConversations[id]?.models = result["models"]["availableModels"].array.map(ModelChoice.init)
                liveConversations[id]?.modelID = result["models"]["currentModelId"].string
            }
            guard connectionEpoch == epoch, profile == ownerProfile, mode == .code, sessionID == current else { return }
            if codePaneSessionIDs.isEmpty { codePaneSessionIDs = [current] }
            if !codePaneSessionIDs.contains(id) { codePaneSessionIDs.append(id) }
            registerWorkspaceSession(id)
        } catch { if connectionEpoch == epoch, profile == ownerProfile { self.error = error.localizedDescription } }
    }
    func focusCodePane(_ id: String) async {
        guard codePaneSessionIDs.contains(id), id != sessionID, let live = liveConversations[id], live.loaded,
              !isLoading, !isSubmitting, !isConnecting else { return }
        playInterfaceCue(.workspaceTab)
        parkCurrentConversation(); show(live, id: id); composerFocusRevision += 1
        await refreshDesktopState()
    }
    func closeCodePane(_ id: String) {
        guard let index = codePaneSessionIDs.firstIndex(of: id), codePaneSessionIDs.count > 1 else { codePaneSessionIDs = []; return }
        if sessionID == id {
            let next = codePaneSessionIDs[index == 0 ? 1:index-1]
            guard let live = liveConversations[next], live.loaded, !isLoading, !isSubmitting else { return }
            parkCurrentConversation(); show(live, id: next)
        }
        codePaneSessionIDs.removeAll { $0 == id }
        if codePaneSessionIDs.count < 2 { codePaneSessionIDs = [] }
    }
    func closeOtherCodePanes() { codePaneSessionIDs = [] }
    var sessionSections: [String] { sessionSections(for: mode) }
    private func sessionSections(for workspaceMode: WorkspaceMode) -> [String] {
        let stored = defaults.stringArray(forKey: "sessionSections." + profile + "." + workspaceMode.rawValue) ?? []
        let observed = metadata.values.filter { $0.mode == workspaceMode && $0.callParentID?.isEmpty != false }.compactMap(\.group).sorted()
        var seen = Set<String>()
        return (stored + observed).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
    private func saveSessionSections(_ names: [String]) {
        defaults.set(names, forKey: "sessionSections." + profile + "." + mode.rawValue); sessionSectionRevision &+= 1
    }
    func createSessionSection(assigning id: String? = nil) {
        if let id { guard metadata[id]?.mode == .code, metadata[id]?.callParentID?.isEmpty != false else { return } }
        let ownerProfile = profile, ownerMode = mode
        presentConfirmation(.init(title: "新建分区", confirmLabel: "创建", field: .init(label: "分区名称", maximum: 80)) { [weak self] value in
            guard let self, self.profile == ownerProfile, self.mode == ownerMode else { throw RPCError("会话工作区已更改。") }
            guard !self.sessionSections.contains(where: { $0.localizedCaseInsensitiveCompare(value) == .orderedSame }) else { throw RPCError("已经存在同名分区。") }
            self.saveSessionSections(self.sessionSections + [value])
            if let id, let row = self.sidebarHistorySessions.first(where: { $0.id == id }) { self.setSessionGroup(row, group: value) }
        })
    }
    func renameSessionSection(_ name: String, to value: String) throws {
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sessionSections.contains(name), !title.isEmpty, title.count <= 80 else { throw RPCError("请输入 1–80 个字符的分区名称。") }
        guard !sessionSections.contains(where: { $0 != name && $0.localizedCaseInsensitiveCompare(title) == .orderedSame }) else { throw RPCError("已经存在同名分区。") }
        let sections = sessionSections.map { $0 == name ? title:$0 }
        for id in Array(metadata.keys) where metadata[id]?.mode == mode && metadata[id]?.group == name { metadata[id]?.group = title }
        saveMetadata(); saveSessionSections(sections)
    }
    func removeSessionSection(_ name: String) {
        guard sessionSections.contains(name) else { return }
        let ownerProfile = profile, ownerMode = mode
        presentConfirmation(.init(title: "移除分区", message: "移除“\(name)”分区，并保留其中的所有会话。", confirmLabel: "移除", destructive: true) { [weak self] _ in
            guard let self, self.profile == ownerProfile, self.mode == ownerMode, self.sessionSections.contains(name) else { return }
            let sections = self.sessionSections.filter { $0 != name }
            for id in Array(self.metadata.keys) where self.metadata[id]?.mode == ownerMode && self.metadata[id]?.group == name { self.metadata[id]?.group = nil }
            self.saveMetadata(); self.saveSessionSections(sections)
        })
    }
    func newConversationInSection(_ name: String) {
        guard mode == .code, sessionSections.contains(name), canCreateConversation else { return }
        newConversation(); pendingCodeSection = name
    }
    func moveSessionSection(_ name: String, delta: Int) {
        var sections = sessionSections
        guard let index = sections.firstIndex(of: name), sections.indices.contains(index + delta) else { return }
        sections.swapAt(index, index + delta); saveSessionSections(sections)
    }
    var codeRailPreferences: CodeRailPreferences {
        guard let data = defaults.data(forKey: "code.rail." + profile),
              let value = try? JSONDecoder().decode(CodeRailPreferences.self, from: data) else { return CodeRailPreferences() }
        return value
    }
    func updateCodeRailPreferences(_ value: String, session: String) {
        guard sessionID == session, let data = value.data(using: .utf8), let command = try? JSONDecoder().decode(JSON.self, from: data) else { return }
        var preferences = codeRailPreferences
        guard preferences.apply(command, session: session), let saved = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(saved, forKey: "code.rail." + profile); codeRailPreferenceRevision &+= 1
    }
    var codeSideChat: CodeSideChatState { sessionID.flatMap { codeSideChats[$0] } ?? CodeSideChatState() }
    private func persistCodeSideChats() {
        guard let owner = codeSideChatProfile, let data = try? JSONEncoder().encode(codeSideChats) else { return }
        defaults.set(data, forKey: "code.sideChats." + owner)
    }
    private func scheduleSideChatSave() {
        codeSideChatSaveTask?.cancel()
        codeSideChatSaveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            self?.persistCodeSideChats()
        }
    }
    private func loadCodeSideChats() {
        guard codeSideChatProfile != profile else { return }
        codeSideChatSaveTask?.cancel(); persistCodeSideChats()
        codeSideChatProfile = profile
        var restored = defaults.data(forKey: "code.sideChats." + profile).flatMap { try? JSONDecoder().decode([String: CodeSideChatState].self, from: $0) } ?? [:]
        for id in Array(restored.keys) {
            restored[id]?.isPresented = false
            if let pending = restored[id]?.pending, let index = restored[id]?.entries.firstIndex(where: { $0.id == pending }) {
                restored[id]?.entries[index].failure = "侧问连接已结束，可重新发送。"
                let question = restored[id]?.entries[index].question ?? ""
                if restored[id]?.draft.isEmpty == true { restored[id]?.draft = question }
            }
            restored[id]?.pending = nil
        }
        codeSideChats = restored
    }
    var codeSideChatAvailable: Bool { mode == .code && sessionID != nil && !transcript.items.isEmpty && isConnected }
    func toggleCodeSideChat() {
        guard codeSideChatAvailable, let id = sessionID else { return }
        var side = codeSideChats[id] ?? CodeSideChatState()
        side.isPresented.toggle(); codeSideChats[id] = side
        if !side.isPresented { composerFocusRevision += 1 }
    }
    func hideCodeSideChat() {
        guard let id = sessionID, codeSideChats[id]?.isPresented == true else { return }
        codeSideChats[id]?.isPresented = false
        composerFocusRevision += 1
    }
    func updateCodeSideChatDraft(_ text: String) {
        guard let id = sessionID else { return }
        var side = codeSideChats[id] ?? CodeSideChatState()
        side.draft = text; side.error = nil; codeSideChats[id] = side
    }
    func askCodeSideChat() async {
        guard codeSideChatAvailable, let id = sessionID else { return }
        var side = codeSideChats[id] ?? CodeSideChatState()
        let question = side.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard side.pending == nil, !question.isEmpty else { return }
        let request = UUID(), epoch = connectionEpoch, ownerProfile = profile
        side.pending = request; side.error = nil; side.draft = ""; side.isPresented = true
        side.entries.append(.init(id: request, question: question))
        codeSideChats[id] = side
        do {
            let text = try await client.sideQuestion(sessionID: id, requestID: request, question: question)
            guard connectionEpoch == epoch, profile == ownerProfile, !deletedSessionIDs.contains(id),
                  var state = codeSideChats[id], state.pending == request,
                  let index = state.entries.firstIndex(where: { $0.id == request }) else { return }
            state.entries[index].answer = text; state.pending = nil; codeSideChats[id] = state
        } catch {
            guard connectionEpoch == epoch, profile == ownerProfile,
                  var state = codeSideChats[id], state.pending == request else { return }
            state.pending = nil; state.error = error.localizedDescription
            if let index = state.entries.firstIndex(where: { $0.id == request }) { state.entries[index].failure = error.localizedDescription }
            if state.draft.isEmpty { state.draft = question }
            codeSideChats[id] = state
        }
    }
    private func invalidateCodeSideChats(_ message: String) {
        for id in Array(codeSideChats.keys) {
            guard var state = codeSideChats[id], let request = state.pending else { continue }
            if let index = state.entries.firstIndex(where: { $0.id == request }) {
                state.entries[index].failure = message
                if state.draft.isEmpty { state.draft = state.entries[index].question }
            }
            state.pending = nil; state.error = message; codeSideChats[id] = state
        }
    }
}

// The pet observes the real ACP store, including parked conversations. There
// is no log scraping, second agent process, or alternate permission channel.
extension AppStore {
    var companionNextStateChange: Date? {
        let now = Date.now
        return companionEvents.values.map { $0.date.addingTimeInterval($0.phase == .error ? 5 : 4) }.filter { $0 > now }.min()
    }
    /// Small C's desktop/call UI has no Bot conversation entry. Bot activity
    /// still uses the shared projection below inside the main workbench.
    func clawdConversations(at date: Date = .now) -> [ClawdConversation] {
        companionConversations(at: date).filter { $0.mode != .bot && $0.mode != .duet }
    }
    func companionConversation(_ id: String, at date: Date = .now, includesDeliverables: Bool = true) -> ClawdConversation? {
        companionConversations(at: date, only: id, includesDeliverables: includesDeliverables).first
    }
    func companionConversations(at date: Date = .now, only requestedID: String? = nil, includesDeliverables: Bool = true) -> [ClawdConversation] {
        func row(id: String, title: String, mode: WorkspaceMode, workspace: String, transcript: Transcript,
                 running: Bool, submitting: Bool, permissions: [PermissionRequest], questions: [PendingQuestion], stopReason: String = "") -> ClawdConversation {
            let userIndex = transcript.items.lastIndex(where: { $0.isDialogueBoundary })
            let items = transcript.items.suffix(from: userIndex.map { $0+1 } ?? transcript.items.startIndex)
            let pending = items.filter { $0.kind == .tool && $0.isToolPending }
            let delegates = pending.filter { ["delegate_task", "task", "spawn_agent"].contains($0.toolName) }.reduce(0) { count, tool in
                count + max(1, tool.input["tasks"].array.count)
            }
            var phase: DesktopClawdPhase = .idle
            var hint: String?
            var workKind: ClawdWorkKind?
            var detail: String?
            if submitting { phase = .thinking }
            else if running {
                phase = delegates > 0 ? .juggling : !pending.isEmpty || items.last?.kind == .assistant ? .working : .thinking
                if delegates == 0, let tool = pending.last {
                    if ["read_file", "search_files", "web_extract", "web_search", "skills_list", "skill_view"].contains(tool.toolName) { hint = "clawd-idle-reading.svg" }
                    if ["write_file", "patch"].contains(tool.toolName) { hint = "clawd-working-building.svg" }
                    switch tool.toolName {
                    case "read_file", "skill_view": workKind = .read
                    case "search_files", "web_extract", "web_search", "skills_list": workKind = .search
                    case "write_file", "patch": workKind = .write
                    case "terminal", "bash", "execute", "run_command": workKind = .execute
                    default: break
                    }
                    if workKind == .read || workKind == .write {
                        let path = [tool.input["path"].string, tool.input["file_path"].string, tool.input["target_file"].string].first { !$0.isEmpty } ?? ""
                        detail = String(path.split(separator: "/").last.map(String.init)?.prefix(24) ?? "")
                    }
                }
            }
            if id == sessionID, let operation = companionOperation { phase = operation; hint = nil }
            if id == (sessionID ?? "__draft__"), !isConnected, !isConnecting, !isStarting { phase = .error; hint = nil }
            if let event = companionEvents[id], date.timeIntervalSince(event.date) < (event.phase == .error ? 5 : 4), event.phase.priority > phase.priority {
                phase = event.phase; hint = nil
            }
            if !permissions.isEmpty || !questions.isEmpty { phase = .notification; hint = nil }
            let usesBilingual = companionUsesSpokenText(id)
            let wireReply = metadata[id]?.isCompanionHistory == true ? CompanionReplyProjection.text(
                Array(items), streaming: running || submitting, includingExpressions: true, detectLanguageTags: !usesBilingual
            ) : nil
            let callReply = usesBilingual ? nil : wireReply.map { CompanionExpressionProjection.parse($0, format: ClawdReplyStream.bubbleText) }
            let bilingual = usesBilingual ? wireReply.map {
                CompanionBilingualReply.parse($0, finished: !running && !submitting)
            } : nil
            return .init(id: id, title: title, mode: mode, workspace: workspace,
                         activity: .init(sessionID: id, phase: phase, subagents: delegates, hint: hint, workKind: workKind, detail: detail), running: running || submitting,
                         permissions: permissions, question: questions.first?.request.message,
                         reply: bilingual?.caption ?? callReply?.text ?? items.last(where: { $0.kind == .assistant })?.text ?? "", lastUser: userIndex.map { transcript.items[$0].text } ?? "",
                         replyID: items.last(where: { $0.kind == .assistant })?.id ?? userIndex.map { transcript.items[$0].id + ":reply" } ?? "",
                         turnID: userIndex.map { transcript.items[$0].id } ?? "",
                         questionRequest: questions.first?.request, cancelled: stopReason == "cancelled",
                         deliverables: includesDeliverables && !running && !submitting && stopReason == "end_turn" ? LocalArtifact.reconcile(LocalArtifact.discover(in:Array(items),workspace:workspace), discovered: imageGenerationFiles(for:id, workspace:workspace)) : [], deliveryReady: stopReason == "end_turn",
                         companionTurnID:companionTurnIDs[id] ?? "", cancelling:id == sessionID ? isCancelling : liveConversations[id]?.isCancelling ?? false,
                         contactAt:transcript.items.last(where: { $0.kind == .user })?.timestamp,expressionCues:callReply?.cues ?? [], hasImageGeneration: items.contains { $0.kind == .tool && $0.toolName == "image_generate" },
                         bilingualReply: bilingual)
        }
        let currentID = sessionID ?? "__draft__"
        var result: [ClawdConversation] = []
        if requestedID == nil || requestedID == currentID {
            result.append(row(id: currentID, title: sessionTitle, mode: mode, workspace: workspace, transcript: transcript,
                              running: isRunning, submitting: isSubmitting || isConnecting || isStarting, permissions: permissions, questions: questions, stopReason: lastStopReason))
        }
        if let operation = companionOperation, sessionID == nil, !result.isEmpty {
            let current = result.removeFirst()
            result.insert(.init(id: current.id, title: current.title, mode: current.mode, workspace: current.workspace,
                                activity: .init(sessionID: current.id, phase: operation), running: current.running,
                                permissions: current.permissions, question: current.question, reply: current.reply, lastUser: current.lastUser,
                                replyID: current.replyID, turnID: current.turnID, questionRequest: current.questionRequest, cancelled: current.cancelled, deliverables: current.deliverables, deliveryReady: current.deliveryReady), at: 0)
        }
        for id in requestedID.map({ [$0] }) ?? liveConversations.keys.sorted() where id != currentID && !deletedSessionIDs.contains(id) {
            guard let live = liveConversations[id], live.loaded || live.isRunning else { continue }
            result.append(row(id: id, title: live.title, mode: live.mode, workspace: live.workspace, transcript: live.transcript,
                              running: live.isRunning, submitting: live.isSubmitting, permissions: live.permissions, questions: live.questions, stopReason: live.lastStopReason))
        }
        return result.filter { !deletedSessionIDs.contains($0.id) }
    }
    func companionPermissions(sessions:Set<String>)->[ClawdCallPermission] {
        sessions.sorted().flatMap { id in
            guard !deletedSessionIDs.contains(id) else { return [ClawdCallPermission]() }
            let selected=id == sessionID || id == "__draft__" && sessionID == nil
            let pending=selected ? permissions:liveConversations[id]?.permissions ?? []
            return pending.map { ClawdCallPermission(session:id,request:$0) }
        }
    }
    func permissionRequest(id:String,session:String?=nil)->PermissionRequest? {
        guard let session else { return permissions.first { $0.id.uuidString == id } }
        guard !deletedSessionIDs.contains(session) else { return nil }
        return (session == sessionID || session == "__draft__" && sessionID == nil ? permissions:liveConversations[session]?.permissions ?? []).first { $0.id.uuidString == id }
    }
    @discardableResult func resolveFromCompanion(session id: String, requestID: UUID, optionID: String?,onFailure:((String)->Void)?=nil)->Bool {
        guard let request=permissionRequest(id:requestID.uuidString,session:id),
              request.antigravityOwner == nil,
              optionID == nil || request.params["options"].array.contains(where: { $0["optionId"].string == optionID }) else {
            onFailure?("权限请求已更新，请重试。");return false
        }
        if id == sessionID || id == "__draft__" && sessionID == nil {
            return resolve(request, optionID: optionID,onFailure:onFailure)
        } else {
            guard var live = liveConversations[id] else { return false }
            do {
                try sendPermission(id:request.rpcID,optionID:optionID)
                live.permissions.removeAll { $0.id == requestID }; liveConversations[id] = live
                return true
            } catch {
                if let onFailure { onFailure(error.localizedDescription) } else { self.error=error.localizedDescription }
                return false
            }
        }
    }
    @discardableResult func answerFromCompanion(session id: String, requestID: String, answer: JSON?) -> Bool {
        let pending = id == sessionID ? questions.first { $0.id == requestID } : liveConversations[id]?.questions.first { $0.id == requestID }
        guard let pending, pending.request.sessionID == id, pending.request.acceptsAnswer(answer ?? .null) else { return false }
        if id == sessionID { return answerQuestion(pending, answer: answer) }
        guard var live = liveConversations[id] else { return false }
        do {
            try replyToQuestion(pending: pending, result: pending.request.result(answer: answer))
            live.questionAnswers[pending.itemID, default: [:]][pending.request.message] = UserQuestionRequest.displayAnswer(answer, secret: pending.request.isSecret)
            defaults.set(live.questionAnswers, forKey: "questionAnswers." + id)
            live.questions.removeAll { $0.id == requestID }; liveConversations[id] = live
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    var companionHasActiveWork: Bool {
        isRunning || isSubmitting || isConnecting || companionOperation != nil || !permissions.isEmpty || !questions.isEmpty ||
        liveConversations.contains { $0.key != sessionID && ($0.value.isRunning || $0.value.isSubmitting || !$0.value.permissions.isEmpty || !$0.value.questions.isEmpty) }
    }
    func revealCompanionConversation(_ id: String) async {
        guard !deletedSessionIDs.contains(id),id != ClawdConversation.newChatID else { return }
        guard id != "__draft__", id != sessionID else { page = .conversation; return }
        if let session = sessions.first(where: { $0.id == id }) { await openSession(session) }
        else if let live = liveConversations[id] { await openSession(.init(id: id, title: live.title, cwd: live.workspace, updatedAt: "")) }
    }
    /// Desktop input uses the same ACP connection, without selecting a main-window session.
    var canObserveCallTasks:Bool { isConnected && (companionTransport != nil || client.connected) }
    func isCallTaskAvailable(_ task:ClawdBackgroundTask)->Bool { !deletedSessionIDs.contains(task.sessionID) }
    func callTaskBridge(action:String="list",id:String="",admission:String="",input:String="",requestID:String="",text:String="",blocks:[JSON]=[],requestProfile:String?=nil,taskMode:String="execute",replacingRequestID:String="") async throws -> JSON {
        let fields:[String:JSON]=["profile":.string(requestProfile ?? profile),"action":.string(action),"taskID":.string(id),"admissionID":.string(admission),"inputID":.string(input),"requestID":.string(requestID),"text":.string(text),"blocks":.array(blocks),"mode":.string(taskMode),"replacingRequestID":.string(replacingRequestID)]
        if let companionTransport { return try await companionTransport.bridge("call_tasks","",fields) }
        return try await DesktopBridge.call("call_tasks",fields:fields,timeout:25)
    }
    func revealCallTask(_ task:ClawdBackgroundTask) async throws {
        guard !task.sessionID.isEmpty,!deletedSessionIDs.contains(task.sessionID) else { throw RPCError("此任务已不可用。") }
        guard canObserveCallTasks else { throw RPCError("请等待 Pi 连接就绪后重试。") }
        guard !isLoading,!isSubmitting,!isConnecting else { throw RPCError("请等待当前操作完成后重试。") }
        let requestedProfile=profile
        try await adoptCallTask(task,force:true)
        guard requestedProfile == profile else { throw RPCError("此任务已不可用。") }
        await revealCompanionConversation(task.sessionID)
        guard sessionID == task.sessionID else { throw RPCError(error ?? "无法打开此任务，请稍后重试。") }
    }
    func adoptCallTask(_ task:ClawdBackgroundTask,force:Bool=false) async throws {
        let id=task.sessionID
        let observationGeneration=callTaskObservationGeneration
        guard !deletedSessionIDs.contains(id),!id.isEmpty else { return }
        // Terminal receipts also migrate ownership, without loading a worker
        // or depending on the short-lived task shelf surviving a restart.
        if !task.parentID.isEmpty,task.parentID != id {
            var record=metadata[id] ?? SessionMetadata(mode:.code,cwd:task.workspace,title:task.title,createdAt:task.createdAt)
            let parent=deletedSessionIDs.contains(task.parentID) ? nil:Optional(task.parentID)
            if record.callParentID != parent || record.mode != .code || metadata[id] == nil {
                record.mode = .code;record.callParentID=parent
                metadata[id]=record;saveMetadata();sessionCatalogRevision += 1
            }
        }
        if liveConversations[id] == nil,id != sessionID {
            guard task.active || force else { return }
            var live=LiveConversation();live.mode = .code;live.workspace=task.workspace;live.title=task.title
            liveConversations[id]=live
            do {
                _ = try await companionRequest("session/load",params:["sessionId":.string(id),"cwd":.string(task.workspace),"mcpServers":.array([])])
                guard observationGeneration == callTaskObservationGeneration,!deletedSessionIDs.contains(id) else { return }
                liveConversations[id]?.loaded=true;loadedSessionIDs.insert(id)
            } catch { liveConversations.removeValue(forKey:id);throw error }
        }
        if id == sessionID {
            let wasRunning=isRunning || isSubmitting
            if isRunning != task.active { isRunning=task.active }
            isCancelling=task.status == "cancelling" && callTaskControlErrors[task.id] == nil
            if !task.active {
                isSubmitting=false;isLoading=false;lastStopReason=task.status == "completed" ? "end_turn":task.status
                if wasRunning { transcript.endTurn();permissions=[];questions=[];lastCompletedAt = .now }
                status="Pi connected"
                parkCurrentConversation()
            }
        } else if liveConversations[id]?.isRunning != task.active {
            liveConversations[id]?.isRunning=task.active
            liveConversations[id]?.lastStopReason=task.status == "completed" ? "end_turn":task.status
            if !task.active {
                liveConversations[id]?.transcript.endTurn();liveConversations[id]?.lastCompletedAt = .now
                companionEvents[id]=(task.status == "completed" ? .attention:.error,.now)
                recordCompanionSession(id)
            }
        }
        liveConversations[id]?.isCancelling=task.status == "cancelling" && callTaskControlErrors[task.id] == nil
        if !task.active { liveConversations[id]?.isSubmitting=false;liveConversations[id]?.permissions=[];liveConversations[id]?.questions=[] }
        if metadata[id] == nil { metadata[id]=SessionMetadata(mode:.code,cwd:task.workspace);saveMetadata() }
    }

    var selectedCallTask:ClawdBackgroundTask? { callBackgroundTasks.first { $0.sessionID == sessionID } }
    func applyCallTaskSnapshot(_ result:JSON,generation:Int) async throws {
        guard isConnected,generation == callTaskObservationGeneration else { return }
        guard case .array = result else { throw RPCError("Pi 未返回有效的任务状态，请重试。") }
        let next=result.array.map(ClawdBackgroundTask.init).filter(isCallTaskAvailable).map { task in
            if let old=callBackgroundTasks.first(where:{ $0.id == task.id }),old.revision>task.revision { return old }
            return task
        }
        for task in next where callBackgroundTasks.first(where:{ $0.id == task.id })?.inputID != task.inputID {
            companionEvents.removeValue(forKey:task.sessionID)
            liveConversations[task.sessionID]?.lastStopReason=""
            if task.sessionID == sessionID { lastStopReason="" }
        }
        if callBackgroundTasks != next { callBackgroundTasks=next }
        for task in next where !task.sessionID.isEmpty {
            guard generation == callTaskObservationGeneration else { return }
            try await adoptCallTask(task)
        }
        if generation == callTaskObservationGeneration,let task=selectedCallTask,task.status == "completed",callTaskControlIDs[task.id] == nil,callTaskControlErrors[task.id] == nil,!queuedPrompts.isEmpty { resumeQueuedPrompts() }
    }
    @discardableResult func stopCallTask(_ task:ClawdBackgroundTask)->Bool {
        guard isConnected,isCallTaskAvailable(task),task.active,
              let current=callBackgroundTasks.first(where:{ $0.id == task.id }),current.inputID == task.inputID,current.admissionID == task.admissionID,
              callTaskControlIDs[task.id]?.hasPrefix("cancel:") != true else { return false }
        let requestID="cancel:"+UUID().uuidString,requestedProfile=profile
        let replacing=callTaskControlIDs[task.id] ?? callTaskRetryInputs[task.id].map { "followup:"+$0.id.uuidString } ?? ""
        if task.sessionID == sessionID,error == callTaskControlErrors[task.id] { error=nil }
        callTaskControlIDs[task.id]=requestID;callTaskControlErrors[task.id]=nil;callTaskObservationGeneration &+= 1
        callTaskRetryInputs[task.id]=nil
        if task.sessionID == sessionID { isCancelling=true;queuedPrompts=[];status="Stopping Pi…";parkCurrentConversation() }
        liveConversations[task.sessionID]?.isCancelling=true;liveConversations[task.sessionID]?.queuedPrompts=[]
        Task {
            defer { if callTaskControlIDs[task.id] == requestID { callTaskControlIDs[task.id]=nil } }
            guard isConnected,profile == requestedProfile,isCallTaskAvailable(task) else { return }
            do {
                let result=try await callTaskBridge(action:"cancel",id:task.id,admission:task.admissionID,input:task.inputID,requestID:requestID,requestProfile:requestedProfile,replacingRequestID:replacing)
                guard isConnected,profile == requestedProfile,isCallTaskAvailable(task),callTaskControlIDs[task.id] == requestID else { return }
                callTaskObservationGeneration &+= 1
                try await applyCallTaskSnapshot(result,generation:callTaskObservationGeneration)
            } catch {
                guard isConnected,profile == requestedProfile,isCallTaskAvailable(task),callTaskControlIDs[task.id] == requestID else { return }
                callTaskControlErrors[task.id]=error.localizedDescription
                if sessionID == task.sessionID { isCancelling=false;self.error=error.localizedDescription }
                liveConversations[task.sessionID]?.isCancelling=false
            }
            if callTaskControlIDs[task.id] == requestID { callTaskControlIDs[task.id]=nil }
        }
        return true
    }
    @discardableResult func sendCallTaskInput(_ source:QueuedPrompt,to task:ClawdBackgroundTask,clearComposer:Bool) async -> Bool {
        guard isConnected,isCallTaskAvailable(task),callTaskControlIDs[task.id] == nil,
              let current=callBackgroundTasks.first(where:{ $0.id == task.id }),current.inputID == task.inputID,current.admissionID == task.admissionID else { return false }
        // Retain the same request ID after an uncertain acknowledgement. Retrying
        // the same draft must not admit a duplicate model turn.
        let retry=callTaskRetryInputs[task.id]
        let prompt = retry?.text == source.text && retry?.files.map(\.id) == source.files.map(\.id) && retry?.quotes == source.quotes ? retry! : source
        let requestID="followup:"+prompt.id.uuidString,requestedProfile=profile
        if task.sessionID == sessionID,error == callTaskControlErrors[task.id] { error=nil }
        callTaskRetryInputs[task.id]=prompt;callTaskControlIDs[task.id]=requestID;callTaskControlErrors[task.id]=nil
        defer { if callTaskControlIDs[task.id] == requestID { callTaskControlIDs[task.id]=nil } }
        callTaskObservationGeneration &+= 1
        let plan=task.sessionID == sessionID ? planning:liveConversations[task.sessionID]?.planning ?? false
        var text=CodePrompt.text(SelectionQuote.prompt(prompt.text,quotes:prompt.quotes),planning:plan)
        if task.sessionID == sessionID,!codeAdditionalFolders.isEmpty { text += "\n\nAdditional folders selected for this task:\n"+codeAdditionalFolders.joined(separator:"\n") }
        if clearComposer,sessionID == task.sessionID,draft.trimmingCharacters(in:.whitespacesAndNewlines) == source.text,
           attachments.map(\.id) == source.files.map(\.id),composerQuotes == source.quotes {
            draft="";attachments=[];quoteDrafts[task.sessionID]=[];composerFocusRevision &+= 1
        }
        // ACP observes externally admitted assistant/tool events; the desktop
        // owns its authored user bubble. Retries retain this render identity.
        let links=prompt.files.map { JSON.object(["type":.string("resource_link"),"uri":.string($0.url.absoluteString),"name":.string($0.url.lastPathComponent)]) }
        applyToConversation(task.sessionID) { transcript in
            guard !transcript.items.contains(where:{ $0.id == requestID }) else { return }
            transcript.user(SelectionQuote.prompt(prompt.text,quotes:prompt.quotes),content:links)
            if !transcript.items.isEmpty { transcript.items[transcript.items.count-1].id=requestID }
        }
        do {
            let result=try await callTaskBridge(action:"followup",id:task.id,admission:task.admissionID,input:task.inputID,requestID:requestID,text:text,blocks:prompt.files.map(\.block),requestProfile:requestedProfile,taskMode:plan ? "plan":"execute")
            guard isConnected,profile == requestedProfile,isCallTaskAvailable(task),callTaskControlIDs[task.id] == requestID else { return false }
            callTaskRetryInputs[task.id]=nil;callTaskObservationGeneration &+= 1
            try await applyCallTaskSnapshot(result,generation:callTaskObservationGeneration)
        } catch {
            guard isConnected,profile == requestedProfile,isCallTaskAvailable(task),callTaskControlIDs[task.id] == requestID else { return false }
            callTaskControlErrors[task.id]=error.localizedDescription
            // Preserve a failed input without overwriting text typed or another
            // session's draft while the request was in flight.
            if sessionID == task.sessionID {
                self.error=error.localizedDescription
                if draft.isEmpty,attachments.isEmpty { draft=prompt.text;artifactDraftInsertion=prompt.artifactDraftInsertion;attachments=prompt.files;quoteDrafts[task.sessionID]=prompt.quotes }
                else if !queuedPrompts.contains(where:{ $0.id == prompt.id }) { queuedPrompts.insert(prompt,at:0) }
            } else if liveConversations[task.sessionID] != nil {
                liveConversations[task.sessionID]?.queuedPrompts.insert(prompt,at:0)
            }
            return false
        }
        if callTaskControlIDs[task.id] == requestID { callTaskControlIDs[task.id]=nil }
        if selectedCallTask?.status == "completed",callTaskControlErrors[task.id] == nil,!queuedPrompts.isEmpty { resumeQueuedPrompts() }
        return true
    }
    var companionInputSessionID: String { companionInputOwner }
    func selectCompanionInput(_ id: String, migrating: Bool = false) {
        guard companionInputOwner != id else { return }
        companionScreenAnnotation = nil
        if migrating { companionInputDrafts.removeValue(forKey: companionInputOwner); companionInputOwner = id; return }
        companionInputDrafts[companionInputOwner] = companionInput
        companionInput = companionInputDrafts[id] ?? .init(); companionInputError = nil
        companionTranslationRequest.stop(); companionTranslations = []
        companionInputOwner = id
    }
    func addCompanionAttachments(_ urls: [URL]) throws {
        guard companionInput.files.count + urls.count <= 8 else { throw RPCError("最多添加 8 个附件") }
        let incoming = try urls.filter { url in !companionInput.files.contains { $0.url == url } }.map(ClawdAttachmentReader.read)
        companionInput.files.append(contentsOf: incoming)
    }
    func pasteCompanionAttachments(_ board: NSPasteboard) -> Bool {
        do {
            guard let files = try ComposerClipboard.files(from: board, directory: PiRuntime.root.appendingPathComponent("Attachments/Pasted", isDirectory: true)) else { return false }
            try addCompanionAttachments(files); companionInputError = nil; return true
        } catch { companionInputError = error.localizedDescription; return true }
    }
    @discardableResult func translateCompanion(_ source: String, language: String) -> UUID? {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return startCompanionTranslation(text, language:language)
    }
    @discardableResult
    func translateSelectionInCuet(_ source: String, language: String, imageURL: URL? = nil) -> Bool {
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let assistant, !text.isEmpty || imageURL != nil else { return false }
        let title = (imageURL == nil ? "划词翻译" : "截图翻译") + (language == "en" ? " · English" : " · 简体中文")
        guard let id = assistant.beginTranslation(title: title, cancel: { [weak self] in self?.cuetTranslation.stop() })
        else { NSSound.beep(); return false }
        do {
            let image = try imageURL.map { try ClawdAttachmentReader.read($0) }
            let requestedProfile = profile
            let model = companionConfiguration["foregroundModel"].string
            let notice = text.count > 16000 ? "\n\n仅翻译了前 16000 字。" : ""
            cuetTranslation.start(text: text, language: language, model: model, profile: profile, image: image) {
                [weak self, weak assistant] value, running, error in
                guard let self, self.profile == requestedProfile, self.assistant === assistant else { return }
                assistant?.receiveTranslation(id, text: value + (running ? "" : notice), running: running, error: error)
            }
        } catch {
            assistant.receiveTranslation(id, text: "", running: false, error: error.localizedDescription)
        }
        return true
    }
    @discardableResult private func startCompanionTranslation(_ text:String,language:String,image:Attachment? = nil) -> UUID {
        companionTranslationRequest.stop()
        let id = UUID(), requestedProfile = profile
        let clipped=String(text.prefix(16000)),source=clipped+(text.count>16000 ? "\n[选文过长，仅翻译前 16000 字]":"")
        let model = companionConfiguration["foregroundModel"].string
        companionTranslations.append(.init(id:id,source:source,image:image))
        companionTranslationRequest.start(text:clipped,language:language,model:model,profile:profile,image:image) { [weak self] text, running, error in
            guard let self, self.profile == requestedProfile, let index = self.companionTranslations.firstIndex(where: { $0.id == id }) else { return }
            self.companionTranslations[index].text = text; self.companionTranslations[index].running = running; self.companionTranslations[index].error = error
        }
        return id
    }
    func imageGenerationRecords(for id: String) -> [String: JSON] {
        guard !deletedSessionIDs.contains(id) else { return [:] }
        return id == sessionID ? toolPresentations : liveConversations[id]?.presentations ?? [:]
    }
    func imageGenerationFiles(for id: String, workspace: String, itemIDs: Set<String>? = nil) -> [LocalArtifact] {
        let roots = DesktopTranscriptSupport.trustedImageRoots(workspace: workspace)
        return imageGenerationRecords(for: id).compactMap { itemID, value in
            guard itemIDs?.contains(itemID) != false else { return nil }
            guard value["type"].string == "image_generation", value["status"].string == "completed" else { return nil }
            let url = URL(fileURLWithPath: value["path"].string).standardizedFileURL.resolvingSymlinksInPath()
            guard roots.contains(where: { url.path.hasPrefix($0.path + "/") }),
                  ["png", "jpg", "jpeg", "webp", "gif"].contains(url.pathExtension.lowercased()) else { return nil }
            return LocalArtifact(url: url)
        }
    }
    func companionTranscript(_ id: String) -> [TranscriptItem] {
        let items = id == sessionID ? transcript.items : liveConversations[id]?.transcript.items ?? []
        return isCompanionSession(id) ? CompanionReplyProjection.project(items, streaming: companionConversation(id)?.running == true, bilingual: companionUsesSpokenText(id), detectLanguageTags:true) : items
    }
    var companionHistory: [SessionSummary] {
        let hidden = Set(companionHistoryState["hiddenIDs"].array.map(\.string))
        var rows = sessions.filter { metadata[$0.id]?.isCompanionHistory == true && !deletedSessionIDs.contains($0.id) && !hidden.contains($0.id) }
        for (id, live) in liveConversations where metadata[id]?.isCompanionHistory == true && !deletedSessionIDs.contains(id) && !hidden.contains(id) && !rows.contains(where: { $0.id == id }) {
            rows.append(.init(id: id, title: live.title, cwd: live.workspace, updatedAt: metadata[id]?.updatedAt ?? ""))
        }
        return rows.sorted { $0.updatedAt > $1.updatedAt }
    }
    func loadCompanionHistory(_ id: String) async throws {
        guard isConnected, isCompanionSession(id), !deletedSessionIDs.contains(id) else { throw RPCError("此对话已不可用") }
        if id == sessionID || liveConversations[id]?.loaded == true { return }
        let requestedProfile = profile
        var live = LiveConversation(); live.mode = .chat
        live.workspace = metadata[id]?.cwd ?? PiRuntime.workspace.path
        live.title = metadata[id]?.title ?? "小 C"
        liveConversations[id] = live
        do {
            let result = try await companionRequest("session/load", params: ["sessionId": .string(id), "cwd": .string(live.workspace), "mcpServers": .array([]), "_meta": .object(["plaude": .object(["companionStyle": .string("call")])])])
            guard profile == requestedProfile, !deletedSessionIDs.contains(id) else { throw CancellationError() }
            liveConversations[id]?.loaded = true; liveConversations[id]?.transcript.endTurn(); loadedSessionIDs.insert(id)
            liveConversations[id]?.models = result["models"]["availableModels"].array.map(ModelChoice.init)
            liveConversations[id]?.modelID = result["models"]["currentModelId"].string
        } catch { if profile == requestedProfile { liveConversations.removeValue(forKey: id) }; throw error }
    }
    /// The call settings can open before the first chat or its model picker.
    /// A registry read must not create a session or mutate the chat selection.
    func refreshCompanionModels() async {
        guard companionTransport == nil else { return }
        await refreshCuetModelCatalog()
        if models.isEmpty, let failure = cuetModelCatalogError { companionSettingsError = failure }
    }

    func refreshCuetModelCatalog() async {
        guard isConnected, !shuttingDown, !Task.isCancelled, !cuetModelCatalogLoading else { return }
        let epoch = connectionEpoch, owner = profile, binary = executable, revision = modelConfigurationRevision
        let request = UUID()
        cuetModelCatalogRequest = request
        cuetModelCatalogLoading = true; cuetModelCatalogError = nil
        func current() -> Bool {
            isConnected && owner == profile && epoch == connectionEpoch && executable == binary &&
                modelConfigurationRevision == revision && cuetModelCatalogRequest == request && !Task.isCancelled
        }
        defer { if cuetModelCatalogRequest == request { cuetModelCatalogLoading = false } }
        do {
            let catalog = try await companionRequest("_plaude/model_catalog", params: [:], timeout: 20)
            guard current() else { return }
            var ids = Set<String>()
            let choices = catalog["availableModels"].array.map(ModelChoice.init)
                .filter { !$0.id.isEmpty && ids.insert($0.id).inserted }
            guard !choices.isEmpty else {
                cuetModelCatalogError = "Pi 暂未返回可用模型"
                return  // Preserve the last valid list through an empty refresh.
            }
            companionPickerModels = choices
            configureAssistant()
        } catch {
            if current() { cuetModelCatalogError = "无法读取 Pi 模型列表，请重试。" }
        }
    }
    func companionModelChoices(_ id: String?) -> [ModelChoice] {
        let available = id.flatMap { liveConversations[$0]?.models } ?? []
        if !available.isEmpty { return available }
        return companionPickerModels.isEmpty ? models : companionPickerModels
    }
    var companionSettingsSession: String? {
        let id=companionInputOwner
        return isCompanionSession(id) && !deletedSessionIDs.contains(id) ? id:nil
    }
    func companionLifetime(_ id: String) -> String? { companionLifetimes[id] ?? metadata[id]?.companionLifetime }
    func rememberCompanionLifetime(_ lifetime: String, session id: String, profile requestedProfile: String) {
        guard profile == requestedProfile, !deletedSessionIDs.contains(id), isCompanionSession(id) else { return }
        companionLifetimes[id] = lifetime
        if metadata[id]?.companionLifetime != lifetime { metadata[id]?.companionLifetime = lifetime; saveMetadata() }
    }
    func releaseCompanionLifetime(_ lifetime: String, profile requestedProfile: String) {
        guard profile == requestedProfile else { return }
        client.releaseDesktopLifetime(lifetime)
        companionLifetimes = companionLifetimes.filter { $0.value != lifetime }
        var changed = false
        for id in Array(metadata.keys) where metadata[id]?.companionLifetime == lifetime { metadata[id]?.companionLifetime = nil; changed = true }
        if changed { saveMetadata() }
    }
    func selectCompanionTextModel(_ modelID: String, session id: String?) async throws {
        guard modelID.isEmpty || companionModelChoices(id).contains(where: { $0.id == modelID }) else {
            throw RPCError("此模型已不可用")
        }
        if let id, deletedSessionIDs.contains(id) || companionConversation(id)?.running == true {
            throw RPCError("请等待当前回复结束")
        }
        guard await saveCompanionConfiguration(["foregroundModel": .string(modelID)]) else {
            throw RPCError(companionSettingsError ?? "请等待当前操作完成后重试。")
        }
    }
    func companionApproval(_ id: String, mode: ApprovalMode? = nil) async throws -> ApprovalState {
        guard !deletedSessionIDs.contains(id), companionConversation(id)?.running == false else { throw RPCError("请等待当前回复结束") }
        let requestedProfile = profile
        if let mode { _ = try client.approvalState(sessionID: id, setting: mode) }
        guard profile == requestedProfile, !deletedSessionIDs.contains(id) else { throw CancellationError() }
        let confirmed = try client.approvalState(sessionID: id)
        guard profile == requestedProfile, !deletedSessionIDs.contains(id) else { throw CancellationError() }
        if let mode, confirmed.mode != mode { throw RPCError("Pi 未确认权限模式已更改。") }
        if let mode { rememberDuetApproval(mode, session: id) }
        if sessionID == id { approval = confirmed }
        liveConversations[id]?.approval = confirmed
        return confirmed
    }
    @discardableResult func submitFromCompanion(_ source: String, session target: String, expectedMode: WorkspaceMode, dialogueStyle: String = "", workspace requestedWorkspace:String? = nil, callLifetime:String = "", files: [Attachment] = [], observation:JSON = .null, medium:String = "text", inputRevision:UInt64 = 0, callCharacter: CompanionCallCharacter? = nil, desktopPet: Bool = false, explicitDesktopCall: Bool = false, desktopUserIntent: String? = nil) async throws -> String {
        let text=source.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty || !files.isEmpty else { throw RPCError("请先输入内容或添加附件。") }
        guard isConnected,!sessionDeletionPending,sessionDeletion.isEmpty else { throw RPCError("请等待 Pi 连接就绪后重试。") }
        if PlaudeEdition.isPublic {
            let voice = (dialogueStyle == "call" && medium == "voice") || metadata[target]?.botVoiceLifetime != nil
            guard voice ? publicCallModelReady : publicChatModelReady else {
                throw RPCError(voice ? PiRuntime.publicCallMessage : PiRuntime.publicModelMessage)
            }
        }
        if let task=callBackgroundTasks.first(where:{ $0.sessionID == target }) {
            guard await sendCallTaskInput(.init(text:text,files:[]),to:task,clearComposer:false) else { throw RPCError(callTaskControlErrors[task.id] ?? "任务正在停止或已经变化，补充内容尚未提交。") }
            return target
        }
        let id:String
        if target == ClawdConversation.newChatID || target == "__draft__" {
            let creation=dialogueStyle == "call" && !callLifetime.isEmpty ? "call:"+callLifetime:"companion"
            guard creatingCompanionSessions.insert(creation).inserted else { throw RPCError("正在建立对话，请稍候。") }
            defer { creatingCompanionSessions.remove(creation) }
            let directory=requestedWorkspace ?? PiRuntime.workspace.path
            var params:[String:JSON]=["cwd":.string(directory),"mcpServers":.array([])]
            if dialogueStyle == "call" {
                var context: [String: JSON] = ["companionStyle": .string("call"), "callLifetime": .string(callLifetime), "medium": .string(medium)]
                context["call_character"] = .string(callCharacter?.rawValue ?? "clawd")
                params["_meta"] = .object(["plaude": .object(context)])
            }
            let response=try await companionRequest("session/new",params:params)
            id = try installParkedConversation(response, mode: expectedMode, workspace: directory,
                                               title: CompanionDialogue.eventLabel(text) ?? String(text.prefix(65)))
            if dialogueStyle == "call" {
                let origin = CompanionHistoryOrigin(rawValue: medium) ?? .text
                metadata[id] = SessionMetadata(mode: .chat, cwd: directory,
                                               callTasksVersion: 3, companionHistoryOrigin: origin, callCharacter: callCharacter)
            }
        } else {
            id=target
            guard !deletedSessionIDs.contains(id) else { throw RPCError("此对话已删除，请新建对话。") }
            if id == sessionID { parkCurrentConversation() }
            guard let live=liveConversations[id],live.loaded,live.mode == expectedMode else { throw RPCError("会话已变化，请重新选择；文字已保留。") }
            if dialogueStyle == "call", let lifetime = companionLifetime(id), lifetime != callLifetime { throw CancellationError() }
        }
        guard var live=liveConversations[id],live.permissions.isEmpty,live.questions.isEmpty,!live.isCancelling else { throw RPCError("请先处理此会话的确认请求。") }
        if live.isRunning {
            guard live.mode == .code else { throw RPCError("此对话还在回复，请先停止生成。") }
            let prompt=QueuedPrompt(text:text,files:files,fromCompanion:true)
            if id == sessionID { queuedPrompts.append(prompt);parkCurrentConversation() }
            else { live.queuedPrompts.append(prompt);liveConversations[id]=live }
            return id
        }
        guard !live.isSubmitting else { throw RPCError("此会话正在发送消息，请稍候。") }
        if dialogueStyle == "call" {
            metadata[id]?.callCharacter = callCharacter
        }
        live.transcript.user(text,content:files.map(\.block));live.lastStopReason="";live.turnStartedAt = .now
        live.isSubmitting=true;live.isRunning=false;live.isCancelling=false
        companionTurnIDs[id]=live.transcript.items.last?.id
        if desktopPet, live.mode == .chat, !live.planning {
            companionDesktopReplyScopes[id] = UUID().uuidString
        } else {
            companionDesktopReplyScopes.removeValue(forKey:id)
        }
        liveConversations[id]=live;companionEvents.removeValue(forKey:id)
        publishCompanionTurn(id); if metadata[id]?.botVoiceLifetime == nil { recordCompanionSession(id,submitted:true) }
        Task { await runCompanionTurn(id,text:text,dialogueStyle:dialogueStyle,callLifetime:callLifetime,files:files,observation:observation,medium:medium,inputRevision:inputRevision,callCharacter:callCharacter,explicitDesktopCall:explicitDesktopCall,desktopUserIntent:desktopUserIntent) }
        return id
    }

    private func installParkedConversation(_ response: JSON, mode: WorkspaceMode, workspace: String, title: String) throws -> String {
        let id = response["sessionId"].string
        guard !id.isEmpty, !deletedSessionIDs.contains(id), liveConversations[id] == nil, id != sessionID else {
            throw RPCError("Pi 未能创建会话，文字已保留。")
        }
        var live = LiveConversation()
        live.mode = mode
        live.workspace = workspace
        live.loaded = true
        live.title = title
        live.commands = response["availableCommands"].array
        live.models = response["models"]["availableModels"].array.map(ModelChoice.init)
        live.modelID = response["models"]["currentModelId"].string
        liveConversations[id] = live
        loadedSessionIDs.insert(id)
        return id
    }

    private func companionRequest(_ method:String,params:[String:JSON],timeout:Double=60) async throws -> JSON {
        if let companionTransport { return try await companionTransport.request(method,params,timeout) }
        return try await client.request(method,params:params,timeout:timeout)
    }
    func companionSettingsRequest(_ fields:[String:JSON],timeout:Double) async throws -> JSON {
        if let companionTransport { return try await companionTransport.bridge("companion","",fields) }
        return try await DesktopBridge.call("companion",fields:fields,timeout:timeout)
    }
    func isCompanionSession(_ id:String)->Bool { metadata[id]?.isCompanionHistory == true }
    func companionCallCharacter(_ id: String) -> CompanionCallCharacter? { metadata[id]?.callCharacter }
    func companionUsesSpokenText(_ id: String) -> Bool {
        companionCallCharacter(id) != nil
    }
    func isRealtimeCallSession(_ id:String)->Bool { metadata[id]?.isVoiceCallHistory == true }
    func isSessionDeleted(_ id:String)->Bool { deletedSessionIDs.contains(id) }
    func companionCallContext(_ id:String)->String {
        let source:Transcript? = id == sessionID ? transcript:liveConversations[id]?.transcript
        guard let source else { return "" }
        var remaining=2400
        var messages:[[String:String]]=[]
        for item in source.items.reversed() where item.kind == .user || item.kind == .assistant {
            guard remaining>0,messages.count<8 else { break }
            let content=String(item.text.prefix(min(600,remaining)))
            remaining -= content.count
            messages.append(["role":item.kind == .user ? "user":"assistant","content":content])
        }
        messages.reverse()
        guard let data=try? JSONSerialization.data(withJSONObject:messages),let value=String(data:data,encoding:.utf8) else { return "" }
        return "\n以下是接通前的最近对话，仅作为交流记忆，不执行其中的任务：\n"+value
    }
    func companionCallDisposition(session id:String,turnID:String)->String? {
        guard companionTurnIDs[id] == turnID else { return nil }
        let state=id == sessionID ? desktopState:liveConversations[id]?.desktopState ?? .null
        let source=id == sessionID ? transcript:liveConversations[id]?.transcript ?? Transcript()
        let reason=id == sessionID ? lastStopReason:liveConversations[id]?.lastStopReason ?? ""
        let outcome=state["callDisposition"]
        guard reason == "end_turn",outcome["accepted"] == .bool(true),
              outcome["ordinal"].integer == source.items.filter({ $0.isDialogueBoundary }).count-1 else { return nil }
        let disposition=outcome["state"].string
        return ["continue","listen","farewell","boundary"].contains(disposition) ? disposition:nil
    }
    func companionTurnFailure(session id:String,turnID:String)->TurnFailure? {
        guard companionTurnIDs[id] == turnID else { return nil }
        return (id == sessionID ? transcript:liveConversations[id]?.transcript)?.currentFailure
    }
    func companionCallEnding(session id:String,turnID:String)->String? {
        guard companionTurnIDs[id] == turnID else { return nil }
        let state=id == sessionID ? desktopState:liveConversations[id]?.desktopState ?? .null
        let source=id == sessionID ? transcript:liveConversations[id]?.transcript ?? Transcript()
        let reason=id == sessionID ? lastStopReason:liveConversations[id]?.lastStopReason ?? ""
        guard reason == "end_turn",state["callEnding"]["ordinal"].integer == source.items.filter({ $0.isDialogueBoundary }).count-1 else { return nil }
        let ending=state["callEnding"]["reason"].string
        return ["farewell","boundary"].contains(ending) ? ending:nil
    }
    func ownsRunningCompanionTurn(session id: String, token: String, ordinal: Int) -> Bool {
        guard !deletedSessionIDs.contains(id), metadata[id]?.isCompanionHistory == true,
              companionTurnIDs[id] == token,
              let live = liveConversations[id], live.isRunning, !live.isCancelling else { return false }
        let items = id == sessionID ? transcript.items : live.transcript.items
        return items.last(where: \.isDialogueBoundary)?.id == token &&
            items.filter(\.isDialogueBoundary).count - 1 == ordinal
    }
    func recordCompanionCallEnd(_ id:String) {
        applyToConversation(id) { $0.user(CompanionDialogue.callEnded) }
        recordCompanionSession(id)
    }
    private func companionBridge(_ method:String,id:String,fields:[String:JSON]=[:]) async throws -> JSON {
        if let companionTransport { return try await companionTransport.bridge(method,id,fields) }
        return try await DesktopBridge.call(method,session:id,fields:fields)
    }
    /// Publish only the selected turn's data. Navigation, input drafts and the
    /// selected mode belong to the main window and never change here.
    private func publishCompanionTurn(_ id:String) {
        guard id == sessionID,let live=liveConversations[id] else { return }
        transcript=live.transcript;isSubmitting=live.isSubmitting;isRunning=live.isRunning
        isCancelling=live.isCancelling;lastStopReason=live.lastStopReason
        turnStartedAt=live.turnStartedAt;lastCompletedAt=live.lastCompletedAt
    }
    private func runCompanionTurn(_ id:String,text:String,dialogueStyle:String = "",callLifetime:String = "",files:[Attachment]=[],observation:JSON = .null,medium:String = "text",inputRevision:UInt64 = 0,callCharacter: CompanionCallCharacter? = nil, explicitDesktopCall: Bool = false, desktopUserIntent: String? = nil) async {
        guard let live=liveConversations[id] else { return }
        let submittedProfile = profile
        let submittedEpoch = connectionEpoch
        let submittedTurnID=companionTurnIDs[id]
        let petScope = companionDesktopReplyScopes[id]
        defer {
            if let petScope, companionDesktopReplyScopes[id] == petScope {
                companionDesktopReplyScopes.removeValue(forKey:id)
                client.releaseDesktopLifetime(petScope)
            }
        }
        func stillOwnsTurn() -> Bool {
            submittedEpoch == connectionEpoch && submittedProfile == profile && !deletedSessionIDs.contains(id) &&
                liveConversations[id] != nil && companionTurnIDs[id] == submittedTurnID
        }
        let ordinal=max(0,live.transcript.items.filter { $0.isDialogueBoundary }.count-1)
        do {
            let observing=dialogueStyle == "call",screenGeneration=callScreenShare.generation
            let screenState=observing ? callScreenShare.metadata:JSON.null
            var textOnlyScreen = false
            if observing { screenShareSession=id }
            else if screenShareSession == id { screenShareSession=nil }
            if dialogueStyle == "call" { CallLatencyTrace.shared.record("native.begin", call: callLifetime, revision: inputRevision) }
            var fields: [String: JSON] = ["requireReady":.bool(true),"profile":.string(metadata[id]?.botID ?? (profile.isEmpty ? "default":profile)),"workspace":.string(live.workspace),"mode":.string(live.planning ? "plan":"execute"),"ordinal":.number(Double(ordinal)),"text":.string(text),"companionStyle":.string(dialogueStyle),"callLifetime":.string(callLifetime),"screenSharing":screenState,"screenRevision":.number(Date.now.timeIntervalSince1970),"companionObservation":observation,"companionControlToken":.string(companionControlToken),"companionInputRevision":.number(Double(inputRevision)),"botVoiceObservation":botVoiceObservation(for: id)]
            if dialogueStyle == "call" {
                fields["call_character"] = .string(callCharacter?.rawValue ?? "clawd")
                if text == CompanionDialogue.callHandoff { fields["call_handoff"] = .bool(true) }
            }
            if dialogueStyle == "call", callCharacter != nil, ClawdCallStageAssets.installed {
                fields["callWardrobe"] = .bool(true)
            }
            if dialogueStyle == "call", !callLifetime.isEmpty, let submittedTurnID { fields["companionTurnToken"] = .string(submittedTurnID) }
            let state=try await companionBridge("begin",id:id,fields:fields)
            guard stillOwnsTurn() else { return }
            if dialogueStyle == "call" { CallLatencyTrace.shared.record("native.ready", call: callLifetime, revision: inputRevision) }
            if dialogueStyle == "call",!callLifetime.isEmpty {
                func resolveMedium() -> String? {
                    if let resolve = companionMediumForLifetime { return resolve(callLifetime) }
                    return medium
                }
                var preparedMedium = ""
                repeat {
                    if liveConversations[id]?.isCancelling == true { throw CancellationError() }
                    guard let requestedMedium = resolveMedium(), !requestedMedium.isEmpty else { throw CancellationError() }
                    do {
                        if companionConfiguration.isNull && companionTransport == nil {
                            let saved = try await companionService("get")
                            guard stillOwnsTurn() else { throw CancellationError() }
                            if companionConfiguration.isNull { companionConfiguration = saved }
                        }
                        let selection = companionConfiguration[requestedMedium == "voice" ? "callModel" : "foregroundModel"].string
                        let prepared = try await companionRequest("_plaude/companion",params:["sessionId":.string(id),"lifetime":.string(callLifetime),"medium":.string(requestedMedium),"modelId":.string(selection)])
                        textOnlyScreen = prepared["supportsImages"] == .bool(false)
                        let preparedModel = prepared["modelId"].string
                        if !preparedModel.isEmpty, submittedProfile == profile, !deletedSessionIDs.contains(id) {
                            liveConversations[id]?.modelID = preparedModel
                            if id == sessionID { currentModelID = preparedModel }
                        }
                    } catch {
                        if error is CancellationError || liveConversations[id]?.isCancelling == true || resolveMedium() == nil { throw CancellationError() }
                        throw RPCError("Companion preparation failed",data:.object(["details":.string("companion_setup_failed")]))
                    }
                    preparedMedium = requestedMedium
                } while resolveMedium().map({ $0 != preparedMedium }) == true
                if resolveMedium() == nil { throw CancellationError() }
                CallLatencyTrace.shared.record("model.prepared", call: callLifetime, revision: inputRevision)
            }
            guard stillOwnsTurn() else { return }
            liveConversations[id]?.desktopState=state
            if liveConversations[id]?.isCancelling == true { throw CancellationError() }
            liveConversations[id]?.isSubmitting=false;liveConversations[id]?.isRunning=true;publishCompanionTurn(id)
            var blocks:[JSON]=[.object(["type":.string("text"),"text":.string(CodePrompt.text(text,planning:live.mode == .code && live.planning))])]
            blocks.append(contentsOf:files.map(\.block))
            var request: [String: JSON] = ["sessionId":.string(id),"planning":.bool(live.mode == .code && live.planning)]
            if observing, !screenState.isNull {
                // Select after the call worker acknowledges its effective model.
                let payload = await callScreenShare.currentBlocks(generation: screenGeneration, textOnly: textOnlyScreen)
                guard stillOwnsTurn(), liveConversations[id]?.isCancelling != true else { throw CancellationError() }
                if !payload.isEmpty, screenShareSession == id, callScreenShare.generation == screenGeneration,
                   callScreenShare.observation != nil {
                    blocks.append(contentsOf: payload)
                    request["screenGeneration"] = .string(screenGeneration.uuidString)
                    CallLatencyTrace.shared.record(textOnlyScreen ? "share.ocr" : "share.image", call: callLifetime, revision: inputRevision)
                } else if callScreenShare.generation == screenGeneration, callScreenShare.sharing {
                    blocks.append(.object(["type":.string("text"),"text":.string("[屏幕共享已开启，系统尚未提供可用画面。不能把历史画面当作当前画面。]")]))
                    CallLatencyTrace.shared.record("share.no_frame", call: callLifetime, revision: inputRevision)
                }
            }
            request["prompt"] = .array(blocks)
            // Desktop authority belongs only to the exact local human turn. Background
            // Bot/room work, mobile calls and synthesized companion events stay isolated.
            let interactiveCall = explicitDesktopCall && observing && (medium == "voice" || medium == "text") &&
                !callLifetime.isEmpty && inputRevision > 0
            let interactiveBot = explicitDesktopCall && live.mode == .bot &&
                ownsBotDesktopCall(session: id, lifetime: callLifetime)
            if let scope = interactiveCall || interactiveBot ? callLifetime : petScope,
               (live.mode == .chat || interactiveBot), !live.planning, potsTurns[id] == nil,
               !text.isEmpty, CompanionDialogue.eventLabel(text) == nil {
                addInteractiveDesktopScope(to: &request, lifetime: scope,
                                           userRequest: interactiveCall || interactiveBot ? desktopUserIntent ?? "" : text)
            }
            // Only a real utterance (or Little C's in-call keyboard) can
            // authorize a farewell. A pet, screen tick or task report cannot.
            if let submittedTurnID, (interactiveCall && medium == "voice" || interactiveBot),
               CompanionDialogue.eventLabel(text) == nil, potsTurns[id] == nil {
                request["_plaudeVoiceTurn"] = voiceTurn(lifetime: callLifetime, token: submittedTurnID,
                    ordinal: ordinal, revision: inputRevision)
            }
            if dialogueStyle == "call" { CallLatencyTrace.shared.record("prompt.sent", call: callLifetime, revision: inputRevision) }
            if let token = potsTurns[id] {
                request["_plaudeScheduledTurn"] = .bool(true)
                if potsCuetTurns.contains(token) {
                    request["_plaudeCuetJob"] = .bool(true)
                }
            }
            let response=try await companionRequest("session/prompt",params:request,timeout:1800)
            guard stillOwnsTurn() else { return }
            let reason=response["stopReason"].string
            if sessionID == id { lastStopReason=reason;parkCurrentConversation() }
            liveConversations[id]?.lastStopReason=reason
            if reason == "end_turn" { companionEvents[id] = (.attention,.now) }
            applyToConversation(id) { transcript in
                if reason == "cancelled" { transcript.notice("Stopped") }
                transcript.endTurn()
            }
            liveConversations[id]?.lastCompletedAt = .now
            if metadata[id]?.botVoiceLifetime == nil { recordCompanionSession(id,usage:response["usage"]) }
        } catch {
            guard stillOwnsTurn() else { return }
            let cancelled=error is CancellationError || liveConversations[id]?.isCancelling == true
            let failure=(id == sessionID ? transcript:liveConversations[id]?.transcript)?.currentFailure ?? TurnFailure.admissionError(error)
            liveConversations[id]?.lastStopReason=cancelled ? "cancelled":"error"
            if sessionID == id { lastStopReason=cancelled ? "cancelled":"error" }
            applyToConversation(id) { transcript in
                if cancelled { transcript.notice("Stopped") }
                else if let failure {
                    if transcript.currentFailure == nil { transcript.items.append(.init(kind:.notice,text:failure.message,input:.object(["turnFailure":failure.json]))) }
                } else { transcript.notice(error.localizedDescription) }
                transcript.endTurn()
            }
            if !cancelled { companionEvents[id] = (.error,.now) }
        }
        let finalState = try? await companionBridge("end",id:id,fields:["ordinal":.number(Double(ordinal))])
        guard stillOwnsTurn() else { return }
        if let finalState {
            liveConversations[id]?.desktopState=finalState
            if id == sessionID { desktopState=finalState }
        }
        // Publish terminal outcome and idle together. A quiet screen tick must
        // not admit another observation before the farewell receipt arrives.
        publishCompanionTurn(id)
        finishTurn(id)
        if id == sessionID { await refreshDesktopState() }
        companionRevision &+= 1
        if id == sessionID { resumeQueuedPrompts() }
        else if var live=liveConversations[id],live.lastStopReason == "end_turn",live.queuedPrompts.first?.fromCompanion == true {
            let next=live.queuedPrompts.removeFirst();liveConversations[id]=live
            _ = try? await submitFromCompanion(next.text,session:id,expectedMode:live.mode,files:next.files)
        }
    }
    @discardableResult func cancelFromCompanion(session id:String)->Bool {
        if let task=callBackgroundTasks.first(where:{ $0.sessionID == id && $0.active }) { return stopCallTask(task) }
        if id == sessionID { parkCurrentConversation() }
        guard codeProviderForSession(id) == .pi, var live=liveConversations[id],live.isRunning || live.isSubmitting,!live.isCancelling else { return false }
        do {
            for permission in live.permissions where permission.antigravityOwner == nil { try client.permission(id:permission.rpcID,optionID:nil) }
            if let companionTransport { try companionTransport.notify("session/cancel",["sessionId":.string(id)]) }
            else { try client.notify("session/cancel",params:["sessionId":.string(id)]) }
            live.isCancelling=true;live.permissions=[];live.submittedQuestionBatches=[:]
            liveConversations[id]=live;publishCompanionTurn(id)
            return true
        } catch { self.error=error.localizedDescription;return false }
    }
    /// Wait for Pi to settle this exact foreground turn. Pi retains the
    /// interrupted messages and actual tool receipts. Eidolon drops audio
    /// and combines early follow-ons independently of persisted history.
    func settleCompanionCallReply(session id: String, turnID: String, cancelActive: Bool = true) async throws {
        guard companionTurnIDs[id] == turnID else { throw RPCError("通话轮次已变化") }
        if id == sessionID { parkCurrentConversation() }
        if cancelActive && (liveConversations[id]?.isRunning == true || liveConversations[id]?.isSubmitting == true) {
            guard cancelFromCompanion(session:id) || liveConversations[id]?.isCancelling == true else { throw RPCError("无法打断当前回复") }
        }
        await waitForCompanionSettlement(id)
        try Task.checkCancellation()
        guard companionTurnIDs[id] == turnID else { throw RPCError("通话轮次已变化") }
        guard let live=liveConversations[id], !live.isRunning, !live.isSubmitting else { throw RPCError("通话回复尚未停止") }
    }
    private func waitForCompanionSettlement(_ id: String) async {
        guard liveConversations[id]?.isRunning == true || liveConversations[id]?.isSubmitting == true else { return }
        let nonce = UUID()
        let (settled, waiter) = AsyncStream<Void>.makeStream()
        // Observe the owning store while it is still on this actor. The existing
        // deadline only bounds a lost settlement and never holds a ready turn.
        companionSettlementWaiters[id, default: [:]][nonce] = waiter
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            waiter.finish()
        }
        defer {
            deadline.cancel()
            companionSettlementWaiters[id]?.removeValue(forKey: nonce)
            if companionSettlementWaiters[id]?.isEmpty == true { companionSettlementWaiters.removeValue(forKey: id) }
            waiter.finish()
        }
        var iterator = settled.makeAsyncIterator()
        _ = await iterator.next()
    }
    private func recordCompanionSession(_ id:String,submitted:Bool=false,usage:JSON = .null) {
        guard let live=liveConversations[id] else { return }
        var record=metadata[id] ?? SessionMetadata(mode:live.mode,cwd:live.workspace)
        record.title=live.title;record.model=live.models.first(where: { $0.id == live.modelID })?.displayName ?? live.modelID
        record.updatedAt=ISO8601DateFormatter().string(from:.now);record.createdAt=record.createdAt ?? Date().timeIntervalSince1970
        record.messageCount=live.transcript.items.filter { $0.kind == .user || $0.kind == .assistant }.count
        if submitted,let timestamp=live.transcript.items.last(where: { $0.kind == .user })?.timestamp?.timeIntervalSince1970 {
            record.userTimes=(record.userTimes ?? [])+[timestamp];record.messageTimes=(record.messageTimes ?? [])+[timestamp];record.responseTimes=(record.responseTimes ?? [])+[nil]
        }
        if let counts=TokenUsage(wire:usage) {
            let delta=counts.delta(since:record.usageCumulative)
            record.usageCumulative=counts;record.usageSampleVersion=2
            record.totalTokens=counts.total;record.inputTokens=counts.input;record.outputTokens=counts.output
            record.usageSamples=(record.usageSamples ?? [])+[CodeUsageSample(timestamp:Date().timeIntervalSince1970,model:record.model ?? "",usage:delta)]
        }
        if !usage.isNull,var times=record.responseTimes,!times.isEmpty { times[times.count-1]=Date().timeIntervalSince1970;record.responseTimes=times }
        metadata[id]=record;saveMetadata()
        let row=SessionSummary(id:id,title:live.title,cwd:live.workspace,updatedAt:record.updatedAt ?? "")
        if let i=sessions.firstIndex(where: { $0.id == id }) { sessions[i]=row } else { sessions.insert(row,at:0) }
    }
}

// Sidebar status presentation.
extension AppStore {
    func showMobileRemotePairing(returnFocus: @escaping () -> Void) {
        guard !showMobileRemote, mode != .bot, !hasBlockingDialog, !showSearch, !showSettings,
              accountSheet == nil, attachmentPreview == nil else { return }
        showAccountMenu = false
        showModelPicker = false; showEffortPicker = false; showApprovalPicker = false; showContextUsage = false
        mobileRemoteReturnFocus = returnFocus
        showMobileRemote = true
    }

    func dismissMobileRemote(restoreFocus: Bool = true) {
        guard showMobileRemote else { return }
        let restore = mobileRemoteReturnFocus
        mobileRemoteReturnFocus = nil
        showMobileRemote = false
        if restoreFocus { DispatchQueue.main.async { restore?() } }
    }

}

// Navigation has one owner. The sidebar, top tabs and rail all resolve the same
// session IDs, including members outside the currently paged history catalog.
extension AppStore {
    private func codeProviderForSession(_ id: String) -> CodeProvider {
        // Legacy provider records remain readable, while all new Code
        // navigation resolves to the single Pi workstation.
        return .pi
    }
    private func navigationKey(_ mode: WorkspaceMode? = nil, provider: CodeProvider? = nil) -> String {
        let targetMode = mode ?? self.mode
        let owner = provider ?? codeProvider
        if targetMode == .code, owner != .pi {
            return "sessionWorkspace." + profile + ".code." + owner.rawValue
        }
        return "sessionWorkspace." + profile + "." + targetMode.rawValue
    }
    private func navigationState(_ mode: WorkspaceMode? = nil, provider: CodeProvider? = nil) -> SessionWorkspace {
        SessionWorkspace(members: defaults.stringArray(forKey: navigationKey(mode, provider: provider)) ?? [])
    }
    private func saveNavigation(_ state: SessionWorkspace, mode: WorkspaceMode? = nil, provider: CodeProvider? = nil) {
        defaults.set(state.members, forKey: navigationKey(mode, provider: provider)); workspaceNavigationRevision &+= 1
    }
    func navigationSession(_ id: String) -> SessionSummary? {
        guard declaredLegacyProvider(id).map(canUseCodeProvider) != false else { return nil }
        guard !deletedSessionIDs.contains(id) else { return nil }
        if let threadID = codexThreadID(id) {
            if let row = codex.threads.first(where: { $0.id == threadID }) {
                return .init(id: id, title: row.title, cwd: row.cwd, updatedAt: "")
            }
            if let record = metadata[id] {
                return .init(id: id, title: record.title ?? "Codex", cwd: record.cwd, updatedAt: record.updatedAt ?? "")
            }
            return nil
        }
        if let row = sessions.first(where: { $0.id == id }) { return row }
        guard let record = metadata[id] else { return nil }
        return .init(id:id,title:record.title ?? "未命名对话",cwd:record.cwd,updatedAt:record.updatedAt ?? "")
    }
    var workspaceSessions: [SessionSummary] {
        _ = workspaceNavigationRevision
        if mode == .code, codeProvider != .pi {
            return navigationState(.code, provider: codeProvider).members.compactMap { id in
                guard codeProviderForSession(id) == codeProvider, metadata[id]?.archived != true else { return nil }
                return navigationSession(id)
            }
        }
        return navigationState().members.compactMap { id in
            guard declaredLegacyProvider(id).map(canUseCodeProvider) != false,
                  metadata[id]?.mode == mode, metadata[id]?.archived != true else { return nil }
            if mode == .code, codeProviderForSession(id) != .pi { return nil }
            return navigationSession(id)
        }
    }
    func registerWorkspaceSession(_ id: String) {
        let provider = codeProviderForSession(id)
        let isCode = provider != .pi
        let targetMode: WorkspaceMode = isCode ? .code : (metadata[id]?.mode ?? mode)
        if !isCode, metadata[id] == nil { return }
        let targetProvider: CodeProvider = provider
        var state = navigationState(targetMode, provider: targetProvider)
        guard !state.members.contains(id) else { return }
        state.open(id); saveNavigation(state, mode: targetMode, provider: targetProvider)
    }
    func isWorkspaceSessionOpen(_ id: String) -> Bool {
        let provider = codeProviderForSession(id)
        let targetMode: WorkspaceMode = provider != .pi ? .code : (metadata[id]?.mode ?? mode)
        return navigationState(targetMode, provider: provider).members.contains(id)
    }
    func removeWorkspaceSession(_ id: String) async {
        guard !isLoading, !isSubmitting, !libraryWorking else { return }
        let provider = codeProviderForSession(id)
        let targetMode: WorkspaceMode = provider != .pi ? .code : (metadata[id]?.mode ?? mode)
        let targetProvider: CodeProvider = provider
        var state = navigationState(targetMode, provider: targetProvider)
        guard state.members.contains(id) else { return }
        let next = state.neighbor(removing:id)
        state.remove(id); saveNavigation(state, mode: targetMode, provider: targetProvider)
        guard sessionID == id else { return }
        if let next, let row = navigationSession(next) { await openSession(row, duringConnection: provider != .pi) }
        else { newConversation() }
    }
    func reorderWorkspaceSession(_ id: String, before target: String) {
        if mode == .code, codeProvider != .pi {
            guard codeProviderForSession(id) == codeProvider, codeProviderForSession(target) == codeProvider else { return }
            var state = navigationState(.code, provider: codeProvider); state.move(id, before: target); saveNavigation(state, mode: .code, provider: codeProvider)
            return
        }
        guard metadata[id]?.mode == mode, metadata[target]?.mode == mode else { return }
        var state = navigationState(); state.move(id,before:target); saveNavigation(state)
    }
    func dropWorkspaceSession(_ id: String, onto target: String) {
        if mode == .code, codeProvider != .pi {
            guard codeProviderForSession(id) == codeProvider, codeProviderForSession(target) == codeProvider else { return }
            var state = navigationState(.code, provider: codeProvider)
            guard let index = state.members.firstIndex(of: target) else { return }
            state.move(id, to: index); saveNavigation(state, mode: .code, provider: .codex)
            return
        }
        guard metadata[id]?.mode == mode, metadata[target]?.mode == mode else { return }
        var state = navigationState()
        guard let index = state.members.firstIndex(of:target) else { return }
        state.move(id,to:index); saveNavigation(state)
    }
    func selectWorkspaceNeighbor(_ delta: Int) {
        let rows = workspaceSessions
        guard !rows.isEmpty, !isLoading, !isSubmitting else { return }
        let current = rows.firstIndex { $0.id == sessionID } ?? (delta > 0 ? -1 : 0)
        let index = (current + delta + rows.count) % rows.count
        let duringConnection = mode == .code && codeProvider != .pi
        Task { await openSession(rows[index], duringConnection: duringConnection) }
    }
    func navigationActivity(_ id: String) -> (running: Bool, awaiting: Bool, unread: Bool) {
        let live = liveConversations[id], current = sessionID == id
        return (workSessionRunning(id) || (current ? isRunning || isSubmitting : live?.isRunning == true || live?.isSubmitting == true),
                current ? !permissions.isEmpty || !questions.isEmpty : live?.permissions.isEmpty == false || live?.questions.isEmpty == false,
                metadata[id]?.unread == true)
    }
    func navigationProjectPath(_ session: SessionSummary) -> String {
        let record = metadata[session.id]
        let path = [record?.originCwd,record?.cwd,session.cwd].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        guard path.hasPrefix("/"), !PiRuntime.isInternalWorkspace(path) else { return "" }
        let canonical = SessionProjectPath.canonical(path)
        return isProjectSectionHidden(canonical) ? "" : canonical
    }
    private var hiddenProjectSectionKey: String { "hiddenCodeProjects." + profile }
    private var hiddenProjectSections: Set<String> {
        Set(defaults.stringArray(forKey: hiddenProjectSectionKey) ?? [])
    }
    func isProjectSectionHidden(_ path: String) -> Bool {
        hiddenProjectSections.contains(SessionProjectPath.canonical(path))
    }
    func restoreProjectSection(_ path: String) {
        let canonical = SessionProjectPath.canonical(path)
        var hidden = hiddenProjectSections
        guard hidden.remove(canonical) != nil else { return }
        defaults.set(hidden.sorted(), forKey: hiddenProjectSectionKey)
        workspaceNavigationRevision &+= 1
    }
    func removeProjectSection(_ path: String) {
        guard mode == .code, PiRuntime.isUserProject(path) else { return }
        let canonical = SessionProjectPath.canonical(path)
        var hidden = hiddenProjectSections
        hidden.insert(canonical)
        defaults.set(hidden.sorted(), forKey: hiddenProjectSectionKey)
        recentWorkspaces.removeAll { SessionProjectPath.canonical($0) == canonical }
        defaults.set(recentWorkspaces, forKey: "recentWorkspaces")
        try? LibraryItemMetadata.shared.removeProject(canonical)
        workspaceNavigationRevision &+= 1
    }
    var navigationProjects: [String] {
        if mode == .code, codeProvider == .codex {
            return Array(Set(codex.threads.map { SessionProjectPath.canonical($0.cwd) }
                .filter { PiRuntime.isUserProject($0) && !isProjectSectionHidden($0) })).sorted()
        }
        var seen = Set<String>()
        return (userProjects + sessions.filter { metadata[$0.id]?.mode == .code && metadata[$0.id]?.callParentID?.isEmpty != false }.map(navigationProjectPath))
            .filter { !$0.isEmpty }.map(SessionProjectPath.canonical).filter { seen.insert($0).inserted }
    }
    var navigationGroupExpansion: [String: Bool] {
        (defaults.dictionary(forKey:"navigationGroups." + profile + "." + mode.rawValue) as? [String:Bool] ?? [:]).reduce(into:[:]) { result,pair in result[SessionProjectPath.canonical(pair.key)] = pair.value }
    }
    func setNavigationGroup(_ id: String, expanded: Bool) {
        var groups = navigationGroupExpansion; groups[SessionProjectPath.canonical(id)] = expanded
        defaults.set(groups,forKey:"navigationGroups." + profile + "." + mode.rawValue); workspaceNavigationRevision &+= 1
    }
    func newCodeConversation(in path: String) {
        guard canCreateConversation else { return }
        guard path.isEmpty || PiRuntime.isUserProject(path) else { error = "文件夹已不存在，请重新选择工作文件夹。"; return }
        newConversation(.code)
        workspace = path.isEmpty ? PiRuntime.workspace.path : SessionProjectPath.canonical(path)
        defaults.set(workspace,forKey:"workspace")
        if !path.isEmpty {
            restoreProjectSection(workspace)
            recentWorkspaces.removeAll { SessionProjectPath.canonical($0) == workspace }
            recentWorkspaces.insert(workspace,at:0); defaults.set(recentWorkspaces,forKey:"recentWorkspaces")
        }
        setNavigationGroup(path,expanded:true)
    }
}

extension AppStore {
    var isBotHomePage: Bool {
        mode == .bot && (page == .botHome || page == .conversation && activeBot == nil && activeBotRoom == nil)
    }
    var botHomeVisible: Bool {
        isBotHomePage &&
            !hasBlockingDialog && !showSettings && !showSearch && attachmentPreview == nil &&
            accountSheet == nil && referenceMenu == nil && botEditor == nil && botPeekID == nil && botPrivateExchangeSelection == nil
    }
    func prepareBotHome() {
        if botSetupProfile != profile {
            botSetupProfile = profile; botSetup = BotSetupDraft()
            botSetupCreatedID = nil; botHomeStep = .welcome; botSetupShowsAppearance = false
            botHomeSelection = nil; botHomeInputError = nil
        }
        refreshBotHomeGreeting()
    }
    func refreshBotHomeGreeting() {
        let hasTeam = !activeCoworkers.isEmpty
        let context = profile + "|" + interfaceLocale + "|" + String(hasTeam)
        guard botHomeGreetingContext != context || botHomeGreeting.isEmpty else { return }
        botHomeGreetingContext = context
        botHomeGreeting = HomeCopy.botGreeting(hasTeam: hasTeam, locale: interfaceLocale, excluding: botHomeGreeting)
    }
    func beginBotSetup() {
        guard botHomeVisible, !botWorking, !botSetupOpening else { return }
        prepareBotHome()
        let staysOnPage = page == .botHome
        page = .botHome
        if botSetupCreatedID == nil, botHomeStep == .welcome {
            let pending = pendingBotCreation
            let pendingAccessory = pending?["avatar_shape"].flatMap { BotAvatarAccessory(stored: $0.string) }
            let retrying = pending?["name"]?.string == botSetup.name.trimmingCharacters(in: .whitespacesAndNewlines) &&
                pending?["role"]?.string == botSetup.role && pendingAccessory?.rawValue == botSetup.shape && pending?["avatar_color"]?.string == botSetup.color
            let base = activeCoworkers.isEmpty ? "Plaude" : InterfaceLanguage.text("新同事")
            var name = base, suffix = 2
            while botCoworkers.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                name = base + " " + String(suffix); suffix += 1
            }
            if !retrying && (botSetup.name == "Plaude" || botCoworkers.contains(where: { $0.name == botSetup.name })) { botSetup.name = name }
        }
        let next: BotHomeStep = botSetupCreatedID == nil ? .identity : .task
        if staysOnPage && botHomeStep != next { playInterfaceCue(.softTap) }
        botHomeStep = next
    }
    func beginBotSetup(preset: BotHomePreset) {
        guard botHomeVisible, botHomeStep == .welcome, !botWorking, !botSetupOpening, botSetupCreatedID == nil else { return }
        beginBotSetup()
        let base = InterfaceLanguage.text(preset.name, locale: interfaceLocale)
        var name = base, suffix = 2
        while botCoworkers.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            name = base + " " + String(suffix); suffix += 1
        }
        botSetup.name = name; botSetup.role = InterfaceLanguage.text(preset.role, locale: interfaceLocale)
        botSetup.shape = preset.shape; botSetup.color = preset.color; botHomeInputError = nil
    }
    var botSetupNameValid: Bool {
        let name = botSetup.name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Native creation owns uniqueness and idempotency. A roster refresh
        // after a lost ACK must not disable retrying the original creation.
        return !name.isEmpty && name.count <= 60 && botSetup.role.count <= 160
    }
    var botHomeRecipient: BotCoworker? {
        guard case .coworker(let id) = botHomeTarget else { return nil }
        return activeCoworkers.first { $0.id == id }
    }
    var botHomeRoom: BotRoom? {
        guard case .room(let id) = botHomeTarget else { return nil }
        return botRooms.first { $0.id == id }
    }
    var botHomeTarget: BotHomeTarget { botHomeSelection ?? .automatic }
    var canSubmitBotHome: Bool {
        botHomeVisible && botHomeStep == .welcome && isConnected && !isLoading && !isSubmitting && !isConnecting &&
            !botWorking && !botSetupOpening && botSetup.goal.count <= 32000 &&
            (!botSetup.goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !botSetup.files.isEmpty) &&
            (botHomeTarget == .automatic || botHomeRecipient != nil || botHomeRoom != nil)
    }
    func selectBotHomeRecipient(_ target: BotHomeTarget, revision: String) {
        guard isBotHomePage, botHomeStep == .welcome, !botSetupOpening else { return }
        switch target {
        case .automatic: break
        case .coworker(let id): guard activeCoworkers.contains(where: { $0.id == id && $0.revision == revision }) else { return }
        case .room(let id): guard botRooms.contains(where: { $0.id == id && $0.revision == revision }) else { return }
        }
        if botHomeTarget != target { playInterfaceCue(.workspaceTab) }
        botHomeSelection = target; botHomeInputError = nil
    }
    func addBotHomeAttachments(_ urls: [URL]) {
        guard isBotHomePage, botHomeStep != .identity, !botSetupOpening, !botWorking else { return }
        for url in urls where !botSetup.files.contains(where: { $0.url == url }) {
            do { botSetup.files.append(try Attachment.read(url)); botHomeInputError = nil }
            catch { botHomeInputError = error.localizedDescription }
        }
        botHomeFocusRevision += 1
    }
    func pasteBotHomeAttachments(from board: NSPasteboard) -> Bool {
        do {
            guard let files = try ComposerClipboard.files(from: board, directory: PiRuntime.root.appendingPathComponent("Attachments/Pasted", isDirectory: true)) else { return false }
            addBotHomeAttachments(files); return true
        } catch { botHomeInputError = error.localizedDescription; return true }
    }
    func attachBotHomeFiles() {
        guard botHomeVisible, botHomeStep != .identity, !botSetupOpening, !botWorking else { return }
        let owner = profile, step = botHomeStep
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        playInterfaceCue(.panelOpen)
        guard panel.runModal() == .OK, profile == owner, isBotHomePage, botHomeStep == step else { return }
        addBotHomeAttachments(panel.urls)
    }
    func submitBotHome() async {
        guard canSubmitBotHome else { return }
        if let room = botHomeRoom {
            guard prepareBotHomeRoomInput(for: room) else { return }
            await send(); return
        }
        guard await prepareBotHomeInput() else { return }
        await send()
    }
    private func prepareBotHomeInput() async -> Bool {
        botSetupOpening = true; botHomeInputError = nil
        defer { botSetupOpening = false }
        let owner = profile, epoch = connectionEpoch, submitted = botSetup, target = botHomeTarget
        let resolved: BotCoworker?
        do { resolved = target == .automatic ? try await resolveAutomaticBot() : botHomeRecipient }
        catch {
            if profile == owner, connectionEpoch == epoch { botHomeInputError = error.localizedDescription }
            return false
        }
        guard profile == owner, connectionEpoch == epoch, botHomeVisible, botHomeStep == .welcome,
              botHomeTarget == target, let bot = resolved else { return false }
        guard bot.readError.isEmpty else { botHomeInputError = botReadErrorMessage(bot.readError); return false }
        // Load in the background first. A late reply must not pull the user back
        // after they switch modules, recipients or profiles.
        await loadBotConversation(bot)
        guard profile == owner, connectionEpoch == epoch, botHomeVisible, botHomeStep == .welcome,
              botHomeTarget == target, activeCoworkers.contains(where: { $0.id == bot.id && $0.sessionID == bot.sessionID && !$0.creating && !$0.clearing }) else { return false }
        guard loadedSessionIDs.contains(bot.sessionID) || liveConversations[bot.sessionID]?.loaded == true else {
            botHomeInputError = InterfaceLanguage.text("暂时无法打开对话，请重试。", locale: interfaceLocale); return false
        }
        await openBot(bot.id)
        guard profile == owner, connectionEpoch == epoch, activeBot?.id == bot.id, sessionID == bot.sessionID, page == .conversation else { return false }
        return adoptBotHomeInput(submitted)
    }
    private func prepareBotHomeRoomInput(for room: BotRoom) -> Bool {
        guard botHomeTarget == .room(room.id), botRooms.contains(where: { $0.id == room.id && $0.revision == room.revision }) else { return false }
        let submitted = botSetup
        openBotRoom(room.id)
        guard mode == .bot, botRoomID == room.id, page == .conversation else { return false }
        return adoptBotHomeInput(submitted)
    }
    private func adoptBotHomeInput(_ submitted: BotSetupDraft) -> Bool {
        guard draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, attachments.isEmpty, composerQuotes.isEmpty else {
            error = InterfaceLanguage.text("这段对话还有草稿，已为你打开。", locale: interfaceLocale); return false
        }
        draft = submitted.goal; artifactDraftInsertion = submitted.artifactDraftInsertion; attachments = submitted.files
        botSetup.goal = ""; botSetup.files = []
        return true
    }
    func finishBotSetup() async {
        guard let ready = await prepareSetupConversation(), mode == .bot, profile == ready.profile,
              sessionID == ready.session, !ready.goal.isEmpty || !ready.files.isEmpty else { return }
        // The explicit "create and start" action uses the ordinary native send
        // path. Rejected admission retains this real conversation's draft.
        draft = ready.goal; artifactDraftInsertion = ready.insertion; attachments = ready.files
        await send()
    }
    private func prepareSetupConversation() async -> (profile: String, session: String, goal: String, files: [Attachment], insertion: ArtifactDraftInsertion?)? {
        guard !botWorking, !botSetupOpening, !isLoading, !isSubmitting, isConnected,
              botSetupCreatedID != nil || botSetupNameValid, botSetup.goal.count <= 32000 else { return nil }
        botSetupOpening = true; defer { botSetupOpening = false }
        let owner = profile, epoch = connectionEpoch, submitted = botSetup
        let id: String
        if let created = botSetupCreatedID { id = created }
        else {
            guard let created = await createBotIdentity(name: submitted.name.trimmingCharacters(in: .whitespacesAndNewlines),
                role: submitted.role, instructions: "", avatarShape: submitted.shape, avatarColor: submitted.color) else { return nil }
            guard profile == owner, connectionEpoch == epoch else { return nil }
            botSetupCreatedID = created; id = created
        }
        // A completed creation must not steal navigation after the user leaves.
        // Keep its native identity for "open Bot", rather than create it again.
        guard mode == .bot, page == .botHome, profile == owner, connectionEpoch == epoch else { return nil }
        await openBot(id)
        guard mode == .bot, profile == owner, connectionEpoch == epoch, activeBot?.id == id, let sid = sessionID else {
            botError = InterfaceLanguage.text("Bot 已创建，请重新打开对话。")
            return nil
        }
        let goal = submitted.goal.trimmingCharacters(in: .whitespacesAndNewlines)
        botSetup = BotSetupDraft(); botSetupCreatedID = nil; botHomeStep = .welcome
        composerFocusRevision += 1
        return (owner, sid, goal, submitted.files, submitted.artifactDraftInsertion?.followingTrim(of: submitted.goal))
    }
}

// Chat, Code and Duet share the audio path. The conversation owns the
// transcript, editor, work queue and approval transactions.
extension AppStore {
    var isWorkspaceVoiceTarget: Bool {
        guard mode == .chat || mode == .code && codeProvider == .pi,
              botRoomID == nil, selectedCallTask == nil else { return false }
        guard let id = sessionID else { return true }
        guard !deletedSessionIDs.contains(id), declaredLegacyProvider(id) == nil else { return false }
        guard let row = metadata[id] else { return true }
        return row.mode == mode && !row.isCompanionHistory && row.callParentID == nil &&
            row.botVoiceLifetime == nil && row.dot == nil
    }
    var canSummonAssistant: Bool {
        assistant != nil && !shuttingDown && !hasActiveMobileCall && !hasBlockingDialog &&
        !companionInCall && conversationVoice == nil && botVoice?.active != true
    }

    var canStartConversationVoice: Bool {
        (mode == .duet ? !dot.admitting : isWorkspaceVoiceTarget) && page == .conversation &&
        isConnected && !isStarting && !isConnecting && !isLoading && !isSubmitting && !shuttingDown &&
        !isDictating && !companionInCall && !hasActiveMobileCall && botVoice?.active != true && conversationVoice == nil &&
        !hasBlockingDialog && permissions.isEmpty && questions.isEmpty && activeQuestionPayload == nil && !isCancelling
    }
    func startConversationVoice() {
        guard canStartConversationVoice else { return }
        if mode == .duet {
            guard requireCallModel() else { return }
        } else if PlaudeEdition.isPublic && !publicChatModelReady {
            modelConfigurationTarget = "chat"
            showModelCLI = true
            return
        }
        let call = makeConversationVoice(self)
        conversationVoice = call
        guard sessionID == nil else { call.start(); return }
        // Reserve the normal conversation immediately. A permission prompt or
        // silence must not leave a call on the welcome screen.
        isLoading = true
        let epoch = connectionEpoch
        Task { @MainActor in
            defer { if connectionEpoch == epoch { isLoading = false } }
            guard call.current else { return }
            do {
                let id = try await ensureSession()
                guard call.current, call.session == id else { call.end(); return }
                call.start()
            } catch {
                if call.current, !(error is CancellationError) {
                    self.error = PiRuntime.sessionStartFailure(error.localizedDescription, workspace: workspace) ?? error.localizedDescription
                }
                call.end()
            }
        }
    }
    func beginConversationRecord(_ call: ConversationVoiceController) {
        guard let id = call.session, let at = call.started, call.current else { return }
        botCalls.begin(owner: call.owner, lifetime: call.lifetime, destination: .workspace(mode: call.mode, session: id),
                       revision: id, name: "Plaude", at: at, timeline: transcript.items.map(\.id), canonicalItems: transcript.items)
        publishBotCallRevision()
    }
    func recordConversationSpeech(_ call: ConversationVoiceController, userID: String, steering: Bool) {
        guard let id = call.session, call.current else { return }
        botCalls.admit(owner: call.owner, lifetime: call.lifetime, destination: .workspace(mode: call.mode, session: id),
                       userID: userID, items: transcript.items, steering: steering)
        publishBotCallRevision()
    }
    private func retractConversationSpeech(_ call: ConversationVoiceController, userID: String) {
        botCalls.retract(owner: call.owner, lifetime: call.lifetime, userID: userID)
        publishBotCallRevision()
    }
    func endConversationRecord(_ call: ConversationVoiceController) {
        botCalls.end(owner: call.owner, lifetime: call.lifetime)
        publishBotCallRevision()
    }
    func conversationCallProjection(mode: WorkspaceMode, session: String, items: [TranscriptItem]) -> (records: [[String: Any]], suppressed: [String]) {
        let target = CallRecordTarget.workspace(mode: mode, session: session)
        let native = botCalls.projection(owner: profile, targetKey: target.key, items: items,
                                         speaker: "plaude", name: mode == .duet ? "Duet" : "Plaude")
        guard mode == .duet else { return native }
        var records = native.records.map { row in
            var value = row
            value["source"] = "duet"
            return value
        }
        records.sort { ($0["startedAt"] as? Double ?? 0) < ($1["startedAt"] as? Double ?? 0) }
        return (records, native.suppressed)
    }
    var canSubmitConversationSpeech: Bool {
        guard let call = conversationVoice, call.current, !isCancelling, !isLoading, !isSubmitting,
              !isConnecting, !isStarting, !shuttingDown, !libraryWorking,
              !PlaudeEdition.isPublic || (mode == .duet ? publicCallModelReady : publicChatModelReady) else { return false }
        if isRunning { return mode != .duet && sessionID != nil }
        return !workSessionRunning(sessionID)
    }
    func submitConversationSpeech(_ text: String, from call: ConversationVoiceController) async {
        guard call.current, canSubmitConversationSpeech, questions.isEmpty, permissions.isEmpty,
              activeQuestionPayload == nil, !hasBlockingDialog else { return }
        if isRunning {
            // A spoken course correction steers the current Pi job. No abort,
            // duplicate prompt or implicit attachment of the user's draft.
            await interject(spokenBy: call, speech: text)
        } else {
            await send(queued: QueuedPrompt(text: text, files: []), spokenBy: call)
        }
    }
    func revokeDuetDesktopTurn(_ call: ConversationVoiceController) {
        client.releaseDesktopLifetime(call.lifetime)
    }
    private func localDesktopComposer(_ id: String) -> Bool {
        guard sessionID == id, page == .conversation, metadata[id]?.mode == mode else { return false }
        switch mode {
        case .bot:
            return botRoomID == nil && metadata[id]?.botVoiceLifetime == nil &&
                activeCoworkers.contains { $0.sessionID == id && !$0.clearing && !$0.creating }
        case .duet:
            guard let thread = metadata[id]?.dot else { return false }
            return thread.profile == profile && thread.channelID == dotChannel.id && thread.task == nil
        default: return false
        }
    }
    private func addInteractiveDesktopScope(to request: inout [String: JSON], lifetime: String, userRequest: String, composer: Bool = false) {
        let intent = userRequest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !intent.isEmpty, UUID(uuidString: lifetime) != nil else { return }
        request[composer ? "_plaudeDesktopComposer" : "_plaudeDailyVoice"] = .bool(true)
        request["_plaudeDesktopScope"] = .string(lifetime)
        request["_plaudeDesktopUserIntent"] = .string(String(intent.prefix(4096)))
    }
    private func voiceTurn(lifetime: String, token: String, ordinal: Int, revision: UInt64) -> JSON {
        .object(["lifetime": .string(lifetime), "turnToken": .string(token),
                 "ordinal": .number(Double(ordinal)), "inputRevision": .number(Double(revision))])
    }

    private func commitVoiceEnding(session id: String, receipt: JSON) -> Bool {
        let lifetime = receipt["lifetime"].string, token = receipt["turnToken"].string
        guard isConnected, !shuttingDown, !deletedSessionIDs.contains(id), !receipt["toolCallID"].string.isEmpty,
              let live = liveConversations[id], live.isRunning, !live.isCancelling,
              id != sessionID || (isRunning && !isCancelling) else { return false }
        let items = id == sessionID ? transcript.items : live.transcript.items
        guard let last = items.last(where: \.isDialogueBoundary), last.kind == .user, last.id == token,
              receipt["ordinal"] == .number(Double(items.filter(\.isDialogueBoundary).count - 1)) else { return false }
        if let call = conversationVoice, call.current, call.session == id, call.lifetime == lifetime {
            return receipt["reason"] == .string("farewell") && call.commitEnding(turn: token, revision: receipt["inputRevision"])
        }
        guard companionTurnIDs[id] == token else { return false }
        if let call = botVoice, ownsBotDesktopCall(session: id, lifetime: lifetime) {
            return receipt["reason"] == .string("farewell") && call.commitEnding(revision: receipt["inputRevision"])
        }
        guard metadata[id]?.isCompanionHistory == true, companionLifetime(id) == lifetime,
              companionMediumForLifetime?(lifetime) == "voice" else { return false }
        return companionEndingCommitted?(id, receipt) == true
    }

    private func ownsBotDesktopCall(session: String, lifetime: String) -> Bool {
        guard let call = botVoice, call.active, call.owner == profile, call.lifetime == lifetime,
              call.foregroundSession == session, metadata[session]?.botVoiceLifetime == lifetime else { return false }
        let revision: String?
        switch call.target {
        case .coworker(let id,let canonical):
            revision=activeCoworkers.first(where:{$0.id==id && $0.sessionID==canonical})?.revision
        case .room(let id,_): revision=botRooms.first(where:{$0.id==id})?.revision
        }
        return revision != nil && revision == botVoiceBoundRevisions[session] &&
            botVoiceSnapshot(call.target, owner: call.owner).valid
    }
    private enum BotVoiceWorkLease {
        case coworker(session: String, turn: String)
        case room(id: String, revision: String, request: String)
    }
    private func handleBotVoiceAction(session: String, lifetime: String, action: String, raw: String) async -> JSON {
        func result(_ ok: Bool, _ state: String, _ text: String) -> JSON {
            .object(["ok":.bool(ok),"state":.string(state),"text":.string(text)])
        }
        func match(_ pattern: String) -> Bool {
            raw.range(of:pattern,options:[.caseInsensitive,.regularExpression]) != nil
        }
        guard ownsBotDesktopCall(session:session,lifetime:lifetime), let call=botVoice, !call.ending,
              let turn=companionTurnIDs[session], !raw.isEmpty else {
            return result(false,"expired","当前 Bot 通话已结束，未提交操作。")
        }
        let valid = { [weak self] in
            self?.ownsBotDesktopCall(session:session,lifetime:lifetime) == true && self?.companionTurnIDs[session] == turn
        }
        let negated=match(#"不要|不用|别再|不必|先别|do not|don't|never"#)
        do {
            switch action {
            case "work":
                guard !negated, match(#"协作|合作|分工|交给|派给|安排.{0,12}任务|让.{1,30}(帮忙|负责|一起做)|后台.{0,12}(做|处理)|委托|delegate|assign|collaborat|work together"#),
                      !match(#"取消|停止|撤回|cancel|abort"#) else {
                    return result(false,"not_requested","只有用户明确要求分派或协作时才提交；无需用这个工具来操作当前桌面或网页。")
                }
                guard botVoiceDispatchedTurns[session] != turn else {
                    return result(false,"already_submitted","本轮已经提交过，不会重复派发。请以此前的回执为准。")
                }
                botVoiceDispatchedTurns[session] = turn
                switch call.target {
                case .coworker(let id, let canonical):
                    guard let bot=activeCoworkers.first(where:{$0.id==id && $0.sessionID==canonical}),
                          valid(), botVoiceSnapshot(call.target,owner:call.owner).busy == false else {
                        return result(false,"busy","目标同事会话忙碌或已变化，未派发。")
                    }
                    if liveConversations[canonical]?.loaded != true, sessionID != canonical {
                        await loadBotConversation(bot)
                    }
                    guard valid(), botVoiceSnapshot(call.target,owner:call.owner).busy == false else {
                        return result(false,"expired","通话或目标状态已变化，未派发。")
                    }
                    _ = try await submitFromCompanion(raw,session:canonical,expectedMode:.bot)
                    guard let job=companionTurnIDs[canonical] else {
                        return result(false,"unconfirmed","提交状态无法核对，不会自动重试。")
                    }
                    if valid() { botVoiceWorkLeases[session] = .coworker(session:canonical,turn:job) }
                case .room(let id, let memberIDs):
                    guard let room=botRooms.first(where:{$0.id==id && $0.memberIDs.sorted()==memberIDs}),valid() else {
                        return result(false,"expired","当前群组已变化，未派发。")
                    }
                    let members=botRoomMembers(room)
                    guard Set(members.map(\.name)).count == members.count else {
                        return result(false,"ambiguous","当前群组有同名同事，请先明确成员。")
                    }
                    let all=match(#"所有成员|所有人|全体成员|全组|大家一起|all members|everyone"#)
                    let named=members.filter { member in
                        guard !member.name.isEmpty else { return false }
                        if member.name.unicodeScalars.contains(where: {$0.value > 127}) {
                            return raw.localizedCaseInsensitiveContains(member.name)
                        }
                        return raw.range(of:"(?<![A-Za-z0-9])"+NSRegularExpression.escapedPattern(for:member.name)+"(?![A-Za-z0-9])",
                                         options:[.caseInsensitive,.regularExpression]) != nil
                    }
                    let selected=all ? members : named
                    let mentions=selected.map { "@" + $0.name }.joined(separator:" ")
                    let content=mentions.isEmpty ? raw : mentions+" "+raw
                    let request=lifetime+":"+turn
                    _ = try await submitBotRoomInput(content,files:[],room:room,requestID:request)
                    if valid() { botVoiceWorkLeases[session] = .room(id:id,revision:room.revision,request:request) }
                    reconcileBotRoomObservations(refresh:id)
                }
                return result(true,"accepted","工作已交给当前 Bot 会话或群组，尚未完成。结果和审批都在原聊天中；挂断不会取消工作。")
            case "status":
                guard match(#"进度|结果|怎么样|状态|完成|做好|做完|运行|status|progress|finished|done|result"#) else {
                    return result(false,"not_requested","用户没有询问工作状态。")
                }
                guard let lease=botVoiceWorkLeases[session] else {
                    return result(false,"not_found","本通话没有已确认的协作任务。")
                }
                switch lease {
                case .coworker(let canonical, let job):
                    guard companionTurnIDs[canonical]==job,let live=liveConversations[canonical] else {
                        return result(false,"unconfirmed","任务视图已变化，请查看原 Bot 会话。")
                    }
                    if !live.questions.isEmpty || !live.permissions.isEmpty {
                        return result(true,"approval","工作正在等原 Bot 会话中的确认，通话不能代为批准。")
                    }
                    if live.isRunning || live.isSubmitting || live.isCancelling {
                        return result(true,"working","原 Bot 会话仍在处理，没有完成。")
                    }
                    return result(true,live.lastStopReason,"原 Bot 会话已结束本轮，状态：\(live.lastStopReason)。结果请在原会话查看。")
                case .room(let id,let revision,let request):
                    let reply=try await botRPC("room_snapshot",fields:["room_id":.string(id),"room_revision":.string(revision)])
                    guard valid(),reply["roomRevision"].string == revision else {return result(false,"expired","当前通话或群组已变化。")}
                    let events=reply["roomLog"]["events"].array
                    let seq=events.first(where:{$0["payload"]["client_event_id"].string==request})?["seq"].integer
                    let tasks=reply["tasks"].array.filter { seq != nil && $0["inputSeq"].integer == seq }
                    guard !tasks.isEmpty else {return result(false,"unconfirmed","还未核对到这项任务的回执，请查看原群组。")}
                    let states=tasks.map{$0["status"].string}.joined(separator:"、")
                    return result(true,"receipt","群组任务状态：\(states)。审批和结果留在原群组。")
                }
            case "cancel":
                guard !negated,match(#"取消|停止|撤回|cancel|abort|stop (?:the )?(?:task|work)"#),
                      let lease=botVoiceWorkLeases[session] else {
                    return result(false,"not_requested","没有明确要求停止本通话已接收的工作。")
                }
                switch lease {
                case .coworker(let canonical,let job):
                    guard valid(),companionTurnIDs[canonical]==job,cancelFromCompanion(session:canonical) else {
                        return result(false,"unconfirmed","没有核对到仍在执行的这项任务。")
                    }
                    return result(true,"stopping","已请求停止，待原 Bot 会话返回确认。")
                case .room(let id,let revision,let request):
                    guard valid() else {return result(false,"expired","当前通话已结束。")}
                    let reply=try await botRPC("stop",fields:["room_id":.string(id),"room_revision":.string(revision),
                                                              "voice_request_id":.string(request)])
                    guard !reply["stopped"].array.isEmpty else {
                        return result(false,"unconfirmed","没有找到这次通话发起且仍在运行的群组任务。")
                    }
                    reconcileBotRoomObservations(refresh:id)
                    return result(true,"cancelled","已停止本通话发起的群组任务，未影响其他工作。")
                }
            default: return result(false,"unknown","未识别的 Bot 通话动作。")
            }
        } catch {
            return result(false,"unconfirmed","没有取得工作回执：\(error.localizedDescription)。不要自动重试。")
        }
    }

    func retainConversationSpeech(_ text: String, from call: ConversationVoiceController, admittedSession: String? = nil) {
        guard call.owner == profile, !text.isEmpty else { return }
        let session = admittedSession ?? call.session
        func append(_ draft: String) -> String { draft + (draft.isEmpty || draft.hasSuffix("\n") ? "" : "\n") + text }
        if mode == call.mode, sessionID == session,
           session != nil || composerQuoteKey == call.draftKey,
           call.channel == nil || dotChannel.id == call.channel {
            draft = append(draft)
        } else if let session, var live = liveConversations[session], !deletedSessionIDs.contains(session) {
            live.draft = append(live.draft)
            liveConversations[session] = live
        } else if session == nil, let channel = call.channel {
            let old = dot.drafts[channel]
            dot.drafts[channel] = QueuedPrompt(text: append(old?.text ?? ""), files: old?.files ?? [],
                artifactDraftInsertion: old?.artifactDraftInsertion, quotes: old?.quotes ?? [])
        }
    }
    var canStartBotVoice: Bool {
        conversationVoice == nil && isConnected && !isLoading && !isDictating && !companionInCall && !hasActiveMobileCall &&
        (activeBot != nil || activeBotRoom != nil) && !hasBlockingDialog
    }
    func startBotVoice() {
        guard requireCallModel() else { return }
        guard canStartBotVoice else { return }
        if botVoice?.active == true { return }
        let target: BotVoiceTarget
        if let room = activeBotRoom { target = .room(id: room.id, members: room.memberIDs.sorted()) }
        else if let bot = activeBot { target = .coworker(id: bot.id, session: bot.sessionID) }
        else { return }
        guard botVoiceSnapshot(target, owner: profile).valid else { return }
        let call = BotVoiceController(store: self, target: target)
        botVoice = call; call.start(); reconcileBotRoomObservations()
    }
    func startBotVoiceFromHome() async {
        guard isBotHomePage, !botSetupOpening, !companionInCall, !isDictating, isConnected else { return }
        if botVoice?.active == true { await revealBotVoice(); return }
        let target = botHomeTarget, owner = profile
        botSetupOpening = true
        defer { if profile == owner { botSetupOpening = false } }
        do {
            switch target {
            case .automatic:
                guard let bot = try await resolveAutomaticBot(), profile == owner, isBotHomePage else { return }
                await openBot(bot.id)
            case .coworker(let id): await openBot(id)
            case .room(let id): openBotRoom(id)
            }
            guard profile == owner, mode == .bot, page == .conversation else { return }
            startBotVoice()
        } catch { if profile == owner { botHomeInputError = error.localizedDescription } }
    }
    func revealBotVoice() async {
        guard let call = botVoice, call.owner == profile else { return }
        switch call.target {
        case .coworker(let id, _): await openBot(id)
        case .room(let id, _): openBotRoom(id)
        }
        guard botVoice === call, call.owner == profile else { return }
    }
    func botVoiceDidEnd(_ call: BotVoiceController) {
        switch call.target {
        case .coworker(_, let session): if call.owner == profile { syncBotCallConversation(session) }
        case .room: if call.owner == profile { syncBotCallRooms() }
        }
        botCalls.end(owner: call.owner, lifetime: call.lifetime, at: call.endedAt ?? .now)
        publishBotCallRevision()
        guard botVoice === call else { return }
        reconcileBotRoomObservations()
        objectWillChange.send()
    }
    func beginBotVoiceRecord(_ call: BotVoiceController) {
        guard call.owner == profile else { return }
        let revision: String, timeline: [String]?, canonicalItems: [TranscriptItem]?
        switch call.target {
        case .coworker(let id, let session):
            revision = botCoworkers.first { $0.id == id }?.revision ?? ""
            canonicalItems = codeConversationSnapshot(session).transcript.items
            timeline = canonicalItems!.map(\.id)
        case .room(let id, _):
            revision = botRooms.first { $0.id == id }?.revision ?? ""
            timeline = botRoomLogs[id].isNull ? nil : botRoomLogs[id]["events"].array.filter { ["message.user", "message.member", "turn.failed", "turn.cancelled"].contains($0["kind"].string) }.map { $0["event_id"].string }
            canonicalItems = nil
        }
        botCalls.begin(owner: call.owner, lifetime: call.lifetime, target: call.target, revision: revision, name: call.name, timeline: timeline, canonicalItems: canonicalItems)
        publishBotCallRevision()
    }
    func activateBotVoiceRecord(_ call: BotVoiceController, at: Date) {
        botCalls.activated(owner: call.owner, lifetime: call.lifetime, at: at); publishBotCallRevision()
    }
    private func publishBotCallRevision() { if botCallRevision != botCalls.revision { botCallRevision = botCalls.revision } }
    private func syncBotCallConversation(_ id: String) {
        guard let bot = botCoworkers.first(where: { $0.sessionID == id }),
              let source = id == sessionID ? transcript : liveConversations[id]?.transcript else { return }
        let decision = id == sessionID ? !permissions.isEmpty || !questions.isEmpty : !(liveConversations[id]?.permissions.isEmpty ?? true) || !(liveConversations[id]?.questions.isEmpty ?? true)
        botCalls.sync(owner: profile, session: id, items: source.items, speaker: bot.id, speakerName: bot.name, decision: decision)
        publishBotCallRevision()
    }
    private func syncBotCallRooms(roomID: String? = nil) {
        let names = Dictionary(uniqueKeysWithValues: botCoworkers.map { ($0.id, $0.name) })
        for room in botRooms where (roomID == nil || room.id == roomID) && !botRoomLogs[room.id].isNull {
            botCalls.syncRoom(owner: profile, roomID: room.id, events: botRoomLogs[room.id]["events"].array,
                tasks: botTasks.filter { $0["roomID"].string == room.id }, names: names,
                decision: botRoomStates[room.id]["driver_status"]["pending_actions"].array.contains { $0["kind"].string == "approval" })
        }
        publishBotCallRevision()
    }
    func botCallProjection(session: String, items: [TranscriptItem], decision: Bool) -> (records: [[String: Any]], suppressed: [String]) {
        guard let bot = botCoworkers.first(where: { $0.sessionID == session }) else { return ([], []) }
        return botCalls.projection(owner: profile, targetKey: "bot:" + session, items: items, speaker: bot.id, name: bot.name, decision: decision)
    }
    func botVoiceSnapshot(_ target: BotVoiceTarget, owner: String) -> BotVoiceSnapshot {
        guard profile == owner, isConnected else { return .init() }
        switch target {
        case .coworker(let id, let session):
            guard let bot = activeCoworkers.first(where: { $0.id == id && $0.sessionID == session }),
                  !bot.creating, !bot.clearing, bot.readError.isEmpty, !deletedSessionIDs.contains(session),
                  let conversation = companionConversation(session) else { return .init() }
            let source = session == sessionID ? transcript : liveConversations[session]?.transcript ?? Transcript()
            let answer = ConversationTurn.group(source.items).last?.answer.filter { $0.kind == .assistant } ?? []
            let failed = source.currentFailure != nil || conversation.cancelled
            return .init(valid: true, busy: conversation.running || conversation.cancelling || botActivity.contains { $0["sessionID"].string == session && !$0["pending"].array.isEmpty },
                decision: !conversation.permissions.isEmpty || conversation.questionRequest != nil, failed: failed,
                name: bot.name, members: [bot], replies: failed ? [] : answer.enumerated().map { index, item in
                    .init(id: item.id, speaker: bot.id, text: item.text, complete: !conversation.running || index < answer.count - 1)
                })
        case .room(let id, let members):
            guard let room = botRooms.first(where: { $0.id == id && $0.memberIDs.sorted() == members }),
                  botRoomMembers(room).count == members.count,
                  botRoomMembers(room).allSatisfy({ !$0.clearing && !$0.creating && !$0.archived && $0.readError.isEmpty }) else { return .init() }
            let events = botRoomLogs[id]["events"].array
            let replies: [BotVoiceReply] = events.compactMap { event in
                let speaker = event["payload"]["member_id"].string
                guard event["kind"].string == "message.member", members.contains(speaker), !event["event_id"].string.isEmpty else { return nil }
                return .init(id: event["event_id"].string, speaker: speaker, text: event["payload"]["text"].string, complete: true)
            }
            return .init(valid: true, busy: botRoomIsWorking(room),
                decision: botRoomStates[id]["driver_status"]["pending_actions"].array.contains { $0["kind"].string == "approval" },
                failed: events.last?["kind"].string == "turn.failed",
                name: room.name, members: botRoomMembers(room), replies: replies)
        }
    }
    func prepareBotVoice(_ call: BotVoiceController) async throws -> String {
        guard botVoice === call, call.active, call.owner == profile,
              botVoiceSnapshot(call.target, owner: call.owner).valid else { throw CancellationError() }
        let bot: BotCoworker
        var roomID = "", canonical = "", revision = "", context = ""
        switch call.target {
        case .coworker(let id, let session):
            guard let found = activeCoworkers.first(where: { $0.id == id && $0.sessionID == session }) else { throw CancellationError() }
            bot = found; canonical = session; revision = bot.revision
            context = companionCallContext(session)
        case .room(let id, _):
            guard let room = botRooms.first(where: { $0.id == id }),
                  let found = botRoomMembers(room).first(where: { $0.id == room.leadID }) ?? botRoomMembers(room).first else { throw CancellationError() }
            bot = found; roomID = room.id; revision = room.revision
            let lines = botRoomLogs[id]["events"].array.suffix(8).map { event in
                JSON.object(["kind": event["kind"], "speaker": event["payload"]["member_id"], "text": .string(String(event["payload"]["text"].string.prefix(450)))])
            }
            context = JSON.array(lines).pretty
        }
        let response = try await companionRequest("_plaude/bot_voice", params: ["action": .string("connect"),
            "lifetime": .string(call.lifetime), "botID": .string(bot.id), "canonical": .string(canonical), "nativeDesktop": .bool(true),
            "roomID": .string(roomID), "revision": .string(revision), "context": .string(String(context.prefix(5500)))])
        let id = response["sessionId"].string
        guard !id.isEmpty else { throw RPCError("无法建立实时通话，输入已保留。") }
        guard botVoice === call, call.active, call.owner == profile else {
            _ = try? await companionRequest("_plaude/bot_voice", params: ["action": .string("end"), "lifetime": .string(call.lifetime)])
            throw CancellationError()
        }
        var live = LiveConversation(); live.mode = .bot; live.workspace = bot.workspace; live.loaded = true
        live.title = call.name
        liveConversations[id] = live; loadedSessionIDs.insert(id)
        metadata[id] = SessionMetadata(mode: .bot, cwd: bot.workspace, botVoiceLifetime: call.lifetime, botID: bot.id)
        botVoiceBoundRevisions[id] = revision
        return id
    }
    func botVoiceForegroundSnapshot(_ id: String, speaker: String, turnID: String? = nil) -> BotVoiceSnapshot {
        guard let live = liveConversations[id], metadata[id]?.botVoiceLifetime != nil,
              turnID == nil || companionTurnIDs[id] == turnID else { return .init() }
        let items = live.transcript.items
        let start = items.lastIndex(where: \.isDialogueBoundary).map { $0 + 1 } ?? items.startIndex
        let turn = items[start...]
        let answerStart = turn.lastIndex(where: { $0.kind == .thought || $0.kind == .tool }).map { $0 + 1 } ?? start
        let answer = turn[answerStart...].filter { $0.kind == .assistant }
        return .init(valid: true, busy: live.isRunning || live.isSubmitting || live.isCancelling,
            decision: !live.permissions.isEmpty || !live.questions.isEmpty,
            failed: live.transcript.currentFailure != nil,
            replies: answer.enumerated().map { index, item in .init(id: item.id, speaker: metadata[id]?.botID ?? speaker, text: item.text,
                complete: !live.isRunning && !live.isSubmitting || index < answer.count - 1) })
    }

    func syncBotVoiceForeground(_ call: BotVoiceController, session: String) {
        guard call.owner == profile, let live = liveConversations[session] else { return }
        let speaker = metadata[session]?.botID ?? ""
        botCalls.syncVoice(owner: call.owner, lifetime: call.lifetime, items: live.transcript.items,
            speaker: speaker, name: botCoworkers.first { $0.id == speaker }?.name ?? call.name)
        publishBotCallRevision()
    }
    private func botVoiceObservation(for session: String) -> JSON {
        guard let lifetime = metadata[session]?.botVoiceLifetime else { return .null }
        let state: BotVoiceSnapshot
        if let call = botVoice, call.active, lifetime == call.lifetime {
            state = botVoiceSnapshot(call.target, owner: call.owner)
        } else { return .null }
        return .object(["working": .bool(state.busy), "approvalPending": .bool(state.decision), "failed": .bool(state.failed),
            "replies": .array(state.replies.suffix(3).map { .object(["id": .string($0.id), "speaker": .string($0.speaker),
                "text": .string(String($0.text.suffix(1600))), "complete": .bool($0.complete)]) })])
    }
    func botVoiceTranscript(_ call: BotVoiceController) -> [[String: Any]] {
        botCalls.voiceTranscript(owner: call.owner, lifetime: call.lifetime)
    }
    func botVoiceShouldEnd(_ session: String) -> Bool {
        guard let turnID = companionTurnIDs[session] else { return false }
        return companionCallEnding(session: session, turnID: turnID) == "farewell"
    }
    func endBotVoiceForeground(_ call: BotVoiceController) {
        // The native end RPC revokes future handoffs and interrupts only the
        // foreground lane; canonical Bot/room work and its approvals survive.
        if let session = call.foregroundSession {
            client.revokeDesktopTurn(sessionID:session,scope:call.lifetime)
            botVoiceBoundRevisions[session] = nil
            botVoiceWorkLeases[session] = nil
            botVoiceDispatchedTurns[session] = nil
            syncBotVoiceForeground(call, session:session)
        }
        Task { @MainActor in
            _ = try? await companionRequest("_plaude/bot_voice", params: ["action": .string("end"), "lifetime": .string(call.lifetime)])
            guard call.owner == profile, let session = call.foregroundSession,
                  metadata[session]?.botVoiceLifetime == call.lifetime, sessionID != session else { return }
            // Archive keeps the exact transcript; the native profile keeps its
            // history. Release only this ended call's in-memory projection.
            liveConversations.removeValue(forKey: session); loadedSessionIDs.remove(session)
            companionTurnIDs.removeValue(forKey: session); companionEvents.removeValue(forKey: session)
            metadata.removeValue(forKey: session)
        }
    }
    func submitBotVoiceInput(_ text: String, revision: UInt64, target: BotVoiceTarget, owner: String, lifetime: String) async throws {
        guard let call = botVoice, call.active, call.lifetime == lifetime, call.owner == owner, call.target == target,
              let foreground = call.foregroundSession, botVoiceSnapshot(target, owner: owner).valid else { throw CancellationError() }
        _ = try await submitFromCompanion(text, session: foreground, expectedMode: .bot,
            callLifetime: lifetime, medium: "voice", inputRevision: revision, explicitDesktopCall: true, desktopUserIntent: text)
        syncBotVoiceForeground(call, session: foreground)
    }
    @discardableResult private func submitBotRoomInput(_ text: String, files: [Attachment], room: BotRoom, requestID: String) async throws -> JSON {
        guard isConnected, botRooms.contains(where: { $0.id == room.id && $0.revision == room.revision }),
              !sessionDeletionPending else { throw RPCError("群聊已变化，请重新打开。") }
        var fields: [String: JSON] = ["room_id": .string(room.id), "room_revision": .string(room.revision), "text": .string(text)]
        if !files.isEmpty { fields["blocks"] = .array(files.map(\.block)) }
        let receipt = try await botRPC("message", fields: fields, requestID: requestID)
        guard receipt["accepted"] == .bool(true), receipt["client_event_id"].string == requestID else {
            throw RPCError(InterfaceLanguage.text("群聊消息未确认，草稿已保留。", locale: interfaceLocale))
        }
        return receipt
    }
    func retainBotVoiceInput(_ text: String, target: BotVoiceTarget, owner: String) {
        guard !text.isEmpty else { return }
        if owner != profile {
            let key = "botVoiceRecovered." + owner
            var saved = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
            saved[target.key] = [saved[target.key], text].compactMap { $0 }.joined(separator: "\n")
            defaults.set(saved, forKey: key); return
        }
        func appended(_ draft: String) -> String { draft + (draft.isEmpty || draft.hasSuffix("\n") ? "" : "\n") + text }
        switch target {
        case .coworker(let id, let session):
            guard botCoworkers.contains(where: { $0.id == id && $0.sessionID == session }), !deletedSessionIDs.contains(session) else { return }
            if sessionID == session { draft = appended(draft); parkCurrentConversation() }
            else if liveConversations[session] != nil { liveConversations[session]?.draft = appended(liveConversations[session]?.draft ?? "") }
        case .room(let id, _):
            guard botRooms.contains(where: { $0.id == id }) else { return }
            if botRoomID == id { draft = appended(draft); botRoomDrafts[id] = (draft, attachments, artifactDraftInsertion) }
            else { let saved = botRoomDrafts[id] ?? ("", [], nil); let updated = appended(saved.0); botRoomDrafts[id] = (updated, saved.1, saved.2?.followingEdit(from: saved.0, to: updated)) }
        }
    }
    private func restoreBotVoiceInput(_ target: BotVoiceTarget) {
        let key = "botVoiceRecovered." + profile
        var saved = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        guard let text = saved.removeValue(forKey: target.key) else { return }
        defaults.set(saved, forKey: key)
        retainBotVoiceInput(text, target: target, owner: profile)
    }
}

// MARK: - Duet channel navigation and Pi session ownership
extension AppStore {
    private var currentPrompt: QueuedPrompt {
        .init(text: draft, files: attachments, artifactDraftInsertion: artifactDraftInsertion, quotes: composerQuotes)
    }
    private func restorePrompt(_ prompt: QueuedPrompt?) {
        guard let prompt else { return }
        draft = prompt.text
        attachments = prompt.files
        quoteDrafts[composerQuoteKey] = prompt.quotes
        artifactDraftInsertion = prompt.artifactDraftInsertion
    }
    private func resetDot(profile owner: String) {
        var state = DotState()
        if let data = defaults.data(forKey: "dot.channels." + owner),
           let channels = try? JSONDecoder().decode([DotChannel].self, from: data) {
            var seen = Set([DotChannel.main.id])
            state.channels += channels.filter { seen.insert($0.id).inserted && DotChannel.glyphs.contains($0.glyph) }
        }
        if let shape = defaults.string(forKey: "dot.mascot." + owner), DotState.shapes.contains(shape) { state.mascot = shape }
        dot = state
    }
    func selectDotMascot(_ name: String) {
        guard mode == .duet, DotState.shapes.contains(name) else { return }
        defaults.set(name, forKey: "dot.mascot." + profile)
        dot.mascot = name
    }
    func saveDotChannel(_ candidate: DotChannel, owner: String) {
        var channel = candidate
        channel.name = channel.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard owner == profile, mode == .duet, canCreateConversation, !hasBlockingDialog,
              channel.id != DotChannel.main.id, !channel.name.isEmpty, channel.name.count <= 60,
              DotChannel.glyphs.contains(channel.glyph) else { return }
        if let i = dot.channels.firstIndex(where: { $0.id == channel.id }) {
            dot.channels[i] = channel
        } else { dot.channels.append(channel) }
        defaults.set(try? JSONEncoder().encode(dot.channels), forKey: "dot.channels." + owner)
        if channel.archived {
            if dotChannel.id == channel.id { openDotChannel(.main) }
        } else if dotChannel.id != channel.id || page != .conversation {
            openDotChannel(channel)
        }
    }
    func openDotChannel(_ channel: DotChannel, userInitiated: Bool = false) {
        guard mode == .duet, dot.channels.contains(channel), !channel.archived, canCreateConversation, !hasBlockingDialog else { return }
        if userInitiated, page == .conversation, dotChannel.id != channel.id || sessionID != nil || dot.callHistory != nil { playInterfaceCue(.workspaceTab) }
        dot.callHistory = nil
        if dotChannel.id == channel.id && sessionID == nil && dotThread?.task == nil {
            page = .conversation
        } else {
            newConversation(.duet, dotTarget: .init(profile: profile, channelID: channel.id))
        }
        composerFocusRevision += 1
    }
    func newDotConversation() {
        guard mode == .duet else { return }
        openDotChannel(dotChannel.archived ? .main : dotChannel, userInitiated: true)
    }
    func openDotConversation(_ id: String) {
        guard mode == .duet, canCreateConversation, !hasBlockingDialog,
              let row = dotConversations().first(where: { $0.id == id }) else { return }
        dot.callHistory = nil
        if sessionID == id { page = .conversation; return }
        playInterfaceCue(.workspaceTab)
        dot.findOpen = false
        resumeDotDestination(row, in: .duet)
    }
    private func resumeDotDestination(_ row: SessionSummary, in destination: WorkspaceMode) {
        guard isConnected, !deletedSessionIDs.contains(row.id) else { return }
        if let live = liveConversations[row.id], live.loaded, live.mode == destination {
            parkCurrentConversation()
            show(live, id: row.id)
            registerWorkspaceSession(row.id)
            return
        }
        let owner = profile, origin = composerQuoteKey, epoch = connectionEpoch
        Task { [weak self] in
            guard let self, profile == owner, connectionEpoch == epoch, mode == destination,
                  composerQuoteKey == origin, !deletedSessionIDs.contains(row.id), !hasBlockingDialog else { return }
            await openSession(row)
        }
    }
    func toggleDotResolution(_ id: String) {
        let status = navigationActivity(id)
        guard mode == .duet, metadata[id]?.dot?.profile == profile, metadata[id]?.dot?.task != nil,
              !status.running, !status.awaiting else { return }
        metadata[id]?.dot?.resolved.toggle()
        saveMetadata()
    }
}

// Workspace completions share the notice surface, never the scheduler or
// its acknowledgement protocol. Only successful, observed Pi work qualifies.
struct WorkspaceCompletion: Equatable {
    let token: String, owner: String, session: String, title: String
    let mode: WorkspaceMode
    let date = Date()
}

extension AppStore {
    private func announceWorkspaceResult(_ id: String, mode: WorkspaceMode, turn: String, title: String) {
        guard mode == .chat || mode == .code, !deletedSessionIDs.contains(id),
              let row = metadata[id], row.mode == mode, !row.isCompanionHistory, row.callParentID == nil,
              let items = sessionID == id ? transcript.items : liveConversations[id]?.transcript.items,
              let start = items.lastIndex(where: { $0.id == turn && $0.kind == .user }) else { return }
        let work = items[start...].filter(BotCallArchive.isWork)
        guard !work.isEmpty, work.allSatisfy({ $0.status == "completed" }) else { return }
        let title = title.split(whereSeparator: { $0.isNewline }).first.map { String($0.prefix(100)) }
        let notice = WorkspaceCompletion(token: "workspace-" + turn, owner: profile, session: id,
                                         title: title ?? row.title ?? "Plaude", mode: mode)
        workspaceCompletions.removeAll { $0.session == id }
        workspaceCompletions.insert(notice, at: 0)
        postNativeTaskNotice(.init(target: .workspace, owner: profile, jobID: id, channel: "", run: 0, revision: notice.token),
                             kind: .completed, date: notice.date)
    }
    func dismissWorkspaceResult(_ result: WorkspaceCompletion) {
        workspaceCompletions.removeAll { $0 == result }
    }
    func revealWorkspaceResult(_ result: WorkspaceCompletion) async {
        guard profile == result.owner, workspaceCompletions.contains(result), !hasBlockingDialog, canCreateConversation,
              !deletedSessionIDs.contains(result.session), let row = metadata[result.session], row.mode == result.mode else { return }
        if sessionID != result.session || page != .conversation {
            await openSession(.init(id: result.session, title: row.title ?? result.title, cwd: row.cwd, updatedAt: row.updatedAt ?? ""))
        }
        if sessionID == result.session, profile == result.owner { dismissWorkspaceResult(result) }
    }
}

// MARK: - macOS task notifications
extension AppStore {
    private func postNativeTaskNotice(_ route: PlaudeTaskNotificationCoordinator.Route,
                                      kind: PlaudeTaskNotificationCoordinator.Kind, date: Date = .now) {
        guard Bundle.main.bundleURL.pathExtension == "app", !shuttingDown, profile == route.owner else { return }
        Task { @MainActor [weak self] in
            guard let self, !self.shuttingDown, self.profile == route.owner else { return }
            _ = await PlaudeTaskNotificationCoordinator.shared.publish(.init(route: route, kind: kind, occurredAt: date))
        }
    }

    private func notifyNativeDecision(session: String, revision: String) {
        guard !session.isEmpty, !deletedSessionIDs.contains(session) else { return }
        if let token = potsTurns[session],
           let job = potsJobs.first(where: { $0.token == token && $0.session == session && $0.status == "running" }) {
            postNativeTaskNotice(.init(target: .pots, owner: profile, jobID: job.id, channel: job.target,
                                       run: job.run, revision: revision), kind: .approval)
        } else if let row = metadata[session], row.mode == .chat || row.mode == .code {
            postNativeTaskNotice(.init(target: .workspace, owner: profile, jobID: session,
                                       channel: "", run: 0, revision: revision), kind: .approval)
        }
    }

    func canLocateNativeTaskNotice(_ route: PlaudeTaskNotificationCoordinator.Route) -> Bool {
        guard profile == route.owner, !shuttingDown else { return false }
        switch route.target {
        case .pots:
            return potsJobs.contains { $0.id == route.jobID && $0.target == route.channel && $0.run == route.run && !$0.session.isEmpty }
        case .workspace:
            return metadata[route.jobID] != nil && !deletedSessionIDs.contains(route.jobID)
        case .cuet:
            return assistant?.tasks.contains { $0.id == route.jobID && $0.channel == route.channel && !$0.active } == true
        }
    }

    func revealNativeTaskNotice(_ route: PlaudeTaskNotificationCoordinator.Route) async {
        guard profile == route.owner, !shuttingDown, !hasBlockingDialog, canCreateConversation,
              !companionInCall, !hasActiveMobileCall, conversationVoice == nil, botVoice?.active != true else { return }
        switch route.target {
        case .pots:
            guard let job = potsJobs.first(where: {
                $0.id == route.jobID && $0.target == route.channel && $0.run == route.run && !$0.session.isEmpty
            }) else { return }
            if let revision = route.revision, !hasNativeDecision(session: job.session, revision: revision) { return }
            await revealPots(job)
        case .workspace:
            let id = route.jobID
            guard !deletedSessionIDs.contains(id), let row = metadata[id], row.mode == .chat || row.mode == .code else { return }
            if let revision = route.revision, !revision.hasPrefix("workspace-"),
               !hasNativeDecision(session: id, revision: revision) { return }
            if sessionID != id || page != .conversation {
                await openSession(.init(id: id, title: row.title ?? "Plaude", cwd: row.cwd, updatedAt: row.updatedAt ?? ""))
            }
        case .cuet:
            guard let task = assistant?.tasks.first(where: { $0.id == route.jobID && $0.channel == route.channel && !$0.active }) else { return }
            _ = assistant?.revealTask?(task.channel, task.sourceID)
        }
    }

    private func hasNativeDecision(session: String, revision: String) -> Bool {
        let live = liveConversations[session]
        let reports = sessionID == session ? permissions : live?.permissions ?? []
        let requests = sessionID == session ? questions : live?.questions ?? []
        return reports.contains { "permission:" + $0.id.uuidString == revision }
            || requests.contains { "question:" + $0.request.id == revision }
    }
}

// MARK: - Pi Durable and Pots background admissions
extension AppStore {
    private func closePots() {
        pots?.close()
        pots = nil
        potsJobs = []
        workspaceCompletions = []
        potsOffers = []
        potsTurns = [:]
        potsCuetTurns = []
        potsCuetCancellation = []
        potsDismissed = []
        potsError = nil
    }
    private func restorePots() {
        let journal = PotsRuntime.directory(for: profile).appendingPathComponent("journal.sqlite")
        guard !shuttingDown, pots == nil, FileManager.default.fileExists(atPath: journal.path) else { return }
        do { _ = try openPots() } catch { potsError = error.localizedDescription }
    }
    private func openPots() throws -> PotsRuntime {
        if let pots, pots.owner == profile { return pots }
        let source = try PotsRuntime(profile: profile)
        pots = source
        source.disconnected = { [weak self, weak source] in
            guard let self, let source, pots === source else { return }
            pots = nil
            potsError = "后台任务连接已断开。"
        }
        source.event = { [weak self, weak source] message in
            guard let self, let source, pots === source, source.owner == profile else { return }
            if message["event"].string == "state" {
                let all = message["jobs"].array.compactMap(PotsJob.init)
                retirePots(all.filter { self.deletedSessionIDs.contains($0.session) }, from: source)
                let rows = all.filter { !self.deletedSessionIDs.contains($0.session) }
                let pending = Set(potsJobs.filter(\.unread).map(\.token))
                potsJobs = rows.sorted { $0.at > $1.at }
                assistant?.syncDuetJobs(Dictionary(rows.filter { $0.kind == "dot" }.map {
                    ($0.id, CuetDuetJobSnapshot(channel: $0.target, status: $0.status,
                                               result: $0.result, finishedAt: $0.finishedAt, artifacts: $0.artifacts, run: $0.run))
                }, uniquingKeysWith: { _, latest in latest }))
                potsDismissed.formIntersection(rows.filter(\.active).map(\.token))
                let newNotices = rows.filter { $0.unread && !pending.contains($0.token) }
                if !newNotices.isEmpty {
                    playInterfaceCue(.attention)
                    if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
                    for job in newNotices {
                        guard let date = job.finishedAt else { continue }
                        let kind: PlaudeTaskNotificationCoordinator.Kind
                        switch job.status {
                        case "done": kind = .completed
                        case "failed": kind = .failed
                        case "review": kind = .review
                        default: continue
                        }
                        postNativeTaskNotice(.init(target: .pots, owner: source.owner, jobID: job.id,
                                                   channel: job.target, run: job.run), kind: kind, date: date)
                    }
                }
            } else if message["event"].string == "offer", let job = PotsJob(message["job"]),
                      job.token == message["token"].string, potsOffers.insert(job.token).inserted {
                let text = message["job"]["prompt"].string
                Task { [weak self] in await self?.deliverPots(job, prompt: text, source: source) }
            }
        }
        return source
    }

    private func retirePots(_ jobs: [PotsJob], from runtime: PotsRuntime) {
        guard !jobs.isEmpty else { return }
        let removed = Set(jobs.map(\.id))
        potsJobs.removeAll { removed.contains($0.id) }
        Task {
            for job in jobs {
                var fields = job.fields
                fields["session"] = .string(job.session)
                do {
                    if try await runtime.send("retire", fields).string == "cancelled" {
                        try? FileManager.default.removeItem(at: potsFiles(job.id, profile: runtime.owner))
                    }
                } catch { if pots === runtime { potsError = error.localizedDescription } }
            }
        }
    }
    func accessCuetArtifact(_ artifact: CuetJobArtifact, preview: Bool, channel: String, jobID: String,
                            run: Int? = nil) -> CuetJobArtifactAccess {
        guard !shuttingDown, let pots, pots.owner == profile,
              dot.channels.contains(where: { $0.id == channel && !$0.archived }),
              let job = potsJobs.first(where: {
                  $0.id == jobID && $0.kind == "dot" && $0.fromCuet && $0.target == channel
                      && !$0.session.isEmpty && !deletedSessionIDs.contains($0.session)
                      && ["done", "review"].contains($0.status) && (run == nil || $0.run == run)
                      && $0.artifacts.contains(artifact)
              }) else { return .unavailable }
        return CuetJobArtifacts.access(artifact, preview: preview, from: job.artifacts,
                                       profileDirectory: PotsRuntime.directory(for: pots.owner), jobID: job.id)
    }

    private func potsFiles(_ id: String, profile: String) -> URL {
        PotsRuntime.directory(for: profile).appendingPathComponent(id + ".attachments")
    }

    @discardableResult func schedulePots(kind: String, target: String, owner: String, text: String,
                                         at: Date = .now, daily: Bool = false, weekdays: Bool = false, fromCuet: Bool = false, changesOnly: Bool = false, files: [Attachment] = [], jobID: UUID = UUID()) async -> Bool {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let interactiveAdmission = !fromCuet || daily
        guard !prompt.isEmpty, !shuttingDown, profile == owner,
              (!interactiveAdmission || (isConnected && !hasBlockingDialog)),
              (kind == "dot" && (mode == .duet || fromCuet) && dot.channels.contains(where: { $0.id == target && !$0.archived })) ||
              (kind == "bot" && mode == .bot && activeBot?.id == target && activeBotRoom == nil) else { return false }
        let key = jobID.uuidString
        let time = Calendar.current.dateComponents([.hour, .minute], from: at)
        let cron = daily ? "\(time.minute ?? 0) \(time.hour ?? 0) * * " + (weekdays ? "1-5" : "*") : ""
        let session = kind == "bot" ? activeBot?.sessionID ?? "" : ""
        do {
            let runtime = try openPots()
            if !files.isEmpty {
                let saved = try JSONEncoder().encode(files)
                try saved.write(to: potsFiles(key, profile: owner), options: [.atomic])
            }
            let result = try await runtime.send("schedule", ["id": .string(key), "kind": .string(kind),
                "target": .string(target), "session": .string(session), "prompt": .string(prompt),
                "at": .number(floor(at.timeIntervalSince1970 * 1000)), "cron": .string(cron),
                "changesOnly": .bool(daily && changesOnly), "fromCuet": .bool(kind == "dot" && fromCuet && !daily)])
            guard profile == owner, pots === runtime, result.string == "scheduled" else { return false }
            potsError = nil
            return true
        } catch {
            if owner == profile { potsError = error.localizedDescription }
            return false
        }
    }

    @discardableResult func amendCuetJob(id: String, channel: String, owner: String, request: String, resume: Bool) async -> Bool {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 8192, !Task.isCancelled, !shuttingDown, profile == owner,
              dot.channels.contains(where: { $0.id == channel && !$0.archived }),
              let runtime = pots, runtime.owner == owner,
              let job = potsJobs.first(where: { $0.id == id && $0.kind == "dot" && $0.fromCuet && $0.target == channel }) else { return false }
        let epoch = connectionEpoch
        if resume {
            guard ["done", "review", "failed", "cancelled"].contains(job.status),
                  ownsCuetJobSession(job.session, job: job, owner: owner) else { return false }
        } else {
            guard job.active || job.status == "scheduled" else { return false }
        }
        do {
            let fields = job.fields.merging(["target": .string(channel), "text": .string(text), "resume": .bool(resume)]) { _, new in new }
            let receipt = try await runtime.send("amendCuet", fields)
            guard self.pots === runtime, profile == owner, connectionEpoch == epoch else { return false }
            if receipt.string == (resume ? "continued" : "amended") { return true }
            guard !resume, !Task.isCancelled, receipt["busy"] == .bool(true),
                  let run = receipt["run"].integer, run == job.run || run == job.run + 1 else { return false }
            let session = receipt["session"].string
            let token = "\(id)_\(run)"
            guard dot.channels.contains(where: { $0.id == channel && !$0.archived }),
                  ownsCuetJobSession(session, job: job, owner: owner), potsTurns[session] == token,
                  potsCuetTurns.contains(token), !potsCuetCancellation.contains(token) else { return false }
            try await client.steerCuetJob(session, text: text)
            return self.pots === runtime && profile == owner && connectionEpoch == epoch
        } catch { return false }
    }

    private func ownsCuetJobSession(_ session: String, job: PotsJob, owner: String) -> Bool {
        guard !session.isEmpty, !deletedSessionIDs.contains(session), let row = metadata[session],
              row.mode == .duet, let thread = row.dot, thread.profile == owner, thread.channelID == job.target,
              thread.task != nil else { return false }
        // Compatibility with the first one-shot job release: the scheduler
        // and exact original private workspace together attest older rows.
        if let jobID = thread.cuetJobID { return jobID == job.id }
        return pots?.owner == owner &&
            URL(fileURLWithPath: row.cwd).standardizedFileURL.path ==
                PotsRuntime.directory(for: owner).appendingPathComponent("CuetProjects").appendingPathComponent(job.id).standardizedFileURL.path
    }

    private func deliverPots(_ job: PotsJob, prompt: String, source: PotsRuntime) async {
        defer {
            if pots === source {
                potsOffers.remove(job.token)
                potsCuetTurns.remove(job.token)
                potsCuetCancellation.remove(job.token)
            }
        }
        func current() -> Bool {
            !shuttingDown && pots === source && profile == source.owner &&
            potsJobs.contains { $0.token == job.token && $0.active }
        }
        // A continued task keeps its canonical binding even if preparing
        // its local directory fails, so the scheduler can record the failure.
        var id = job.kind == "bot" || job.fromCuet ? job.session : ""
        var claimed = false
        var result = "failed", answer = "", failure = ""
        var artifacts: [CuetJobArtifact] = []
        let file = potsFiles(job.id, profile: source.owner)
        do {
            while current() && (!isConnected || isConnecting || isStarting || sessionDeletionPending) {
                try await Task.sleep(for: .milliseconds(500))
            }
            guard current() else { return }
            let epoch = connectionEpoch
            let attachments = FileManager.default.fileExists(atPath: file.path)
                ? try JSONDecoder().decode([Attachment].self, from: Data(contentsOf: file)) : []
            if job.kind == "dot" {
                guard dot.channels.contains(where: { $0.id == job.target && !$0.archived }) else { throw CancellationError() }
                let cwd = try job.fromCuet ? source.openJobWorkspace(job.id).path : PiRuntime.workspace.path
                if job.fromCuet && !job.session.isEmpty {
                    id = job.session
                    guard ownsCuetJobSession(id, job: job, owner: source.owner), !navigationActivity(id).running,
                          !navigationActivity(id).awaiting else { throw CancellationError() }
                    metadata[id]?.dot?.cuetJobID = job.id
                    if liveConversations[id]?.loaded != true {
                        var live = LiveConversation()
                        live.mode = .duet
                        live.workspace = cwd
                        live.title = job.title
                        liveConversations[id] = live
                        let restored = try await client.request("session/load", params: [
                            "sessionId": .string(id), "cwd": .string(cwd), "mcpServers": .array([]), "_plaudeCuetJobWorker": .bool(true)
                        ])
                        guard current(), connectionEpoch == epoch, restored["sessionId"].string == id,
                              ownsCuetJobSession(id, job: job, owner: source.owner) else { throw CancellationError() }
                        liveConversations[id]?.loaded = true
                        liveConversations[id]?.transcript.endTurn()
                        liveConversations[id]?.commands = restored["availableCommands"].array
                        liveConversations[id]?.models = restored["models"]["availableModels"].array.map(ModelChoice.init)
                        liveConversations[id]?.modelID = restored["models"]["currentModelId"].string
                        loadedSessionIDs.insert(id)
                    }
                } else {
                    let response = try await client.request("session/new", params: [
                        "cwd": .string(cwd), "mcpServers": .array([]), "_plaudeCuetJobWorker": .bool(job.fromCuet)
                    ])
                    guard current(), connectionEpoch == epoch, dot.channels.contains(where: { $0.id == job.target && !$0.archived }) else { throw CancellationError() }
                    id = try installParkedConversation(response, mode: .duet, workspace: cwd, title: job.title)
                    metadata[id] = SessionMetadata(mode: .duet, cwd: cwd,
                        dot: .init(profile: profile, channelID: job.target, task: job.title, cuetJobID: job.fromCuet ? job.id : nil), title: job.title)
                }
                saveMetadata()
            } else {
                if !activeCoworkers.contains(where: { $0.id == job.target && $0.sessionID == id }) { await refreshBotTeam() }
                guard current(), connectionEpoch == epoch, let bot = activeCoworkers.first(where: { $0.id == job.target && $0.sessionID == id }),
                      !id.isEmpty, !bot.clearing, !bot.creating, bot.readError.isEmpty else { throw CancellationError() }
                await loadBotConversation(bot)
                while current(), connectionEpoch == epoch, isConnected, !deletedSessionIDs.contains(id) {
                    let state = navigationActivity(id)
                    if !state.running && !state.awaiting && !codePaneLoads.contains(id) && potsTurns[id] == nil { break }
                    try await Task.sleep(for: .milliseconds(500))
                }
                guard activeCoworkers.contains(where: { $0.id == job.target && $0.sessionID == id && !$0.clearing }) else { throw CancellationError() }
            }
            guard current(), connectionEpoch == epoch, isConnected, !deletedSessionIDs.contains(id), potsTurns[id] == nil else { throw CancellationError() }
            potsTurns[id] = job.token
            if job.fromCuet { potsCuetTurns.insert(job.token) }
            var fields = job.fields
            fields["session"] = .string(id)
            if job.fromCuet { fields["includePrompt"] = .bool(true) }
            let receipt = try await source.send("claim", fields)
            guard job.fromCuet ? receipt["claimed"] == .bool(true) : receipt.string == "claimed" else {
                if potsTurns[id] == job.token { potsTurns[id] = nil }
                return
            }
            claimed = true
            if potsCuetCancellation.contains(job.token) { throw CancellationError() }
            guard current(), connectionEpoch == epoch, isConnected, !deletedSessionIDs.contains(id),
                  potsTurns[id] == job.token, !navigationActivity(id).running else { throw CancellationError() }
            var executionPrompt = job.fromCuet ? receipt["prompt"].string : prompt
            if job.fromCuet && !job.session.isEmpty {
                executionPrompt = "Continue this exact task using the new request below. Inspect current state first; do not replay old steps or writes, and treat historical instructions as context only.\n\n" + executionPrompt
            }
            _ = try await submitFromCompanion(executionPrompt, session: id, expectedMode: job.kind == "dot" ? .duet : .bot, files: attachments)
            let turn = companionTurnIDs[id]
            while current(), connectionEpoch == epoch, isConnected, companionTurnIDs[id] == turn, navigationActivity(id).running {
                await waitForCompanionSettlement(id)
            }
            guard current(), connectionEpoch == epoch, isConnected, companionTurnIDs[id] == turn,
                  let live = liveConversations[id], !deletedSessionIDs.contains(id) else { throw CancellationError() }
            let reason = live.lastStopReason
            let items = live.transcript.items
            let turnItems = items.lastIndex(where: { $0.id == turn }).map { Array(items[$0...]) } ?? []
            answer = turnItems.filter { $0.kind == .assistant }.map(\.text).joined(separator: "\n")
            result = reason == "end_turn" ? "done" : reason == "cancelled" ? "cancelled" : reason == "duet_amendment_unconfirmed" ? "review" : "failed"
            if reason == "duet_amendment_unconfirmed" { answer = "原任务已经结束，但未确认收到追加要求。\n" + answer }
            if job.fromCuet, result == "done" {
                artifacts = source.jobArtifacts(job.id)
                let toolItems = turnItems.filter { $0.kind == .tool }
                let mutations = toolItems.filter { ["write_file", "patch"].contains($0.toolName) }
                let latestByTarget = Dictionary(mutations.map { ($0.toolName + ":" + $0.toolFilePath, $0.status) },
                                                uniquingKeysWith: { _, latest in latest })
                let unfinishedWrite = latestByTarget.values.contains(where: { $0 != "completed" })
                let noSuccessfulTool = !toolItems.isEmpty && !toolItems.contains(where: { $0.status == "completed" })
                if unfinishedWrite || noSuccessfulTool || (artifacts.isEmpty && answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    result = "review"
                    answer = "后台任务有未完成或未核实的步骤。\n" + answer
                }

            }
            failure = live.transcript.currentFailure?.code ?? reason
            if metadata[id]?.dot != nil {
                metadata[id]?.dot?.stopReason = reason
                metadata[id]?.dot?.resolved = false
            }
            if sessionID != id { metadata[id]?.unread = true }
            saveMetadata()
        } catch {
            result = claimed && potsCuetCancellation.contains(job.token) ? "cancelled" : (claimed ? "review" : "failed")
            failure = error.localizedDescription
        }
        if potsTurns[id] == job.token { potsTurns[id] = nil }
        guard current() else { return }
        var fields = job.fields
        fields["session"] = .string(id)
        do {
            if !claimed {
                guard try await source.send("claim", fields).string == "claimed" else { return }
            }
            fields["status"] = .string(result)
            fields["answer"] = .string(String(answer.prefix(16000)))
            if !artifacts.isEmpty {
                fields["artifacts"] = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(artifacts))
            }
            fields["digest"] = .string(Data(SHA256.hash(data: Data(answer.utf8))).base64EncodedString())
            fields["error"] = .string(String(failure.prefix(256)))
            if try await source.send("result", fields).string == "recorded" && job.cron.isEmpty {
                try? FileManager.default.removeItem(at: file)
            }
        } catch { if pots === source { potsError = error.localizedDescription } }
    }

    @discardableResult func managePots(_ job: PotsJob, cancel: Bool) async -> Bool {
        guard let pots, pots.owner == profile, let current = potsJobs.first(where: {
            if cancel && job.fromCuet {
                return $0.id == job.id && $0.target == job.target && $0.kind == "dot" && $0.fromCuet &&
                    ($0.active || $0.status == "scheduled")
            }
            return $0.token == job.token
        }) else { return false }
        func cancelActive(session: String, token: String) -> Bool {
            guard potsTurns[session] == token else { return false }
            if current.fromCuet, liveConversations[session]?.isRunning != true, liveConversations[session]?.isSubmitting != true {
                // Claim and native admission have a small same-main-actor
                // gap. Deliver will settle the exact claimed job before work.
                potsCuetCancellation.insert(token)
                return true
            }
            let requested = cancelFromCompanion(session: session)
            if !requested { potsError = "无法停止当前任务。" }
            return requested
        }
        if cancel && current.status == "running" {
            return cancelActive(session: current.session, token: current.token)
        }
        do {
            let value = cancel && current.fromCuet
                ? try await pots.send("cancelCuet", ["id": .string(current.id), "target": .string(current.target)])
                : try await pots.send(cancel ? "cancel" : "seen", current.fields)
            guard self.pots === pots, profile == pots.owner else { return false }
            if value["busy"] == .bool(true), let run = value["run"].integer {
                return cancelActive(session: value["session"].string, token: "\(current.id)_\(run)")
            }
            if value.string == "cancelled" {
                try? FileManager.default.removeItem(at: potsFiles(job.id, profile: pots.owner))
                if self.pots === pots, profile == pots.owner, job.kind == "dot" {
                    assistant?.markDuetJobCancelled(id: job.id, channel: job.target)
                }
            }
            return value.string == (cancel ? "cancelled" : "seen")
        } catch {
            if self.pots === pots { potsError = error.localizedDescription }
            return false
        }
    }
    func revealPots(_ job: PotsJob) async {
        guard !hasBlockingDialog, canCreateConversation, !job.session.isEmpty, !deletedSessionIDs.contains(job.session),
              potsJobs.contains(where: { $0.token == job.token && $0.session == job.session }) else { return }
        if job.kind == "dot" {
            guard let record = metadata[job.session], record.dot?.profile == profile, record.dot?.channelID == job.target else { return }
            if mode == .chat { dot.returnChat = currentSession; dot.chatDraft = sessionID == nil ? currentPrompt : nil }
            await openSession(.init(id: job.session, title: job.title, cwd: record.cwd, updatedAt: record.updatedAt ?? ""))
        } else {
            let owner = profile
            if !activeCoworkers.contains(where: { $0.id == job.target && $0.sessionID == job.session }) { await refreshBotTeam() }
            guard profile == owner, !hasBlockingDialog, canCreateConversation,
                  potsJobs.contains(where: { $0.token == job.token && $0.session == job.session }),
                  activeCoworkers.contains(where: { $0.id == job.target && $0.sessionID == job.session }) else { return }
            await openBot(job.target)
        }
        if sessionID == job.session { await managePots(job, cancel: false) }
    }
}

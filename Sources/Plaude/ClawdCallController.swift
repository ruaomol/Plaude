import AppKit
import Combine
import AVFAudio
import PiKit

/// Native ports for Eidolon CallTurns: events -> the original TurnTaking ->
/// ordered commands. ACP owns generation/history; macOS owns recognition;
/// the existing Coopanion phoneme bank owns the pet's voice.
@MainActor final class ClawdCallController: ObservableObject {
    enum Phase: Equatable { case idle, dialing, connected, ended }
    enum InputActivity { case idle, receiving, transcribing }
    enum Medium { case text, voice }
    @Published private(set) var medium = Medium.voice
    @Published private(set) var phase: Phase = .idle
    @Published var defaultCharacter: CompanionCallCharacter?
    @Published private(set) var endedByAssistant=false
    @Published private(set) var subtitle = ""
    @Published private(set) var hearing = ""
    @Published private(set) var microphoneMuted = false
    @Published private(set) var speakerMuted = false
    @Published private(set) var replying = false
    @Published private(set) var speaking = false
    @Published private(set) var elapsed = 0
    @Published private(set) var inputActivity=InputActivity.idle
    @Published private(set) var outputLevel:Float=0
    @Published private(set) var displayFrame=ClawdCallPresentation.Frame(content:.signal,messageID:0)
    private(set) var recentLines: [ClawdCallLine] = []
    private var typedRevision: UInt64?
    private var textReplyRevision: UInt64?
    var showingPhoneMessage: Bool { recentLines.last?.id == displayMessageID }
    var awaitingPhoneMessage: Bool { typedRevision == inputRevision && showingPhoneMessage && activity == .thinking }
    var displayContent:ClawdCallPresentation.Content { displayFrame.content }
    var displayMessageID:UInt64 { displayFrame.messageID }
    @Published private(set) var completionAt=Date.distantPast
    @Published private(set) var error: String?
    @Published private(set) var replyFailure: TurnFailure?
    private var currentReplyPrompt=""
    private var failedReplyPrompt: String?
    var typed: String {
        get { store.companionInput.text }
        set { store.companionInput.text = newValue }
    }
    var taskText: String {
        get { store.companionInput.taskText }
        set { store.companionInput.taskText = newValue }
    }
    func canSendTyped(asTask: Bool) -> Bool {
        asTask ? !taskText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : store.companionInput.hasPayload
    }
    private var inputFiles: [UInt64: [Attachment]] = [:]
    private var replyFiles: [Attachment] = []
    private var inputObservations: [UInt64: JSON] = [:]
    private var inputObservationFiles: [UInt64: URL] = [:]
    private var inputDrafts: [UInt64: ClawdCompanionInput] = [:]
    private var replyDraft: ClawdCompanionInput?
    private var replyObservation: JSON = .null
    private var replyObservationFile: URL?
    var controlRevision: UInt64 { inputRevision }
    var captureContext: (() async throws -> ClawdCapturedContext)?
    var startScreenAnnotation: (() -> Void)?
    var cancelScreenAnnotationCapture: (() -> Void)?
    var commitScreenAnnotationInput: (() -> Void)?
    private var currentScreenAnnotation: ClawdScreenAnnotationSession? {
        guard let value = store.companionScreenAnnotation,
              value.profile == store.profile, value.profile == callProfile,
              value.lifetime == callLifetime, value.session == target,
              value.inputOwner == store.companionInputSessionID else { return nil }
        return value
    }
    var screenAnnotationRecording: Bool { currentScreenAnnotation.map { !$0.reviewing } ?? false }
    var screenAnnotationSaving: Bool { currentScreenAnnotation?.saving == true }
    var screenAnnotationReview: Bool { currentScreenAnnotation?.reviewing == true }
    var screenAnnotationIdentity: UUID? { currentScreenAnnotation?.id }
    var annotationEditingID: UUID? { currentScreenAnnotation?.editingID }
    var annotationPages: [ClawdScreenAnnotationPage] { store.companionInput.validScreenAnnotations }
    var selectedAnnotationID: String? {
        guard let id = currentScreenAnnotation?.selectedPageID, annotationPages.contains(where: { $0.id == id }) else { return nil }
        return id
    }
    var annotationNextNumber: Int { annotationPages.count + 1 }
    var annotationText: String {
        get { annotationPages.first(where: { $0.id == selectedAnnotationID })?.text ?? typed }
        set {
            guard screenAnnotationReview else { return }
            if let id = selectedAnnotationID, let index = store.companionInput.screenAnnotations.firstIndex(where: { $0.id == id }) {
                store.companionInput.screenAnnotations[index].text = newValue
            } else { typed = newValue }
        }
    }
    func selectAnnotationPage(_ id: String?) {
        guard var state = currentScreenAnnotation, state.reviewing,
              id == nil || annotationPages.contains(where: { $0.id == id }), state.selectedPageID != id else { return }
        commitScreenAnnotationInput?()
        state.selectedPageID = id; state.editingID = UUID()
        store.companionScreenAnnotation = state
    }
    func removeAnnotationPage(_ id: String) {
        guard var state = currentScreenAnnotation, state.reviewing,
              let index = annotationPages.firstIndex(where: { $0.id == id }) else { return }
        commitScreenAnnotationInput?()
        store.companionInput.files.removeAll { $0.url.path == id }
        store.companionInput.screenAnnotations.removeAll { $0.id == id }
        if store.companionInput.observationFile?.path == id {
            store.companionInput.observation = .null; store.companionInput.observationFile = nil
        }
        if state.selectedPageID == id {
            let remaining = annotationPages
            state.selectedPageID = remaining.isEmpty ? nil : remaining[min(index,remaining.count-1)].id
        }
        state.editingID = UUID(); store.companionScreenAnnotation = state
        onActivity?()
    }
    var annotationFiles: [Attachment] { store.companionInput.files }
    var screenAnnotationError: String? { store.companionInputError }
    private var canUseScreenInput: Bool {
        phase == .connected && callProfile == store.profile && !assistantEnding && !assistantCommitting &&
        !hasPendingDecision && currentQuestionPayload == nil && !screenAnnotationRecording
    }
    private var canReviewScreenInput: Bool { canUseScreenInput && !receivingUtterance && inputActivity == .idle }
    var canAnnotateScreen: Bool {
        canUseScreenInput && store.companionInput.files.count < 8 && startScreenAnnotation != nil
    }
    var hasScreenAnnotationDraft: Bool { !annotationPages.isEmpty || !screenSelectionQuote.isEmpty }
    var canReopenScreenAnnotationDraft: Bool { canReviewScreenInput && hasScreenAnnotationDraft }
    var showsActiveScreenShareControls: Bool {
        screenShare.sharing && screenShare.source != nil && !screenAnnotationRecording && !screenAnnotationReview && screenSelectionTranslation == nil
    }
    var screenSelectionQuote: String { store.companionInput.selection }
    private var selectionTranslationOwner: (id: UUID, profile: String, lifetime: String, inputOwner: String)?
    var screenSelectionTranslation: ClawdTranslation? {
        guard let owner = selectionTranslationOwner, voiceCall, owner.profile == store.profile,
              owner.lifetime == callLifetime, owner.inputOwner == store.companionInputSessionID else { return nil }
        return store.companionTranslations.first { $0.id == owner.id }
    }
    @discardableResult func quoteScreenSelection(_ text: String) -> Bool {
        guard voiceCall, canReviewScreenInput, !text.isEmpty else { return false }
        enterScreenAnnotationReview(selectedPage: nil)
        store.companionInput.selection = text
        return true
    }
    func removeScreenSelectionQuote() {
        guard screenAnnotationReview else { return }
        store.companionInput.selection = ""
    }
    @discardableResult func translateScreenSelection(_ text: String, language: String) -> Bool {
        guard phase == .connected, voiceCall, callProfile == store.profile, !hasPendingDecision,
              let id = store.translateCompanion(text, language: language) else { return false }
        selectionTranslationOwner = (id, store.profile, callLifetime, store.companionInputSessionID)
        objectWillChange.send()
        return true
    }
    func dismissScreenSelectionTranslation() {
        guard let owner = selectionTranslationOwner else { return }
        selectionTranslationOwner = nil
        if store.companionTranslations.last?.id == owner.id, store.companionTranslations.last?.running == true {
            store.companionTranslationRequest.stop()
        }
        objectWillChange.send()
    }
    func reopenScreenAnnotationDraft() {
        guard canReopenScreenAnnotationDraft else { return }
        if !screenAnnotationReview { enterScreenAnnotationReview(selectedPage: annotationPages.last?.id) }
    }
    private func enterScreenAnnotationReview(selectedPage: String?) {
        commitScreenAnnotationInput?()
        if var existing = currentScreenAnnotation, existing.reviewing {
            existing.selectedPageID = selectedPage
            existing.editingID = UUID()
            store.companionScreenAnnotation = existing
        } else {
            store.companionScreenAnnotation = .init(profile: store.profile, lifetime: callLifetime, session: target,
                inputOwner: store.companionInputSessionID, reviewing: true, selectedPageID: selectedPage)
        }
        typingInput = true
        if voiceCall { voice.cancel() }
    }
    var canSendScreenAnnotation: Bool { screenAnnotationReview && !busy && !assistantEnding && store.companionInput.hasPayload }
    func beginScreenAnnotation() {
        beginScreenAnnotation(startCapture: startScreenAnnotation)
    }
    func beginScreenAnnotation(startCapture: (() -> Void)?) {
        guard canAnnotateScreen, let startCapture else { return }
        commitScreenAnnotationInput?()
        store.companionInputError = nil
        let selected = selectedAnnotationID ?? annotationPages.last?.id
        let unfinishedSpeech = receivingUtterance
        store.companionScreenAnnotation = .init(profile:store.profile,lifetime:callLifetime,session:target,
            inputOwner:store.companionInputSessionID,selectedPageID:selected,utteranceActive:unfinishedSpeech,
            partial:unfinishedSpeech ? hearing : "")
        if unfinishedSpeech {
            // Keep the recognizer running for the current sentence. End only
            // its ordinary listening turn so its final text belongs to the page.
            receivingUtterance = false
            send("user_said", [.string("")])
        }
        typingInput = true
        if voiceCall, !microphoneMuted { listen() }
        startCapture(); onActivity?()
    }
    func setScreenAnnotationSaving(_ saving: Bool, captureID: UUID) {
        guard var state = currentScreenAnnotation, state.id == captureID, !state.reviewing, state.saving != saving else { return }
        state.saving = saving
        store.companionScreenAnnotation = state
    }
    func finishScreenAnnotationSpeech() async {
        guard let identity = screenAnnotationIdentity, screenAnnotationRecording else { return }
        if voiceCall { await voice.finish() }
        guard var value = currentScreenAnnotation, value.id == identity else { return }
        if value.utteranceActive { value.confirm(value.partial) }
        store.companionScreenAnnotation = value
        receivingUtterance = false; inputActivity = .idle
    }
    func acceptScreenAnnotation(_ url: URL, metadata: JSON) throws {
        guard var value = currentScreenAnnotation, !value.reviewing, phase == .connected else { throw CancellationError() }
        // Attachment decoding can fail. Keep the original page and narration
        // available for retry until this atomic draft update has succeeded.
        try store.addCompanionAttachments([url])
        store.companionInput.observation = metadata; store.companionInput.observationFile = url
        store.companionInput.screenAnnotations.removeAll { $0.url == url }
        store.companionInput.screenAnnotations.append(.init(url:url,text:value.narration,observation:metadata))
        value.selectedPageID = url.path; value.editingID = UUID()
        value.reviewing = true; value.saving = false; value.utterances = []; value.partial = ""
        store.companionScreenAnnotation = value; store.companionInputError = nil
        if voiceCall { voice.cancel() }
        typingInput = true; onActivity?()
    }
    func sendScreenAnnotation() {
        guard canSendScreenAnnotation else { return }
        commitScreenAnnotationInput?()
        commitScreenAnnotationInput = nil
        store.companionScreenAnnotation = nil; typingInput = false
        sendTyped()
        if voiceCall, !microphoneMuted { listen() }
    }
    func keepScreenAnnotationDraft() {
        guard currentScreenAnnotation != nil else { return }
        commitScreenAnnotationInput?()
        commitScreenAnnotationInput = nil
        store.companionScreenAnnotation = nil; typingInput = false
        if voiceCall, !microphoneMuted { listen() }
        onActivity?()
    }
    func cancelScreenAnnotation(restoreReview:Bool=true) {
        guard var state = currentScreenAnnotation else { return }
        commitScreenAnnotationInput?(); commitScreenAnnotationInput = nil
        cancelScreenAnnotationCapture?()
        if voiceCall { voice.cancel() }
        receivingUtterance = false; inputActivity = .idle
        if !state.reviewing {
            switch displayContent {
            case .recognizing, .recognized: hearing = ""; presentation.reset(); publishDisplay()
            default: break
            }
        }
        if restoreReview, hasScreenAnnotationDraft {
            state.reviewing = true;state.saving = false;state.utterances = [];state.partial = "";state.utteranceActive = false;state.editingID = UUID()
            if !annotationPages.contains(where: { $0.id == state.selectedPageID }) { state.selectedPageID = annotationPages.last?.id }
            store.companionScreenAnnotation = state;typingInput = true
        } else {
            store.companionScreenAnnotation = nil;typingInput = false
            if voiceCall, !microphoneMuted { listen() }
        }
        onActivity?()
    }
    var onDismissVoice: (() -> Void)?
    private var pendingWakeReply: String?
    func wakeReply(_ text:String) {
        if phase == .connected { localCue(text) } else { pendingWakeReply=text }
    }
    private func localCue(_ text:String) {
        guard !text.isEmpty else { return }
        subtitle=text;presentation.beginReply(retainInput:false);presentation.reveal(text,at:ProcessInfo.processInfo.systemUptime);publishDisplay()
        guard character == nil else { return }
        speech.begin(text);speech.reveal(0..<text.utf16.count);speech.flush()
    }
    private func voiceCommand(_ text:String) -> Bool {
        if ClawdVoiceCommands.matches(text,phrases:preferences.companionDismissWords) {
            interrupt();useText();localCue(preferences.companionDismissReply);onDismissVoice?();return true
        }
        if ClawdVoiceCommands.matches(text,phrases:preferences.companionInterjectWords) {
            interrupt();hearing="";presentation.beginInput();publishDisplay();return true
        }
        return false
    }
    private var sendWhenConnected = false
    @Published private(set) var historyLoading = false
    @Published var typingInput=false
    let voice: VoiceInput
    let companionDictation: ClawdCompanionDictation
    private let store: AppStore
    let preferences: InterfacePreferences
    let tasks:ClawdCallTasks
    let music:ClawdCallMusic
    let screenShare:ClawdScreenShare
    private var screenInitiative=ClawdScreenInitiative()
    private var observingScreen=false
    private var screenGeneration=UUID()
    private let policy = EidolonPolicy()
    private let audio: ClawdAudio
    private let speech: ClawdSpeechPlayback
    private let characterSpeech = CompanionCharacterSpeech()
    @Published private(set) var character: CompanionCallCharacter?
    @Published private(set) var characterSpeechUnavailable = false
    private var handoffRevision: UInt64?
    private var characterSpeechEnd = 0.0
    private var characterExpressions: [(start: Double, expression: CompanionExpression)] = []
    private var sentJapanese = Set<Int>()
    private var completedBilingualSegments = Set<Int>()
    private var announcedCaption = false
    private var pendingCharacterAudio: Bool {
        character != nil && (characterSpeech.pending || characterSpeechEnd > ProcessInfo.processInfo.systemUptime)
    }
    private let duplexGraph:ClawdAudioGraph?
    private var policyReady=false
    private var subscriptions = Set<AnyCancellable>()
    private var events: [(name: String, args: [JSON], revision: UInt64, expression: CompanionExpression?)] = []
    private var inputRevision:UInt64=0
    private var replyInputRevision:UInt64=0
    private var timingEvents = Set<String>()
    private func trace(_ event: String, revision: UInt64? = nil) {
        let revision = revision ?? inputRevision
        guard timingEvents.insert("\(revision):\(event)").inserted else { return }
        CallLatencyTrace.shared.record(event, call: callLifetime, revision: revision)
    }
    private var receivingUtterance=false
    private var processing = false
    private var epoch = UUID()
    private var timer: Timer?
    private var lastFrame = 0.0
    private(set) var startedAt: Date?
    private var dialAt = Date.distantPast
    private var target = ClawdConversation.newChatID
    private var ownedTurn = ""
    private var initiativeOutcomeTurn = ""
    private var lastRaw = ""
    private var writer = ClawdTypewriter("")
    private var speechText = ""
    private var voiceAnnounced = false
    private var reportedVoicePlaying = false
    private var toolAcknowledgement = ClawdToolAcknowledgement(language: "zh")
    private var segments=ClawdCallSegments()
    private var inFlight = false
    private var dropping = false
    private var startingTurn = false
    private var queued: [(String,UInt64)] = []
    private var followOn: Task<Void, Never>?
    private var replyCapture: (id: UUID, task: Task<Void, Never>, continuation: CheckedContinuation<ClawdCapturedContext?, Error>)?
    private var finishVoiceAt = Double.infinity
    private var needsProjection = true
    private var needsPermissionProjection=true
    @Published private(set) var pendingPermissions:[ClawdCallPermission]=[]
    @Published private(set) var pendingQuestion: JSON?
    private var microphoneHeldForQuestion = false
    private var currentQuestionPayload: JSON? { session.flatMap { store.companionQuestionPayload($0) } }
    var pendingDecisionID: String? { pendingPermissions.first.map { "permission:" + $0.id.uuidString } ?? pendingQuestion.map { "question:" + $0["requestID"].string } }
    var hasPendingDecision: Bool { pendingDecisionID != nil }
    var decisionLabel: String { pendingPermissions.isEmpty ? "回答问题" : "需要你的确认" }
    var decisionSymbol: String { pendingPermissions.isEmpty ? "Chat" : "Trust" }
    var permissionStore:AppStore { store }
    private func projectPermissions() {
        let owned=Set(tasks.items.filter { $0.belongs(to:target,lifetime:callLifetime) }.map(\.sessionID)+[target])
        let next=active ? store.companionPermissions(sessions:owned):[]
        if next.map(\.id) != pendingPermissions.map(\.id) { pendingPermissions=next }
        let question = active ? currentQuestionPayload : nil
        if question != pendingQuestion { pendingQuestion = question }
        if hasPendingDecision && screenAnnotationRecording { cancelScreenAnnotation(restoreReview:false) }
        if question != nil, voiceCall, !microphoneMuted, !microphoneHeldForQuestion {
            cancelScreenAnnotation(restoreReview:false)
            microphoneHeldForQuestion = true
            let wasReceiving = receivingUtterance
            receivingUtterance = false; inputActivity = .idle; hearing = ""
            voice.cancel()
            if wasReceiving { send("user_said", [.string("")]) }
        } else if question == nil, microphoneHeldForQuestion {
            microphoneHeldForQuestion = false
            if voiceCall, !microphoneMuted, !assistantEnding { listen() }
        }
    }
    private var openingContext = ""
    private var presentation=ClawdCallPresentation()
    private var callWorkspace=""
    private var callLifetime=UUID().uuidString
    private var callProfile=""
    private var lastUserActivity=Date.distantPast
    private var reportTask: (receipt: ClawdBackgroundTask, prompt: String)?
    private var replySettledAt=Date.distantPast
    private var completionQueued=false
    private var taskStates:[String:String]=[:]
    private var topics=ClawdCallTopics()
    @Published private(set) var assistantEnding=false
    @Published private(set) var expression=CompanionExpression.neutral
    @Published private(set) var backgroundWorking=false
    private var expressionMotion=ClawdCallExpression()
    private var expressionCues:[CompanionExpressionCue]=[]
    private var expressionCue=0
    private var audibleThrough=0
    private var assistantCommitting=false
    private var ignoredEndTurns=Set<String>()
    private var replyShownAt=0.0
    var onActivity: (() -> Void)?
    var onSpeechPulse: (() -> Void)?
    var onConnected: ((String) -> Void)?
    var active: Bool { phase == .dialing || phase == .connected }
    var canRedial: Bool { phase == .ended && error == nil }

    /// A failed dial has already released its lifetime. Its visible panel
    /// still needs a close action, and must never launch another call.
    func handlePhoneButton(close: () -> Void) {
        if active { end() }
        else if canRedial { start(session: session, character: character) }
        else { close() }
    }
    var voiceCall: Bool { active && medium == .voice }
    var busy: Bool { replying || startingTurn || dropping || historyLoading || hasPendingDecision || currentConversation?.questionRequest != nil }
    var currentConversation: ClawdConversation? { store.companionConversation(target) }
    var showingLiveReply:Bool { !ownedTurn.isEmpty && currentConversation?.turnID == ownedTurn && replyInputRevision == inputRevision }
    var ownedTasks: [ClawdBackgroundTask] { tasks.items.filter { $0.belongs(to: target, lifetime: callLifetime) } }
    var lifetime: String { callLifetime }
    var session: String? { target == ClawdConversation.newChatID ? nil : target }
    var activity:ClawdCallActivityState {
        if phase == .dialing { return .dialing }
        if phase == .ended || phase == .idle { return .ended }
        if inputActivity == .receiving { return .receiving }
        if inputActivity == .transcribing { return .transcribing }
        if speaking || !writer.finished { return .speaking }
        if pendingQuestion != nil { return .awaitingInput }
        if replying || startingTurn || dropping || pendingCharacterAudio { return .thinking }
        if typingInput { return .typing }
        if Date.now.timeIntervalSince(completionAt)<1.25 { return .taskCompleted }
        if backgroundWorking { return .working }
        return microphoneMuted ? .muted:.listening
    }
    var asset:String {
        guard phase == .connected,screenShare.sharing else { return activity.asset }
        if screenShare.opening { return ClawdScreenMotion.opening.asset }
        if inputActivity == .receiving || inputActivity == .transcribing { return ClawdScreenMotion.listening.asset }
        if speaking { return ClawdScreenMotion.speaking.asset }
        if observingScreen || replying || pendingCharacterAudio { return ClawdScreenMotion.focusing.asset }
        if backgroundWorking { return ClawdScreenMotion.guiding.asset }
        return ClawdScreenMotion.watching.asset
    }
    var status: String {
        if phase == .dialing { return "正在接通…" }
        if phase == .ended { return error == nil ? "通话已结束" : "通话中断" }
        if pendingQuestion != nil { return "等待你的回答" }
        if microphoneMuted { return "麦克风已静音" }
        if speaking { return "Clawd 正在说话" }
        if replying { return "Clawd 正在想" }
        return "我在听，慢慢说"
    }
    var speakerTitle: String {
        if characterSpeechUnavailable { return "重试语音合成" }
        if character != nil { return speakerMuted ? "开启声音" : "关闭声音" }
        return speakerMuted ? "开启拟声" : "关闭拟声"
    }
    var speakerControlMuted: Bool { speakerMuted || characterSpeechUnavailable }

    init(store: AppStore, preferences: InterfacePreferences, voice: VoiceInput? = nil,soundOutput:ClawdAudio?=nil, companionVoice: VoiceInput? = nil) {
        self.store = store; self.preferences = preferences;tasks=ClawdCallTasks(store:store);screenShare=store.callScreenShare
        companionDictation = ClawdCompanionDictation(store: store, voice: companionVoice)
        music=ClawdCallMusic { [weak store] fields in
            guard let store else { return .null }
            return try await store.callMusicBridge(fields)
        }
        let graph=voice == nil ? ClawdAudioGraph():nil
        duplexGraph=graph;self.voice = voice ?? VoiceInput(callGraph:graph)
        let playback=soundOutput ?? ClawdAudio(preferences: preferences,graph:graph)
        audio=playback
        music.onDucked={ [weak playback] ducked in playback?.setMusicDucked(ducked) }
        speech = ClawdSpeechPlayback(audio: audio, preferences: preferences)
        characterSpeech.onPCM = { [weak self] samples, expression in self?.playCharacterPCM(samples, expression: expression) }
        characterSpeech.onFailure = { [weak self] in self?.characterSpeechUnavailable = true }
        audio.onVoiceEnvelope = { [weak self] level in self?.outputLevel=level }
        audio.onVoiceUnit = { [weak self] in self?.voiceBegan() }
        speech.onBabble = { [weak self] in self?.voiceBegan() }
        speech.onSpeak = { [weak self] offset in
            guard let self, !self.speech.isAcknowledging else { return };self.audibleThrough=max(self.audibleThrough,offset)
            self.revealExpressions(through:self.audibleThrough)
        }
        self.voice.onSpeechStart = { [weak self] in self?.userStarted() }
        self.voice.onUtterance = { [weak self] text in
            guard let self, self.phase == .connected, !self.microphoneMuted, !self.assistantEnding,
                  self.currentQuestionPayload == nil else { return }
            let hasText = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if self.screenAnnotationRecording {
                self.store.companionScreenAnnotation?.confirm(text)
                self.hearing = text; self.inputActivity = .idle
                self.presentation.confirm(text,at:ProcessInfo.processInfo.systemUptime);self.publishDisplay()
                return
            }
            guard !self.screenAnnotationReview else { return }
            if self.voiceCommand(text) { return }
            if !self.receivingUtterance, hasText { self.userStarted() }
            self.receivingUtterance=false
            self.trace("speech.final")
            if hasText { self.replyFailure=nil;self.failedReplyPrompt=nil;self.error=nil;self.store.companionInputError=nil }
            self.inputActivity = .idle;self.hearing = text
            self.send("user_said", [.string(text.isEmpty ? "" : self.prepareUserInput(text, revision: self.inputRevision))])
            self.lastUserActivity = .now
            if hasText { self.topics.userSpoke(at:ProcessInfo.processInfo.systemUptime);self.screenInitiative.userSpoke() }
            self.presentation.confirm(text,at:ProcessInfo.processInfo.systemUptime);self.publishDisplay()
        }
        self.voice.onEndpoint = { [weak self] in
            guard let self, self.phase == .connected, !self.microphoneMuted, !self.assistantEnding,
                  self.currentQuestionPayload == nil else { return }
            if self.screenAnnotationRecording { self.inputActivity = .transcribing; return }
            guard !self.screenAnnotationReview else { return }
            if !self.receivingUtterance { self.userStarted() }
            self.inputActivity = .transcribing
            self.trace("speech.endpoint")
            // Unlike Soniox's upstream four-second deadline, the native
            // transcriber may spend six seconds finalizing. Start that wait
            // after the acoustic endpoint, never while the user still speaks.
            self.send("user_heard")
        }
        self.voice.$phase.sink { [weak self] phase in
            guard let self else { return }
            let capture = self.voice.captureRevision, token = self.epoch
            DispatchQueue.main.async {
                guard self.active, token == self.epoch, capture == self.voice.captureRevision, phase == self.voice.phase else { return }
                if phase == .listening,self.policyReady,self.phase == .dialing,self.medium == .voice { self.connect() }
            }
        }.store(in: &subscriptions)
        self.voice.$error.sink { [weak self] message in
            guard let self, let message else { return }
            let capture = self.voice.captureRevision, token = self.epoch
            DispatchQueue.main.async {
                guard self.voiceCall, token == self.epoch, capture == self.voice.captureRevision, self.voice.error == message else { return }
                guard self.phase == .connected else { self.end(error:message); return }
                // A capture/recognition failure must not tear down the live
                // conversation or cancel a desktop operation already admitted.
                self.trace("call.microphone_failed")
                let hadUtterance = self.receivingUtterance || self.inputActivity != .idle
                self.microphoneMuted = true
                self.receivingUtterance = false
                self.inputActivity = .idle
                self.hearing = ""
                self.error = message
                if hadUtterance { self.send("user_said", [.string("")]) }
                self.onActivity?()
            }
        }.store(in: &subscriptions)
        companionDictation.voice.$phase.removeDuplicates().sink { [weak self] phase in
            guard let self else { return }
            self.audio.setVoiceEnabled(phase == .idle && !self.speakerMuted)
        }.store(in: &subscriptions)
        store.objectWillChange.sink { [weak self] _ in self?.needsProjection=true;self?.needsPermissionProjection=true }.store(in:&subscriptions)
        // Call and island controls observe this controller; forward the
        // AppStore-owned draft immediately rather than waiting for the clock.
        store.$companionInputError.removeDuplicates().dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }.store(in:&subscriptions)
        store.$companionInput.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }.store(in:&subscriptions)
        store.$companionScreenAnnotation.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }.store(in:&subscriptions)
        store.$companionTranslations.dropFirst().sink { [weak self] _ in
            guard let self, self.selectionTranslationOwner != nil else { return }
            self.objectWillChange.send()
        }.store(in:&subscriptions)
        screenShare.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send(); DispatchQueue.main.async { self?.onActivity?() } }.store(in:&subscriptions)
        tasks.$items.sink { [weak self] rows in
            self?.needsPermissionProjection=true
            self?.updateTaskActivity(rows)
        }.store(in:&subscriptions)
        store.companionMediumForLifetime = { [weak self] lifetime in
            guard let self, self.active, self.callLifetime == lifetime, self.callProfile == self.store.profile else { return nil }
            return self.medium == .voice ? "voice" : "text"
        }
        store.companionEndingCommitted = { [weak self] session, receipt in
            guard let self, self.phase == .connected, self.target == session,
                  self.callProfile == self.store.profile, !self.ownedTurn.isEmpty,
                  receipt["turnToken"] == .string(self.ownedTurn), receipt["lifetime"] == .string(self.callLifetime),
                  receipt["inputRevision"] == .number(Double(self.replyInputRevision)),
                  self.replyInputRevision == self.inputRevision, !self.dropping,
                  !self.ignoredEndTurns.contains(self.ownedTurn),
                  self.voiceCall, !self.assistantEnding, CompanionDialogue.eventLabel(self.currentReplyPrompt) == nil,
                  ["farewell", "boundary"].contains(receipt["reason"].string) else { return false }
            self.commitAssistantEnding()
            return true
        }
        store.companionVoiceSwitchCommitted = { [weak self] session, receipt in
            guard let self, self.target == session, self.callProfile == self.store.profile, !self.ownedTurn.isEmpty,
                  receipt["turnToken"] == .string(self.ownedTurn), receipt["lifetime"] == .string(self.callLifetime),
                  receipt["inputRevision"] == .number(Double(self.inputRevision)), self.replyInputRevision == self.inputRevision,
                  !self.dropping, !self.ignoredEndTurns.contains(self.ownedTurn) else { return }
            // Pi calls have one voice and one mascot. Ignore legacy role
            // receipts so old sessions cannot restore the retired selector.
            guard receipt["character"].string == "clawd" else { return }
        }
    }

    var canSwitchVoice: Bool { false }

    func applyVoiceOutfit(_ event: JSON) -> (status: String, outfit: ClawdCallOutfit?) {
        guard phase == .connected, voiceCall, !assistantEnding, !dropping,
              callProfile == store.profile, event["sessionID"] == .string(target),
              event["lifetime"] == .string(callLifetime), !ownedTurn.isEmpty,
              event["turnToken"] == .string(ownedTurn), !ignoredEndTurns.contains(ownedTurn),
              event["inputRevision"] == .number(Double(inputRevision)), replyInputRevision == inputRevision,
              let ordinal = event["ordinal"].integer,
              store.ownsRunningCompanionTurn(session: target, token: ownedTurn, ordinal: ordinal),
              let character, event["character"] == .string(character.rawValue) else { return ("stale", nil) }
        let current = preferences.callOutfit(for: character)
        let requested = event["outfit"].string
        let selection = requested == "other" ? (current == .casual ? .uniform : .casual) : ClawdCallOutfit(rawValue: requested)
        guard let outfit = selection, ClawdCallStageAssets.current.supports(role: character, outfit: outfit) else {
            return ("unavailable", nil)
        }
        guard current != outfit else { return ("already_selected", outfit) }
        preferences.setCallOutfit(outfit, for: character)
        return ("selected", outfit)
    }

    func selectCharacter(_ next: CompanionCallCharacter?) {
        switchVoice(to: next, afterReceipt: false)
    }

    private func switchVoice(to next: CompanionCallCharacter?, afterReceipt: Bool) {
        guard canSwitchVoice, currentQuestionPayload == nil,
              store.companionPermissions(sessions: [target]).isEmpty,
              next != character else { return }
        character = next
        characterSpeech.stop()
        characterSpeechUnavailable = false
        if let character, !speakerMuted { characterSpeech.warm(character) }
        if character == nil { speech.warmUp() }
        if receivingUtterance {
            // Keep the in-progress utterance and let the selected speaker answer it.
            return
        }
        inputRevision &+= 1
        ignoredEndTurns.insert(ownedTurn)
        if afterReceipt {
            silenceVoice()
            // The accepted switch has taken effect. A new utterance should be
            // a fresh turn while the previous model request closes.
            send("reply_recorded")
            send("segment_complete", [.number(0)])
        } else {
            let capturedBeforeSubmit = replyCapture != nil
            cutOffReply()
            if capturedBeforeSubmit {
                inFlight = false; replying = false; observingScreen = false
                send("reply_recorded"); send("reply_ended")
            }
        }
        replyFailure = nil; failedReplyPrompt = nil
        handoffRevision = inputRevision
        presentation.reset(); publishDisplay()
        beginHandoffIfReady()
    }

    private func beginHandoffIfReady() {
        guard let revision = handoffRevision else { return }
        guard revision == inputRevision else { handoffRevision = nil; return }
        guard canSwitchVoice, !inFlight, !startingTurn, !dropping, inputActivity == .idle, queued.isEmpty else { return }
        handoffRevision = nil
        send("application_event", [.string(CompanionDialogue.callHandoff)], revision: revision)
    }

    func artwork(_ asset: String) -> URL {
        character?.artwork(asset) ?? ClawdAssets.directory.appendingPathComponent(asset)
    }

    private func updateTaskActivity(_ rows:[ClawdBackgroundTask]) {
        let owned=rows.filter { $0.belongs(to:target,lifetime:callLifetime) }
        backgroundWorking=active && owned.contains { $0.active && !$0.needsAttention }
        for row in owned where active && row.status == "completed" && taskStates[row.deliveryID] != "completed" {
            completionQueued=true
        }
        taskStates=Dictionary(uniqueKeysWithValues:owned.map { ($0.deliveryID,$0.status) })
    }

    func start(session: String? = nil, character: CompanionCallCharacter? = nil) {
        store.duetVoice?.end()
        begin(session: session, medium: .voice, character: character)
    }
    func startText(character: CompanionCallCharacter?? = nil) {
        if active {
            if let explicit = character, medium == .text, self.character != explicit, !busy, !screenShare.sharing {
                end(releaseResources: false)
                store.selectCompanionInput(ClawdConversation.newChatID)
                begin(medium: .text, character: explicit)
            }
            return
        }
        let resolved = character ?? defaultCharacter
        if phase == .ended, let session, !store.isSessionDeleted(session),
           store.companionCallCharacter(session) == resolved {
            begin(session: session, medium: .text, restoring: true)
        } else {
            begin(medium: .text, character: resolved)
        }
    }
    func syncDesktopCharacter(_ next: CompanionCallCharacter?) {
        // Compatibility hook for old callers. Pi always uses the built-in
        // little crab and never changes call personas.
        defaultCharacter = nil
        character = nil
    }
    func submitCompanionInput() {
        guard store.companionInput.hasPayload else { return }
        if !active { sendWhenConnected = true; startText(character: defaultCharacter) }
        else if phase == .dialing { sendWhenConnected = true }
        else { sendTyped() }
    }
    /// Medium changes retain the exact ACP session, lifetime, revision and
    /// policy. Opening a microphone never replays a greeting or a task.
    func enableVoice() {
        guard !store.hasActiveMobileCall else { return }
        guard active, medium == .text else { if !active { start(character: defaultCharacter) }; return }
        store.duetVoice?.end()
        companionDictation.cancel()
        typingInput = false
        medium = .voice; microphoneMuted = false; store.companionInCall = true
        if let character {
            if !speakerMuted { characterSpeech.warm(character) }
            send("text_only_switched", [.bool(speakerMuted)])
        }
        duplexGraph?.beginCallMusic(); listen(); onActivity?()
    }
    func useText() {
        guard active, medium == .voice else { return }
        cancelScreenAnnotation(restoreReview:false)
        dismissScreenSelectionTranslation()
        stopToolAcknowledgement()
        // Continuous observation remains a voice-call feature. The text
        // companion keeps the dialogue/tasks but cannot keep watching silently.
        if screenShare.sharing { screenShare.stop() }
        if observingScreen { observingScreen = false; interrupt() }
        typingInput = false
        let hadUtterance = receivingUtterance
        medium = .text; microphoneMuted = true; receivingUtterance = false; inputActivity = .idle
        if character != nil {
            characterSpeech.stop(); audio.stopVoice(); characterSpeechEnd = 0; characterExpressions.removeAll(); voiceEnded()
            send("text_only_switched", [.bool(true)])
        }
        microphoneHeldForQuestion = false
        voice.cancel(); store.companionInCall = false; onActivity?()
        if hadUtterance { send("user_said", [.string("")]) }
        if phase == .dialing, policyReady { connect() }
    }
    func newTextConversation() {
        guard (!active || medium == .text), !busy, !screenShare.sharing else { return }
        end(releaseResources: false)
        store.selectCompanionInput(ClawdConversation.newChatID)
        begin(medium: .text, character: defaultCharacter)
    }
    func openHistory(_ id: String) {
        guard medium == .text, !busy, !screenShare.sharing, id != session else { return }
        historyLoading = true
        let token = epoch
        Task {
            defer { historyLoading = false }
            do {
                try await store.loadCompanionHistory(id)
                guard token == epoch, !store.isSessionDeleted(id) else { return }
                end(releaseResources: false)
                store.selectCompanionInput(id)
                begin(session: id, medium: .text, restoring: true)
            } catch { if token == epoch { self.error = error.localizedDescription } }
        }
    }
    private func begin(session: String? = nil, medium: Medium, restoring: Bool = false, character: CompanionCallCharacter? = nil) {
        guard !active else { return }
        if medium == .voice, store.hasActiveMobileCall { phase = .ended; error = "小 C 正在和手机通话"; return }
        companionDictation.cancel()
        self.medium = medium
        self.character = nil
        handoffRevision = nil
        characterSpeechUnavailable = false
        guard store.isConnected, !store.isDictating else {
            phase = .ended; error = store.isDictating ? "请先完成主窗口的听写" : "尚未连接 Pi"; return
        }
        music.beginCall()
        screenShare.beginCall();screenInitiative.reset();observingScreen=false
        if medium == .voice { duplexGraph?.beginCallMusic() }
        epoch = UUID(); events = []; queued = []; processing = false;policyReady=false;receivingUtterance=false
        pendingQuestion = nil; microphoneHeldForQuestion = false
        callLifetime = restoring ? store.companionLifetime(session ?? "") ?? UUID().uuidString : UUID().uuidString
        timingEvents = []; trace("call.begin")
        toolAcknowledgement = ClawdToolAcknowledgement(language: InterfaceLanguage.current.hasPrefix("ja") ? "ja" : InterfaceLanguage.current.hasPrefix("en") ? "en" : "zh")
        callProfile=store.profile
        endedByAssistant=false;assistantEnding=false;assistantCommitting=false;ignoredEndTurns=[];replyShownAt=0
        // A dial is a new Pi conversation. The selected ordinary chat may
        // supply a short opening context; a previous phone never becomes the
        // new call's transcript, tool inventory or execution owner.
        recentLines.removeAll()
        typedRevision = nil
        textReplyRevision = nil
        target = restoring ? session ?? ClawdConversation.newChatID : ClawdConversation.newChatID
        store.selectCompanionInput(target)
        let existing=session.flatMap { store.companionConversation($0) }
        callWorkspace=existing?.workspace ?? store.companionWorkspace
        if callWorkspace.isEmpty { callWorkspace=PiRuntime.workspace.path }
        reportTask=nil;taskStates=[:];backgroundWorking=false;lastUserActivity = .now;replySettledAt = .distantPast
        completionQueued=false;completionAt = .distantPast
        openingContext=""
        if !restoring,let session,let row=existing,row.mode == .chat,!store.isCompanionSession(session) {
            openingContext=store.companionCallContext(session)
        }
        ownedTurn = ""; initiativeOutcomeTurn = ""; inFlight = false; dropping = false; startingTurn = false
        error = nil; subtitle = ""; hearing = ""; elapsed = 0
        inputFiles = [:]; replyFiles = [];inputObservations=[:];inputObservationFiles=[:];inputDrafts=[:];replyDraft=nil;replyObservation = .null;replyObservationFile=nil
        replyFailure=nil;failedReplyPrompt=nil;currentReplyPrompt=""
        microphoneMuted = medium == .text; speakerMuted = !preferences.clawdSounds
        typingInput=false
        inputActivity = .idle;outputLevel=0
        presentation.reset();publishDisplay()
        expressionMotion=ClawdCallExpression();expression = .neutral;expressionCues=[];expressionCue=0
        topics.reset(at:ProcessInfo.processInfo.systemUptime)
        startedAt = nil; dialAt = .now; phase = .dialing
        store.companionInCall = medium == .voice
        audio.setShown(true); audio.setVoiceEnabled(!speakerMuted)
        if let character {
            if medium == .voice, !speakerMuted { characterSpeech.warm(character) }
        } else { speech.warmUp() }
        onActivity?()
        if medium == .voice { listen() }
        let token = epoch
        Task {
            do {
                _ = try await policy.request("reset", fields:["textOnly":.bool(speakerMuted || (self.character != nil && self.medium == .text))])
                guard token == epoch, active else { return }
                policyReady=true
                if self.medium == .text || voice.phase == .listening { connect() }
            } catch { if token == epoch { end(error:error.localizedDescription) } }
        }
        lastFrame = ProcessInfo.processInfo.systemUptime
        timer?.invalidate()
        let timer = Timer(timeInterval:1/30,repeats:true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        timer.tolerance = 0.005; RunLoop.main.add(timer,forMode:.common); self.timer = timer
    }
    private func listen() {
        guard !screenAnnotationReview else { return }
        guard currentQuestionPayload == nil else { microphoneHeldForQuestion = true; return }
        voice.start(continuous: true) { [weak self] text in
            guard let self, self.active, !self.microphoneMuted, !self.assistantEnding,
                  self.currentQuestionPayload == nil else { return }
            if self.screenAnnotationRecording {
                self.store.companionScreenAnnotation?.partial = text
                if !text.isEmpty { self.store.companionScreenAnnotation?.utteranceActive = true }
                self.hearing = text;self.presentation.partial(text);self.publishDisplay()
                return
            }
            guard !self.screenAnnotationReview else { return }
            if self.voiceCommand(text) { return }
            self.hearing = text
            self.presentation.partial(text);self.publishDisplay()
            if !text.isEmpty { self.send("user_heard") }
        }
    }
    private func connect() {
        guard phase == .dialing else { return }
        phase = .connected; startedAt = .now
        if medium == .voice { audio.cue(.callConnected) }
        onActivity?()
        if let reply=pendingWakeReply { pendingWakeReply=nil;localCue(reply) }
        else if sendWhenConnected { sendWhenConnected = false; sendTyped() }
        else if medium == .voice, target == ClawdConversation.newChatID {
            queued.append((CompanionDialogue.callGreeting+openingContext,inputRevision)); startQueued()
        }
    }
    private func userStarted() {
        guard phase == .connected, !microphoneMuted, !assistantEnding, !assistantCommitting else { return }
        if screenAnnotationRecording {
            store.companionScreenAnnotation?.utteranceActive = true
            inputActivity = .receiving
            presentation.beginInput();publishDisplay()
            return
        }
        guard !screenAnnotationReview else { return }
        guard currentQuestionPayload == nil else { return }
        // Physical recognition ranges can overlap finalization. A continuation
        // of the same pending utterance must not cancel or revise the turn twice.
        if receivingUtterance { inputActivity = .receiving; return }
        inputRevision &+= 1
        receivingUtterance=true
        trace("speech.admitted")
        ignoredEndTurns.insert(ownedTurn);assistantEnding=false
        // Like CallTurns passing InterruptionFrame: stop audio in this turn,
        // before cancellation or recognition is allowed to wait on anything.
        cutOffReply()
        presentation.beginInput();publishDisplay()
        lastUserActivity = .now;reportTask=nil
        inputActivity = .receiving;send("user_started_talking")
    }
    private func voiceBegan() {
        guard phase == .connected,!speakerMuted,!dropping else { return }
        speaking=true;finishVoiceAt = .infinity
        if speech.isAcknowledging {
            trace("tool.first_audio", revision: replyInputRevision)
            return // A local courtesy is not a model Voice event in Eidolon.
        }
        trace("reply.first_audio", revision: replyInputRevision)
        if medium == .text { onSpeechPulse?() }
        if !voiceAnnounced {
            voiceAnnounced = true; reportedVoicePlaying = true
            send("voice_started", revision: replyInputRevision)
        }
    }
    func sendTyped(asTask: Bool = false) {
        guard phase == .connected, !assistantEnding, !assistantCommitting, !screenAnnotationRecording else { return }
        if screenAnnotationReview { commitScreenAnnotationInput?() }
        let draft = asTask ? ClawdCompanionInput(text: taskText) : store.companionInput
        let trimmed = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard draft.hasPayload else { return }
        let resumeAnnotationVoice = screenAnnotationReview
        if resumeAnnotationVoice { store.companionScreenAnnotation = nil; typingInput = false; commitScreenAnnotationInput = nil }
        let text=trimmed.isEmpty ? (draft.validScreenAnnotations.isEmpty ? draft.files.map{$0.url.lastPathComponent}.joined(separator:", "):InterfaceLanguage.text("圈选与说明")):trimmed
        error=nil;store.companionInputError=nil
        inputRevision &+= 1
        replyFailure=nil;failedReplyPrompt=nil
        ignoredEndTurns.insert(ownedTurn);assistantEnding=false
        lastUserActivity = .now;reportTask=nil
        cutOffReply()
        topics.userSpoke(at:ProcessInfo.processInfo.systemUptime)
        screenInitiative.userSpoke()
        let instruction = asTask ? InterfaceLanguage.text("请作为后台任务处理：") + text : text
        let prompt = prepareUserInput(instruction, revision: inputRevision, draftText: draft.text, asTask: asTask)
        typedRevision = resumeAnnotationVoice ? nil : inputRevision
        textReplyRevision = nil
        if asTask { taskText = "" } else { typed = "" }
        inputActivity = .idle;hearing = text;send("user_typed",[.string(prompt)])
        presentation.beginInput();presentation.confirm(text,at:ProcessInfo.processInfo.systemUptime);publishDisplay()
        if resumeAnnotationVoice,voiceCall,!microphoneMuted { listen() }
    }
    private func prepareUserInput(_ text: String, revision: UInt64, draftText: String? = nil, asTask: Bool = false) -> String {
        toolAcknowledgement.userSpoke(text)
        // Only an explicit message send consumes the message draft. A
        // simultaneous utterance or task must leave unsent attachments alone.
        let message = draftText != nil && !asTask
        let draft = message ? store.companionInput : ClawdCompanionInput()
        var submitted = draft
        submitted.text = asTask ? "" : draftText ?? text
        submitted.taskText = asTask ? draftText ?? "" : ""
        inputDrafts = inputDrafts.filter{$0.key>=revision};inputDrafts[revision]=submitted
        inputFiles = inputFiles.filter { $0.key >= revision }
        inputFiles[revision] = draft.files
        inputObservations = inputObservations.filter { $0.key >= revision }
        inputObservationFiles = inputObservationFiles.filter { $0.key >= revision }
        inputObservations[revision] = draft.validObservation
        if !draft.validObservation.isNull { inputObservationFiles[revision]=draft.observationFile }
        guard message else { return text }
        store.companionInput.observation = .null;store.companionInput.observationFile = nil
        store.companionInput.files = []; store.companionInput.selection = ""
        store.companionInput.screenAnnotations = []
        return draft.prompt(text)
    }
    func retryReply() {
        guard phase == .connected,replyFailure?.retryable == true,let text=failedReplyPrompt,
              !inFlight,!startingTurn,!dropping,!assistantEnding else { return }
        inputRevision &+= 1
        if typedRevision == inputRevision &- 1 { typedRevision = inputRevision }
        inputFiles[inputRevision] = replyFiles
        inputObservations[inputRevision] = replyObservation
        inputObservationFiles[inputRevision] = replyObservationFile
        if let replyDraft { inputDrafts[inputRevision]=replyDraft }
        replyFailure=nil;failedReplyPrompt=nil;lastUserActivity = .now
        topics.userSpoke(at:ProcessInfo.processInfo.systemUptime);screenInitiative.userSpoke()
        presentation.beginInput()
        if CompanionDialogue.eventLabel(text) == nil {
            let visible = replyDraft.map { $0.taskText.isEmpty ? $0.text : $0.taskText } ?? text
            presentation.confirm(visible.isEmpty ? text : visible, at: ProcessInfo.processInfo.systemUptime)
        }
        publishDisplay();send(CompanionDialogue.eventLabel(text) == nil ? "user_typed":"application_event",[.string(text)])
    }
    func toggleMicrophone() {
        guard phase == .connected, medium == .voice else { return }
        microphoneMuted.toggle()
        if microphoneMuted {
            receivingUtterance = false; inputActivity = .idle; voice.cancel(); hearing = ""
            send("user_said", [.string("")])
        }
        else {
            if error == voice.error { error = nil }
            listen()
        }
    }
    func toggleSpeaker() {
        if characterSpeechUnavailable, let character, medium == .voice, !speakerMuted {
            characterSpeechUnavailable = false
            characterSpeech.warm(character)
            return
        }
        speakerMuted.toggle(); audio.setVoiceEnabled(!speakerMuted)
        if speakerMuted {
            characterSpeech.cancel(); characterSpeechEnd = 0; characterExpressions.removeAll()
            speech.stop();voiceEnded();finishVoiceAt = .infinity
        } else if let character, medium == .voice {
            characterSpeechUnavailable = false
            characterSpeech.warm(character)
        }
        send("text_only_switched",[.bool(speakerMuted || (character != nil && medium == .text))])
    }
    private func stopToolAcknowledgement() {
        guard speech.isAcknowledging else { return }
        speech.stopAcknowledgement(); speaking = false; finishVoiceAt = .infinity
    }
    private func acknowledgeOperation(_ row: ClawdConversation) {
        guard character == nil, voiceCall, !speakerMuted, preferences.clawdSounds, preferences.clawdVoice,
              preferences.clawdSoundVolume > 0, inputActivity == .idle, !receivingUtterance,
              replyInputRevision == inputRevision, !dropping, !assistantEnding,
              row.running, row.ownsReply, !row.cancelled, !row.cancelling,
              !ignoredEndTurns.contains(ownedTurn), !hasPendingDecision,
              row.reply.isEmpty, lastRaw.isEmpty, speechText.isEmpty, !voiceAnnounced, !speaking,
              CompanionDialogue.eventLabel(currentReplyPrompt) == nil else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let phrase = toolAcknowledgement.candidate(turn: ownedTurn, at: now) else { return }
        let items = store.companionTranscript(target)
        guard let start = items.lastIndex(where: { $0.id == ownedTurn }),
              items.suffix(from: start + 1).contains(where: ClawdToolAcknowledgement.isOperation) else { return }
        if speech.acknowledge(phrase, language: toolAcknowledgement.language) {
            toolAcknowledgement.didPlay(turn: ownedTurn, at: now)
            trace("tool.acknowledgement", revision: replyInputRevision)
        }
    }
    func interrupt() {
        guard phase == .connected, !assistantEnding else { return }
        inputRevision &+= 1
        ignoredEndTurns.insert(ownedTurn)
        cutOffReply()
        presentation.reset();publishDisplay()
        receivingUtterance = false
        inputActivity = .idle;send("user_started_talking");send("user_said",[.string("")])
    }
    private func cutOffReply() {
        silenceVoice()
        retireReplyCapture()
        cancelOwnedReply()
    }
    private func cancelOwnedReply() {
        guard inFlight, !ownedTurn.isEmpty, let row = store.companionConversation(target),
              row.turnID == ownedTurn, row.ownsReply, !row.cancelling else { return }
        // A real tool may already have acted before Pi returned its result.
        // Seal the utterance in Eidolon before processing the interruption so
        // a new instruction cannot replay an earlier click or submission.
        if store.cancelFromCompanion(session: target) { trace("native.cancel_requested") }
        let items = store.companionTranscript(target)
        if let boundary = items.lastIndex(where: { $0.id == ownedTurn }),
           items[(boundary + 1)...].contains(where: { $0.kind == .tool }) {
            send("reply_ended", revision: replyInputRevision)
        }
    }
    private func retireReplyCapture() {
        guard let capture = replyCapture else { return }
        replyCapture = nil
        capture.continuation.resume(returning: nil)
        capture.task.cancel()
    }
    private func captureForReply(_ capture: @escaping () async throws -> ClawdCapturedContext) async throws -> ClawdCapturedContext? {
        try await withCheckedThrowingContinuation { continuation in
            let id = UUID()
            let task = Task { [weak self] in
                do {
                    let frame = try await capture()
                    guard let self, self.replyCapture?.id == id else {
                        try? FileManager.default.removeItem(at: frame.file.url)
                        return
                    }
                    self.replyCapture = nil
                    continuation.resume(returning: frame)
                } catch {
                    guard let self, self.replyCapture?.id == id else { return }
                    self.replyCapture = nil
                    continuation.resume(throwing: error)
                }
            }
            replyCapture = (id, task, continuation)
        }
    }
    private func send(_ name: String, _ args: [JSON] = [], revision: UInt64? = nil, expression: CompanionExpression? = nil) {
        guard active else { return }
        events.append((name, args, revision ?? inputRevision, expression)); drain()
    }
    private func drain() {
        guard !processing else { return }
        processing = true
        let token = epoch
        Task {
            defer { if token == epoch { processing = false } }
            do {
                while token == epoch, active, !events.isEmpty {
                    let event = events.removeFirst()
                    let reply = try await policy.request(event.name, args: event.args)
                    guard token == epoch, active else { return }
                    for command in reply["commands"].array {
                        try await carryOut(command, token: token, originRevision: event.revision, expression: event.expression)
                        guard token == epoch, active else { return }
                    }
                }
            } catch {
                if token == epoch, active {
                    if ownedTurn.isEmpty,replyInputRevision == inputRevision,!currentReplyPrompt.isEmpty,CompanionDialogue.eventLabel(currentReplyPrompt) == nil {
                        if let replyDraft { store.restoreCompanionDraft(replyDraft) }
                        else {
                            let next=typed
                            typed=currentReplyPrompt+(next.isEmpty ? "":"\n"+next)
                            let ids=Set(store.companionInput.files.map(\.id))
                            store.companionInput.files.insert(contentsOf:replyFiles.filter { !ids.contains($0.id) },at:0)
                            store.companionInput.observation=replyObservation;store.companionInput.observationFile=replyObservationFile
                        }
                    }
                    end(error:error.localizedDescription)
                }
            }
        }
    }
    private func carryOut(_ command: JSON, token: UUID, originRevision: UInt64, expression: CompanionExpression?) async throws {
        switch command["type"].string {
        case "QueueTurn":
            let text = command["text"].string
            guard text != CompanionDialogue.callHandoff || originRevision == inputRevision else { return }
            queued.append((text, originRevision)); startQueued()
        case "Reply":
            if command["text"].string == CompanionDialogue.callHandoff, originRevision != inputRevision {
                startingTurn = false
                send("reply_recorded"); send("reply_ended"); startQueued()
                return
            }
            trace("reply.request", revision: originRevision)
            currentReplyPrompt=command["text"].string;replyFailure=nil
            observingScreen=command["text"].string.hasPrefix(CompanionDialogue.screenPrefix)
            screenGeneration=screenShare.generation
            let present=originRevision == inputRevision && inputActivity == .idle
            replyInputRevision=originRevision
            if observingScreen,present { presentation.reset();publishDisplay() }
            followOn?.cancel(); followOn = nil
            startingTurn = false; inFlight = true; replying = true; dropping = false
            lastRaw = ""; ownedTurn = ""; subtitle = ""; speechText = ""; writer = ClawdTypewriter("")
            expressionCues=[];expressionCue=0;audibleThrough=0
            if present {
                let user=CompanionDialogue.eventLabel(command["text"].string) == nil
                textReplyRevision = user && typedRevision == originRevision ? originRevision : nil
                if user {
                    // Keep the dictated/typed text visible. The Pi prompt may also
                    // carry private attachment instructions and selection context.
                    if case .signal = presentation.content, let draft = inputDrafts[originRevision] {
                        presentation.confirm(draft.taskText.isEmpty ? draft.text : draft.taskText,
                                             at: ProcessInfo.processInfo.systemUptime)
                    }
                }
                presentation.beginReply(retainInput:user);publishDisplay()
            }
            if command["text"].string.hasPrefix(CompanionDialogue.taskPrefix) { send("reply_recorded") }
            voiceAnnounced = false; segments=ClawdCallSegments(); finishVoiceAt = .infinity; speech.begin("")
            characterSpeech.cancel(); characterSpeechEnd = 0; characterExpressions.removeAll()
            sentJapanese.removeAll(); completedBilingualSegments.removeAll(); announcedCaption = false
            replyFiles = inputFiles.removeValue(forKey: originRevision) ?? []
            replyObservation = inputObservations.removeValue(forKey:originRevision) ?? .null
            replyObservationFile = inputObservationFiles.removeValue(forKey:originRevision)
            replyDraft = inputDrafts.removeValue(forKey:originRevision)
            if originRevision == inputRevision,replyObservation.isNull,store.companionConfiguration["screenContext"] == .bool(true),
               CompanionDialogue.eventLabel(command["text"].string) == nil,!screenShare.sharing,replyFiles.count<8,let captureContext {
                do {
                    guard let frame = try await captureForReply(captureContext) else { return }
                    guard token == epoch,originRevision == inputRevision else { try? FileManager.default.removeItem(at:frame.file.url);return }
                    replyFiles.append(frame.file);replyObservation=frame.metadata;replyObservationFile=frame.file.url
                } catch {
                    guard token == epoch,originRevision == inputRevision else { return }
                    inFlight=false;replying=false
                    presentation.reset();publishDisplay()
                    send("reply_ended",revision:originRevision)
                    if let replyDraft { store.restoreCompanionDraft(replyDraft) }
                    self.error=error.localizedDescription
                    return
                }
            }
            let desktopUserIntent = originRevision == inputRevision && originRevision > 0 &&
                CompanionDialogue.eventLabel(command["text"].string) == nil ? replyDraft?.text : nil
            let explicitDesktopCall = !(desktopUserIntent?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            let session = try await store.submitFromCompanion(command["text"].string,session:target,expectedMode:.chat,dialogueStyle:"call",workspace:callWorkspace,callLifetime:callLifetime,files:replyFiles,observation:replyObservation,medium:medium == .voice ? "voice":"text",inputRevision:originRevision,callCharacter:character,explicitDesktopCall:explicitDesktopCall,desktopUserIntent:desktopUserIntent)
            trace("reply.accepted", revision: originRevision)
            // Hanging up while session/new is outstanding must cancel that
            // specific late-created turn, even though it was not visible yet.
            guard token == epoch, active else {
                let row=store.companionConversation(session)
                let expected=CompanionDialogue.eventLabel(command["text"].string) ?? command["text"].string
                if row?.ownsReply == true,row?.lastUser == expected { _ = store.cancelFromCompanion(session:session) }
                return
            }
            target = session; ownedTurn = store.companionConversation(session)?.turnID ?? ""
            store.rememberCompanionLifetime(callLifetime, session: session, profile: callProfile)
            store.selectCompanionInput(session, migrating: true)
            if replyInputRevision != inputRevision {
                ignoredEndTurns.insert(ownedTurn)
                cancelOwnedReply()
            }
            updateTaskActivity(tasks.items)
            needsProjection=true
            onConnected?(session)
            // A result is a system event, never a fragment of the user's next
            // utterance. Original CallTurns then interrupts instead of merging.
        case "DropReply":
            dropping = true; silenceVoice(); subtitle = ""
            // The cancelled producer may already have queued a final delta.
            // Like cancelling CallTurns._reply, invalidate its output events.
            let obsolete:Set<String>=["reply_delta","segment_complete","reply_recorded","reply_ended","voice_started"]
            events.removeAll { obsolete.contains($0.name) }
            if !ownedTurn.isEmpty { try await store.settleCompanionCallReply(session:target,turnID:ownedTurn) }
            guard token == epoch, active else { return }
            ownedTurn = ""; inFlight = false; replying = false
            send("reply_dropped")
        case "StopReply", "DropTurn":
            silenceVoice()
            if let row=store.companionConversation(target),row.turnID == ownedTurn,row.ownsReply { _ = store.cancelFromCompanion(session:target) }
        case "ClearVoice": silenceVoice()
        case "WaitForFollowOn":
            followOn?.cancel()
            followOn = nil
            guard inputActivity != .receiving else { return }
            let revision = inputRevision
            let timeout: UInt64 = inputActivity == .transcribing ? 7_000_000_000 : 4_000_000_000
            followOn = Task { [weak self] in
                do { try await Task.sleep(nanoseconds:timeout) } catch { return }
                guard let self, token == self.epoch, self.active, revision == self.inputRevision, self.inputActivity != .receiving else { return }
                self.send("follow_on_missed")
            }
        case "Voice":
            guard originRevision == inputRevision,replyInputRevision == inputRevision,presentation.acceptsReply else { return }
            if let character {
                guard medium == .voice, !speakerMuted else { return }
                characterSpeech.enqueue(command["text"].string, character: character, expression: expression ?? .neutral)
            } else {
                speechText += command["text"].string
                speech.append(speechText)
            }
            finishVoiceAt = .infinity
        case "FlushVoice":
            if character == nil, originRevision == inputRevision, replyInputRevision == inputRevision, presentation.acceptsReply {
                speech.flush()
            }
        default: break // Spoke is already reflected by native playback.
        }
    }
    private func sendSegments(_ changes:[ClawdCallSegments.Event]) {
        for change in changes {
            switch change {
            case let .delta(text,number): send("reply_delta",[.string("ja"),.string(text),.number(Double(number))],revision:replyInputRevision)
            case let .complete(number): send("segment_complete",[.number(Double(number))],revision:replyInputRevision)
            }
        }
    }
    private func showBilingual(_ reply: CompanionBilingualReply) {
        if !reply.caption.isEmpty || reply.segments.contains(where: { !$0.japanese.isEmpty }) {
            trace("reply.first_text", revision: replyInputRevision)
        }
        let spoken = reply.spokenUnits
        for (index, sentence) in spoken.enumerated() {
            if sentJapanese.insert(index).inserted, medium == .voice, !speakerMuted {
                send("reply_delta", [.string("ja"), .string(sentence.text), .number(Double(sentence.segmentID))],
                     revision: replyInputRevision, expression: sentence.expression)
            }
        }
        for segment in reply.segments {
            if segment.isComplete, completedBilingualSegments.insert(segment.id).inserted {
                send("segment_complete", [.number(Double(segment.id))], revision: replyInputRevision)
            }
        }
        guard subtitle != reply.caption else { return }
        subtitle = reply.caption
        if !subtitle.isEmpty {
            presentation.reveal(subtitle, at: ProcessInfo.processInfo.systemUptime)
            if !announcedCaption {
                announcedCaption = true
                send("reply_delta", [.string("zh"), .string(subtitle), .number(0)], revision: replyInputRevision)
            }
            if speakerMuted || medium == .text || characterSpeechUnavailable {
                expressionMotion.request(spoken.last?.expression ?? .neutral, at: ProcessInfo.processInfo.systemUptime)
            }
        }
    }
    private func playCharacterPCM(_ samples: [Float], expression: CompanionExpression?) {
        guard character != nil, voiceCall, phase == .connected, !speakerMuted, !dropping,
              replyInputRevision == inputRevision, presentation.acceptsReply else { return }
        let start = max(ProcessInfo.processInfo.systemUptime, characterSpeechEnd)
        if audio.playCharacterPCM(samples, at: start) {
            if characterSpeechUnavailable { characterSpeechUnavailable = false }
            characterSpeechEnd = start + Double(samples.count) / 22_050
            if let expression { characterExpressions.append((start, expression)) }
        }
    }
    private func startQueued() {
        queued.removeAll { $0.0 == CompanionDialogue.callHandoff && $0.1 != inputRevision }
        guard phase == .connected, !inFlight, !dropping, !startingTurn, !queued.isEmpty else { return }
        let text=queued.removeFirst()
        startingTurn = true; send("turn_started",[.string(text.0),.string(CompanionDialogue.eventLabel(text.0) == nil ? "user":"application")],revision:text.1)
    }
    private func tick() {
        guard active else { return }
        if needsPermissionProjection { needsPermissionProjection=false;projectPermissions() }
        if !store.isConnected { end(error:"尚未连接 Pi"); return }
        if let session,store.isSessionDeleted(session) { end();return }
        if observingScreen,screenGeneration != screenShare.generation { observingScreen=false;interrupt();return }
        if phase == .dialing, Date.now.timeIntervalSince(dialAt)>90 { end(error:"麦克风准备超时，请重试"); return }
        if let startedAt { let seconds=Int(Date.now.timeIntervalSince(startedAt)); if seconds != elapsed { elapsed=seconds } }
        if !ownedTurn.isEmpty, !dropping,needsProjection {
            needsProjection=false
            guard let row=store.companionConversation(target),row.turnID == ownedTurn else {
                end(error:"会话已变化，通话已结束"); return
            }
            let showOutput=replyInputRevision == inputRevision && presentation.acceptsReply
            if showOutput, let bilingual = row.bilingualReply {
                showBilingual(bilingual)
            } else if showOutput,(row.reply != lastRaw || row.expressionCues != expressionCues) {
                let clean=row.reply,old=lastRaw
                expressionCues=row.expressionCues
                if audibleThrough>0 { revealExpressions(through:audibleThrough) }
                if clean.hasPrefix(old) {
                    let delta=String(clean.dropFirst(old.count))
                    if !delta.isEmpty {
                        stopToolAcknowledgement()
                        trace("reply.first_text", revision: replyInputRevision)
                        writer.append(delta)
                        // Eidolon's "ja" is its audible lane. Native phonemization
                        // uses the actual UI language, with no forced Japanese.
                        sendSegments(segments.append(delta))
                    }
                }
                lastRaw = row.reply
            }
            if showOutput { acknowledgeOperation(row) }
            if !row.running { stopToolAcknowledgement() }
            if initiativeOutcomeTurn != ownedTurn,!ignoredEndTurns.contains(ownedTurn),
               let disposition=store.companionCallDisposition(session:target,turnID:ownedTurn) {
                initiativeOutcomeTurn=ownedTurn
                if disposition == "listen" { topics.leaveSpace();screenInitiative.leaveSpace() }
            }
            if !assistantEnding,!ignoredEndTurns.contains(ownedTurn),store.companionCallEnding(session:target,turnID:ownedTurn) != nil { commitAssistantEnding() }
            if inFlight, !row.running {
                if showOutput,observingScreen,row.reply.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { presentation.reset();publishDisplay() }
                observingScreen=false
                inFlight = false; replying = false
                replySettledAt = .now
                if row.activity.phase == .error,showOutput {
                    if let failure=store.companionTurnFailure(session:target,turnID:ownedTurn) {
                        replyFailure=failure;failedReplyPrompt=currentReplyPrompt
                        silenceVoice();presentation.reset();publishDisplay()
                        topics.leaveSpace();screenInitiative.leaveSpace()
                        send("reply_recorded");send("reply_ended")
                        // Keep the same call/microphone/share/task lease. Only
                        // an explicit retry or fresh user input may send again.
                        return
                    }
                    end(error:"回复暂时不可用，请重新拨打");return
                }
                if showOutput, character == nil { sendSegments(segments.finish()) }
                send("reply_recorded",revision:replyInputRevision); send("reply_ended",revision:replyInputRevision); startQueued()
            }
        }
        let now=ProcessInfo.processInfo.systemUptime,dt=now-lastFrame;lastFrame=now
        let offsets=replyInputRevision == inputRevision && presentation.acceptsReply ? writer.advance(dt,speed:preferences.clawdBubbleSpeed):(0..<0)
        if !offsets.isEmpty {
            subtitle=writer.visible; speech.reveal(offsets)
            presentation.reveal(subtitle,at:now)
            if speakerMuted || !preferences.clawdVoice { revealExpressions(through:writer.utf16End) }
            if !voiceAnnounced,speakerMuted {
                voiceAnnounced = true;send("reply_delta",[.string("zh"),.string(""),.number(0)])
            }
        }
        if speech.isAcknowledging, now >= speech.end + 0.06 { stopToolAcknowledgement() }
        if character == nil {
            if !speech.isAcknowledging, writer.finished, !replying, finishVoiceAt == .infinity { finishVoiceAt=max(now+0.18,speech.end+0.12) }
            if speaking,now >= finishVoiceAt { voiceEnded() }
        } else if speaking, !pendingCharacterAudio {
            voiceEnded()
        }
        beginHandoffIfReady()
        // Presentation states can outlive sound: recognition finalization,
        // model pauses and caption reading must not keep the player quiet.
        let receivingVoice=inputActivity == .receiving && !microphoneMuted && voice.level>=0.008
        music.setDucked(phase == .connected && (audio.hasAudibleVoice(at:now) || receivingVoice))
        presentation.advance(at:now);publishDisplay()
        while let cue = characterExpressions.first, cue.start <= now {
            expressionMotion.request(cue.expression, at: now)
            characterExpressions.removeFirst()
        }
        expressionMotion.advance(at:now)
        if expression != expressionMotion.current { expression=expressionMotion.current }
        if completionQueued,inputActivity == .idle,!inFlight,!replying,!speaking,!pendingCharacterAudio,writer.finished,!typingInput,!startingTurn,!dropping,queued.isEmpty,events.isEmpty,!processing {
            completionQueued=false;completionAt = .now
        }
        if assistantEnding {
            finishAssistantCall(at:now)
            return
        }
        reportWhenQuiet()
        let topicIdle=phase == .connected && !screenAnnotationRecording && !screenAnnotationReview && replyFailure == nil && !microphoneMuted && typed.isEmpty && !typingInput && inputActivity == .idle && !inFlight && !replying && !speaking && !pendingCharacterAudio && writer.finished && !startingTurn && !dropping && queued.isEmpty && events.isEmpty && !processing && tasks.pending(session:target,lifetime:callLifetime).isEmpty && reportTask == nil
        if screenInitiative.take(screenShare.observation,at:now,idle:topicIdle,enabled:screenShare.sharing && screenShare.comments && !screenShare.choosing,interval:screenShare.reviewInterval) {
            send("application_event",[.string(CompanionDialogue.screenObservation)])
        } else if topics.take(at:now,idle:topicIdle,enabled:medium == .voice && preferences.clawdCallTopics && !screenShare.sharing) {
            send("application_event",[.string(CompanionDialogue.callTopic())])
        }
    }
    private func reportWhenQuiet() {
        guard replyFailure == nil else { return }
        let composing = typingInput || companionDictation.voice.active
        if composing { lastUserActivity = .now }
        let busy=screenAnnotationRecording || screenAnnotationReview || inputActivity != .idle || composing || inFlight || replying || speaking || pendingCharacterAudio || !writer.finished || startingTurn || dropping || !queued.isEmpty || !events.isEmpty || processing
        guard phase == .connected,!busy else { return }
        if let reportTask {
            let captionOnly = speakerMuted || !preferences.clawdSounds || preferences.clawdSoundVolume <= 0 ||
                (character == nil ? !preferences.clawdVoice : medium == .text || characterSpeechUnavailable)
            if reportTask.receipt.belongs(to:target,lifetime:callLifetime), reportTask.prompt == currentReplyPrompt,
               replyInputRevision == inputRevision, let row = store.companionConversation(target),
               row.turnID == ownedTurn, row.deliveryReady,
               voiceAnnounced || (captionOnly && !subtitle.isEmpty) {
                tasks.acknowledge(reportTask.receipt)
            }
            self.reportTask=nil;replySettledAt = .now
            return
        }
        guard Date.now.timeIntervalSince(completionAt)>=1.25,ClawdCallReportGate.canReport(lastInput:lastUserActivity,lastReply:replySettledAt),let task=tasks.pending(session:target,lifetime:callLifetime).first else { return }
        let prompt = CompanionDialogue.backgroundResult(id:task.id,admissionID:task.admissionID,inputID:task.inputID,title:task.title,status:task.status,result:task.result)
        reportTask = (task, prompt)
        send("application_event",[.string(prompt)])
    }
    private func commitAssistantEnding() {
        guard !assistantEnding else { return }
        assistantEnding = true
        inputActivity = .idle
        receivingUtterance = false
        observingScreen = false
        followOn?.cancel(); followOn = nil
        queued.removeAll()
        trace("reply.ending_committed", revision: replyInputRevision)
        // The existing policy keeps rendering this reply while closing input.
        send("call_ending")
    }
    private func finishAssistantCall(at now:Double) {
        guard phase == .connected,!assistantCommitting,!inFlight,!replying,!speaking,!pendingCharacterAudio,writer.finished,inputActivity == .idle,!startingTurn,!dropping,queued.isEmpty,events.isEmpty,!processing else { return }
        guard subtitle.isEmpty ? Date.now.timeIntervalSince(replySettledAt)>1.2:(replyShownAt>0 && now-replyShownAt>=ClawdCallPresentation.readingTime(subtitle)) else { return }
        assistantCommitting=true
        end(byAssistant:true)
    }
    private func publishDisplay() {
        if displayFrame != presentation.frame {
            if case .reply = presentation.content {
                trace("reply.first_display", revision: replyInputRevision)
                if case .reply = displayContent,displayMessageID == presentation.messageID {} else { replyShownAt=ProcessInfo.processInfo.systemUptime }
            }
            // The voice surface always follows the current display frame.
            // Only explicitly typed input and the matching Pi reply also go
            // to the message tab. A greeting, ambient observation, background
            // report or later speech can reuse the same input revision.
            if typedRevision == inputRevision {
                let id = presentation.messageID
                switch presentation.content {
                case .recognized(let value) where !screenAnnotationRecording:
                    if recentLines.last?.id != id && CompanionDialogue.eventLabel(value) == nil {
                        recentLines.append(.init(id: id, input: true, text: value))
                    }
                case .reply(let value) where textReplyRevision == inputRevision && replyInputRevision == inputRevision:
                    let next = ClawdCallLine(id: id, input: false, text: value)
                    if recentLines.last?.id == id { recentLines[recentLines.count - 1] = next }
                    else { recentLines.append(next) }
                default: break
                }
                if recentLines.count > 80 { recentLines.removeFirst() }
            }
            displayFrame=presentation.frame
        }
    }
    private func silenceVoice() {
        expressionCues=[];expressionCue=0
        characterSpeech.cancel(); characterSpeechEnd = 0; characterExpressions.removeAll()
        speech.stop();writer=ClawdTypewriter("");speechText="";finishVoiceAt = .infinity
        voiceEnded()
    }
    private func voiceEnded() {
        speaking = false
        guard reportedVoicePlaying else { return }
        reportedVoicePlaying = false
        // Playback is continuous across policy turns. Report the physical stop
        // in order so the next reply cannot inherit an already-silenced voice.
        send("voice_stopped", revision: replyInputRevision)
    }
    private func revealExpressions(through offset:Int) {
        guard active else { return }
        while expressionCue<expressionCues.count,expressionCues[expressionCue].at<=offset {
            expressionMotion.request(expressionCues[expressionCue].expression,at:ProcessInfo.processInfo.systemUptime)
            expressionCue += 1
        }
    }
    func end(error: String? = nil,byAssistant:Bool=false,releaseResources: Bool = true) {
        companionDictation.cancel()
        commitScreenAnnotationInput?(); commitScreenAnnotationInput = nil
        store.companionScreenAnnotation = nil; cancelScreenAnnotationCapture?()
        dismissScreenSelectionTranslation()
        screenShare.endCall();screenInitiative.reset();observingScreen=false
        guard active else { return }
        trace("call.end")
        trace(error != nil ? "call.end.error" : (byAssistant || assistantEnding) ? "call.end.assistant" : "call.end.local")
        retireReplyCapture()
        if releaseResources {
            tasks.endCall(lifetime:callLifetime,profile:callProfile)
            store.releaseCompanionLifetime(callLifetime, profile: callProfile)
        }
        let connected=phase == .connected && medium == .voice
        epoch = UUID(); phase = .ended; self.error=error;endedByAssistant=byAssistant || assistantEnding
        pendingPermissions=[];needsPermissionProjection=true
        replyFailure=nil;failedReplyPrompt=nil
        if endedByAssistant { store.recordCompanionCallEnd(target) }
        store.companionInCall=false
        duplexGraph?.endCallMusic()
        music.stop()
        typingInput=false
        inputActivity = .idle
        voice.cancel(); pendingQuestion = nil; microphoneHeldForQuestion = false
        followOn?.cancel();followOn=nil;timer?.invalidate();timer=nil
        events=[];queued=[];processing=false
        sendWhenConnected = false
        if inFlight,let row=store.companionConversation(target),row.turnID == ownedTurn,row.ownsReply { _ = store.cancelFromCompanion(session:target) }
        inFlight=false;replying=false;dropping=false;startingTurn=false
        silenceVoice()
        characterSpeech.stop()
        audio.finish(with:connected ? .callEnded:nil) { [duplexGraph] in duplexGraph?.finishCall() }
        policy.stop();onActivity?()
    }
    func stop() { end();policy.stop();music.stop() }
}

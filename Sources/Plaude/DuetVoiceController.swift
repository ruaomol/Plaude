import Foundation
import Combine
import PiKit

// A call is a projection of this Duet channel. Pi owns the turn, approvals
// and transcript. No second model session or Bot profile is involved.
@MainActor final class DuetVoiceController: ObservableObject {
    private unowned let store: AppStore
    let owner: String
    let lifetime = UUID().uuidString
    let channel: String
    private(set) var session: String?
    let voice: VoiceInput
    private let graph: ClawdAudioGraph?
    private let output: any BotVoiceOutput
    private var subscriptions = Set<AnyCancellable>()
    private var scheduled = false
    private var userID: String?
    private var spokenID: String?
    private(set) var inputRevision: UInt64 = 0
    private(set) var ending = false
    private var cursor = BotVoiceReplyCursor()
    private var pending: [String] = []
    private var sending = false
    private(set) var active = true
    @Published private(set) var started: Date?
    @Published private(set) var muted = false
    @Published private(set) var quiet = false
    @Published private(set) var decision = false
    @Published private(set) var receiving = false
    @Published private(set) var transcribing = false
    @Published private(set) var speaking = false
    @Published private(set) var working = false
    @Published private(set) var caption = ""
    @Published private(set) var outputLevel: Float = 0
    @Published private(set) var playbackError: String?
    @Published var captions = true
    @Published var floating = false
    let island = DuetCallPanel()

    init(store: AppStore, voice: VoiceInput? = nil, output: (any BotVoiceOutput)? = nil) {
        self.store = store
        owner = store.profile
        channel = store.dotChannel.id
        session = store.sessionID
        let graph = voice == nil || output == nil ? ClawdAudioGraph() : nil
        self.graph = graph
        self.voice = voice ?? VoiceInput(callGraph: graph)
        self.output = output ?? BotVoiceSpeech(graph: graph!)
    }

    var current: Bool {
        active && store.duetVoice === self && store.profile == owner && store.isConnected &&
            store.mode == .duet && store.page == .conversation && store.dotChannel.id == channel &&
            session == store.sessionID && !store.companionInCall && store.botVoice?.active != true && !store.hasActiveMobileCall
    }
    // Only the normal creation path can bind a previously empty channel.
    func bindNewSession(_ id: String) {
        if session == nil, current { session = id }
    }
    private var needsDecision: Bool {
        !store.permissions.isEmpty || !store.questions.isEmpty || store.hasBlockingDialog || store.activeQuestionPayload != nil
    }
    private var canListen: Bool { current && !ending && !muted && !needsDecision && !decision }

    func start() {
        guard current else { return }
        output.onSpeaking = { [weak self] value, _ in
            guard let self, self.current else { return }
            self.speaking = value
            if !value, self.ending { self.scheduleRefresh() }
        }
        output.onLevel = { [weak self] level in
            guard let self, self.active else { return }
            if abs(level - self.outputLevel) > 0.015 || level == 0 && self.outputLevel != 0 { self.outputLevel = level }
        }
        output.onError = { [weak self] message in
            guard let self, self.active else { return }
            self.playbackError = message
        }
        voice.$phase.sink { [weak self] phase in
            guard let self, self.active else { return }
            if phase == .listening, self.started == nil { self.started = .now }
            if phase == .idle { self.receiving = false; self.transcribing = false }
        }.store(in: &subscriptions)
        voice.onSpeechStart = { [weak self] in self?.beginSpeech() }
        voice.onEndpoint = { [weak self] in
            guard let self, self.canListen else { return }
            self.receiving = false
            self.transcribing = true
        }
        voice.onUtterance = { [weak self] in self?.receive($0) }
        store.objectWillChange.sink { [weak self] in self?.scheduleRefresh() }.store(in: &subscriptions)
        refresh()
        listen()
    }

    private func listen() {
        guard canListen, !voice.active else { return }
        voice.start(continuous: true) { [weak self] text in
            guard let self, self.canListen else { return }
            if !self.receiving && !self.transcribing { self.beginSpeech() }
            self.caption = text
        }
    }
    private func beginSpeech() {
        guard canListen else { return }
        inputRevision &+= 1
        stopSpeaking()
        // Only this call's own voice turn can be aborted. Typed channel work
        // and independently delegated tasks keep their original owners.
        if ownsSpeech(store.transcript.items.last(where: { $0.kind == .user })?.id), store.isRunning {
            store.cancel()
        }
        spokenID = nil
        userID = nil
        receiving = true
        transcribing = false
        caption = ""
    }
    private func receive(_ source: String) {
        guard canListen else { return }
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty && !receiving && !transcribing { beginSpeech() }
        receiving = false
        transcribing = false
        guard !text.isEmpty else { return }
        caption = text
        pending.append(text)
        scheduleRefresh()
    }
    // Coalesce AppStore's willChange notifications so identity and the last
    // token are read *after* the complete MainActor mutation.
    private func scheduleRefresh() {
        guard active, !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.refresh()
        }
    }
    private func refresh() {
        guard current else { end(); return }
        if !ending, needsDecision != decision {
            decision = needsDecision
            if decision {
                voice.cancel()
                stopSpeaking()
                userID = nil
                recoverPending()
            } else { listen() }
        }
        let running = store.isRunning || store.isSubmitting
        if working != running { working = running }
        guard !decision else { return }
        if let userID, !receiving && !transcribing {
            let items = store.transcript.items
            if let boundary = items.lastIndex(where: { $0.kind == .user }), items[boundary].id == userID {
                for item in items[(boundary + 1)...] where item.kind == .assistant {
                    let complete = item.id != items.last?.id || (!running && store.lastStopReason == "end_turn")
                    let chunks = cursor.take(id: item.id, text: item.text, complete: complete)
                    if item.id == items.last?.id, caption != item.text { caption = item.text }
                    if !quiet { for chunk in chunks { output.enqueue(chunk, speaker: "duet") } }
                }
            }
            if !running { self.userID = nil }
        }
        if ending {
            if !running && output.isDrained { end() }
            return
        }
        guard !sending, !pending.isEmpty, store.canSubmitDuetSpeech else { return }
        sending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.sending = false
            guard self.current, !self.needsDecision, self.store.canSubmitDuetSpeech, !self.pending.isEmpty else { return }
            let text = self.pending.removeFirst()
            if !self.pending.isEmpty { self.scheduleRefresh() }
            await self.store.submitDuetSpeech(text, from: self)
        }
    }
    func commitEnding(turn: String, revision: JSON) -> Bool {
        guard ownsSpeech(turn), !ending, !decision, !needsDecision, !receiving, !transcribing, pending.isEmpty,
              revision == .number(Double(inputRevision)) else { return false }
        ending = true
        voice.cancel()
        scheduleRefresh()
        return true
    }
    func ownsSpeech(_ id: String?) -> Bool {
        current && id != nil && spokenID == id
    }
    func admitted(_ id: String, spoken: Bool = false) {
        guard current, !decision, !ending else { return }
        stopSpeaking()
        cursor = BotVoiceReplyCursor()
        userID = id
        spokenID = spoken ? id : nil
    }
    func toggleMic() {
        guard current, !decision, !ending else { return }
        muted.toggle()
        if muted { voice.cancel() } else { listen() }
    }
    func toggleSpeaker() {
        guard current else { return }
        quiet.toggle()
        output.setMuted(quiet)
        if quiet { stopSpeaking() }
    }
    func retry() {
        guard current else { return }
        playbackError = nil
        muted = false
        listen()
    }
    private func stopSpeaking() {
        output.stop()
        speaking = false
        outputLevel = 0
    }
    private func recoverPending() {
        guard !pending.isEmpty else { return }
        store.retainDuetSpeech(pending.joined(separator: "\n"), owner: owner, channel: channel, session: session)
        pending.removeAll()
    }
    func end() {
        guard active else { return }
        if ownsSpeech(store.transcript.items.last(where: { $0.kind == .user })?.id), store.isRunning {
            store.cancel()
        }
        active = false
        store.revokeDuetDesktopTurn(self)
        subscriptions.removeAll()
        voice.cancel()
        stopSpeaking()
        graph?.finishCall()
        island.hide()
        recoverPending()
        if store.duetVoice === self { store.duetVoice = nil }
    }
}

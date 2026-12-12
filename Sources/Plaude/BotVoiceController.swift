import Foundation
import Combine
import PiKit

/// One main-window call. A native foreground lane keeps conversation responsive
/// while the canonical Bot Chat / hosted room owns durable background work.
@MainActor final class BotVoiceController: ObservableObject {
    enum Phase: String { case connecting, active, ended }
    struct Input: Identifiable { let id: String; let text: String; let revision: UInt64 }
    let target: BotVoiceTarget
    let owner: String
    let lifetime = UUID().uuidString
    let voice: VoiceInput
    lazy var surface = BotVoiceSurface.Coordinator()
    private let output: any BotVoiceOutput
    private let graph: ClawdAudioGraph?
    private unowned let store: AppStore
    @Published private(set) var phase = Phase.connecting
    @Published private(set) var startedAt: Date?
    @Published private(set) var endedAt: Date?
    @Published private(set) var muted = false
    @Published private(set) var speakerMuted = false
    @Published private(set) var speaking = false
    @Published private(set) var receiving = false
    @Published private(set) var transcribing = false
    @Published private(set) var working = false
    @Published private(set) var decision = false
    @Published private(set) var userCaption = ""
    @Published private(set) var caption = ""
    @Published private(set) var speakerID = ""
    @Published private(set) var captionSpeakerID = ""
    @Published private(set) var name = ""
    @Published private(set) var inputLevel: Float = 0
    @Published private(set) var outputLevel: Float = 0
    @Published private(set) var members: [BotCoworker] = []
    @Published private(set) var pending: [Input] = []
    @Published private(set) var error: String?
    private(set) var foregroundSession: String?
    private var preparing = false
    private var submittedRevision: UInt64 = 0
    private var silencedRevision: UInt64?
    private var cursor = BotVoiceReplyCursor()
    private var archivedReplyText: [String: String] = [:]
    private var processedReplies: [String: BotVoiceReply] = [:]
    private var visibleReplyText: [String: String] = [:]
    private var subscriptions = Set<AnyCancellable>()
    private var refreshScheduled = false, submitting = false, heldForDecision = false
    private var lastFailure = false
    private var submittingID: String?
    private(set) var inputRevision: UInt64 = 0
    private(set) var ending = false
    private var firstToken = false, firstAudio = false, firstDisplay = false
    var active: Bool { phase != .ended }
    var groupCall: Bool { if case .room = target { return true }; return false }
    // Captions and the last audio callback may outlive playback. A room's
    // portrait represents its members until a verified member is audibly speaking.
    var avatarSpeakerID: String {
        guard active, speaking, !speakerMuted, !receiving, !transcribing,
              members.contains(where: { $0.id == speakerID }) else { return "" }
        return speakerID
    }
    var avatarState: String {
        if error != nil { return "error" }
        if phase == .ended { return "idle" }
        if phase == .connecting { return "listening" }
        if receiving { return "listening" }
        if transcribing { return "transcribing" }
        if speaking { return "speaking" }
        if decision { return "approval" }
        if working { return "working" }
        return muted ? "muted" : "listening"
    }
    init(store: AppStore, target: BotVoiceTarget, voice: VoiceInput? = nil, output: (any BotVoiceOutput)? = nil) {
        self.store = store; self.target = target; owner = store.profile
        let graph = voice == nil && output == nil ? ClawdAudioGraph() : nil
        self.graph = graph; self.voice = voice ?? VoiceInput(callGraph: graph)
        self.output = output ?? BotVoiceSpeech(graph: graph ?? ClawdAudioGraph())
        let snapshot = store.botVoiceSnapshot(target, owner: owner)
        name = snapshot.name; members = snapshot.members; lastFailure = snapshot.failed
        self.output.onSpeaking = { [weak self] speaking, speaker in
            guard let self, self.active else { return }
            if self.speaking != speaking { self.speaking = speaking }
            if speaking, !self.firstAudio { self.firstAudio = true; self.trace("bot.audio.scheduled") }
            if speaking, self.speakerID != speaker { self.speakerID = speaker }
            if !speaking { self.scheduleRefresh() }
        }
        self.output.onLevel = { [weak self] level in
            guard let self, self.active, abs(self.outputLevel - level) > 0.015 || level == 0 && self.outputLevel != 0 else { return }
            self.outputLevel = level
        }
        self.output.onError = { [weak self] message in if self?.active == true { self?.error = message } }
        store.objectWillChange.sink { [weak self] in self?.scheduleRefresh() }.store(in: &subscriptions)
        self.voice.$phase.sink { [weak self] phase in
            guard let self, self.active else { return }
            if phase == .listening, self.phase == .connecting {
                self.phase = .active; self.startedAt = .now
                self.store.activateBotVoiceRecord(self, at: self.startedAt!)
                self.trace("bot.audio.ready")
            }
        }.store(in: &subscriptions)
        self.voice.$level.sink { [weak self] level in
            guard let self, self.active else { return }
            let value = min(1, max(0, level * 10))
            if abs(self.inputLevel - value) > 0.015 || value == 0 && self.inputLevel != 0 { self.inputLevel = value }
        }.store(in: &subscriptions)
        self.voice.$error.sink { [weak self] message in
            guard let self, self.active, let message else { return }
            self.error = message; self.receiving = false; self.transcribing = false
        }.store(in: &subscriptions)
    }
    func start() { store.beginBotVoiceRecord(self); prepare(); refresh(); if active { listen() } }
    private func prepare() {
        guard active, foregroundSession == nil, !preparing else { return }
        preparing = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.preparing = false }
            do {
                self.foregroundSession = try await self.store.prepareBotVoice(self)
                self.trace("bot.foreground.ready"); self.refresh()
            } catch {
                guard self.active, !(error is CancellationError) else { return }
                self.error = error.localizedDescription
            }
        }
    }
    private func listen() {
        guard active, !ending, !muted, !heldForDecision, !voice.active else { return }
        voice.onSpeechStart = { [weak self] in self?.speechStarted() }
        voice.onEndpoint = { [weak self] in
            guard let self, self.active, !self.ending, !self.muted, !self.heldForDecision else { return }
            if !self.receiving && !self.transcribing { self.speechStarted() }
            self.receiving = false; self.transcribing = true; self.trace("speech.endpoint")
        }
        voice.onUtterance = { [weak self] text in self?.receive(text) }
        voice.start(continuous: true) { [weak self] text in
            guard let self, self.active, !self.ending, !self.muted, !self.heldForDecision else { return }
            if self.userCaption != text { self.userCaption = text }
        }
    }
    func commitEnding(revision: JSON) -> Bool {
        guard phase == .active, !ending, !heldForDecision, !receiving, !transcribing,
              pending.isEmpty, submittedRevision == inputRevision,
              revision == .number(Double(inputRevision)) else { return false }
        ending = true
        voice.cancel()
        scheduleRefresh()
        return true
    }
    func speechStarted() {
        guard active, !ending, !muted, !heldForDecision else { return }
        // An acoustic range can resume while an earlier range is finalizing.
        // The recognizer will still deliver one utterance for both ranges.
        if receiving || transcribing {
            receiving = true; transcribing = false
            return
        }
        inputRevision &+= 1; firstToken = false; firstAudio = false; firstDisplay = false
        stopPlayback(); receiving = true; caption = ""; captionSpeakerID = ""
        cancelForegroundReply()
        trace("speech.start")
    }
    private func cancelForegroundReply() {
        // Interrupt only the conversational lane. Native canonical/room work
        // stays admitted and a correction can be dispatched while it runs.
        if let session = foregroundSession, store.cancelFromCompanion(session: session) { trace("native.cancel_requested") }
    }
    func receive(_ text: String) {
        guard active, !ending, !muted, !heldForDecision else { return }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, !receiving, !transcribing { speechStarted() }
        receiving = false; transcribing = false
        guard !text.isEmpty else { return }
        trace("speech.final"); userCaption = text; error = nil
        pending.append(.init(id: UUID().uuidString, text: text, revision: inputRevision)); flushInput()
    }
    func retry() {
        guard active else { return }; error = nil; voice.error = nil
        prepare(); listen(); flushInput()
    }
    func discard(_ id: String) { pending.removeAll { $0.id == id } }
    func toggleMute() {
        guard active, !ending else { return }; muted.toggle()
        if muted { voice.cancel(); receiving = false; transcribing = false; inputLevel = 0 }
        else { listen() }
    }
    func toggleSpeaker() {
        guard active else { return }; speakerMuted.toggle(); output.setMuted(speakerMuted)
        if speakerMuted { speaking = false; outputLevel = 0 }
    }
    func interruptPlayback() {
        silencedRevision = submittedRevision
        stopPlayback()
    }
    func stopPlayback() { output.stop(); speaking = false; outputLevel = 0 }
    func end() {
        guard active else { return }
        phase = .ended; endedAt = .now
        voice.cancel(); output.stop(); graph?.finishCall()
        receiving = false; transcribing = false; speaking = false; inputLevel = 0; outputLevel = 0
        subscriptions.removeAll()
        // Ending a Bot call ends audio, not the already-authorized colleague
        // work. Keep unsubmitted speech in AppStore's existing per-target draft.
        let unsent = pending.filter { $0.id != submittingID }
        if !unsent.isEmpty {
            store.retainBotVoiceInput(unsent.map(\.text).joined(separator: "\n"), target: target, owner: owner)
        }
        pending = pending.filter { $0.id == submittingID }
        store.endBotVoiceForeground(self)
        store.botVoiceDidEnd(self)
    }
    private func scheduleRefresh() {
        guard active, !refreshScheduled else { return }; refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }; self.refreshScheduled = false; self.refresh()
        }
    }
    func visibleTranscript() -> [[String: Any]] {
        let transcript = store.botVoiceTranscript(self)
        guard active else { return transcript }
        return transcript.compactMap { line in
            guard line["speaker"] as? String == "assistant" else { return line }
            guard let id = line["id"] as? String, let text = visibleReplyText[id] else { return nil }
            guard line["text"] as? String != text else { return line }
            var line = line; line["text"] = text
            return line
        }
    }
    func refresh() {
        guard active else { return }
        let snapshot = store.botVoiceSnapshot(target, owner: owner)
        guard snapshot.valid, !store.companionInCall else { end(); return }
        if name != snapshot.name { name = snapshot.name }
        if members != snapshot.members { members = snapshot.members }
        if working != snapshot.busy { working = snapshot.busy }
        let foreground = foregroundSession.map { store.botVoiceForegroundSnapshot($0, speaker: snapshot.members.first?.id ?? "") } ?? BotVoiceSnapshot()
        if decision != snapshot.decision { decision = snapshot.decision }
        if foreground.decision, !heldForDecision {
            heldForDecision = true; voice.cancel(); stopPlayback(); receiving = false; transcribing = false; inputLevel = 0
        } else if !foreground.decision, heldForDecision { heldForDecision = false; listen() }
        let ownsReply = submittedRevision == inputRevision
        if ownsReply, foreground.failed, !lastFailure { error = InterfaceLanguage.text("这轮工作未完成，请在聊天中查看并重试。", locale: store.interfaceLocale); stopPlayback() }
        lastFailure = foreground.failed
        let canPresent = ownsReply && silencedRevision != submittedRevision && !receiving && !transcribing && pending.isEmpty
        if canPresent, let latest = foreground.replies.last, visibleReplyText[latest.id] != latest.text {
            if !latest.text.isEmpty, !firstToken { firstToken = true; trace("pi.firstToken") }
            caption = latest.text; captionSpeakerID = latest.speaker; trace("bot.caption")
        }
        var changedReplies = false
        for reply in foreground.replies {
            if archivedReplyText.updateValue(reply.text, forKey: reply.id) != reply.text { changedReplies = true }
            guard canPresent, processedReplies[reply.id] != reply else { continue }
            processedReplies[reply.id] = reply
            visibleReplyText[reply.id] = reply.text
            let sentences = cursor.take(id: reply.id, text: reply.text, complete: reply.complete)
            for sentence in sentences { output.enqueue(sentence, speaker: reply.speaker) }
        }
        if let session = foregroundSession {
            if changedReplies { store.syncBotVoiceForeground(self, session: session) }
            if ownsReply, !foreground.busy, !receiving, !transcribing,
               pending.isEmpty, output.isDrained, ending || store.botVoiceShouldEnd(session) { end(); return }
        }
        flushInput()
    }
    private func flushInput() {
        guard active, error == nil, !submitting, !receiving, !transcribing,
              let input = pending.first else { return }
        guard store.botVoiceSnapshot(target, owner: owner).valid, let session = foregroundSession else { return }
        let foreground = store.botVoiceForegroundSnapshot(session, speaker: speakerID)
        guard foreground.valid, !foreground.busy, !foreground.decision else { return }
        let admissionRevision = inputRevision
        submitting = true; submittingID = input.id
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.submitting = false; self.submittingID = nil; self.scheduleRefresh() }
            guard self.active else {
                self.store.retainBotVoiceInput(input.text, target: self.target, owner: self.owner)
                self.pending.removeAll { $0.id == input.id }; return
            }
            do {
                self.trace("bot.input.submit")
                try await self.store.submitBotVoiceInput(input.text, revision: input.revision, target: self.target, owner: self.owner, lifetime: self.lifetime)
                // A hangup during native admission must not cause a retry to
                // duplicate work which the native owner already accepted.
                self.pending.removeAll { $0.id == input.id }
                guard self.active else { return }
                self.submittedRevision = input.revision
                self.archivedReplyText.removeAll(keepingCapacity: true)
                self.processedReplies.removeAll(keepingCapacity: true)
                self.cursor = BotVoiceReplyCursor()
                if self.inputRevision != admissionRevision { self.cancelForegroundReply() }
            } catch {
                guard self.active else {
                    self.store.retainBotVoiceInput(input.text, target: self.target, owner: self.owner)
                    self.pending.removeAll { $0.id == input.id }; return
                }
                self.error = error.localizedDescription
            }
        }
    }
    func displayed(revision: UInt64) {
        guard active, revision == inputRevision, !firstDisplay else { return }
        firstDisplay = true; trace("display.first")
    }
    private func trace(_ event: String) { CallLatencyTrace.shared.record(event, call: lifetime, revision: inputRevision) }
}

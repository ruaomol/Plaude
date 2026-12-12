import AppKit
import PiKit

/// One owner arbitrates activity, dialogue, decisions and local gestures.
/// AppStore is the only source of task/approval state; local reactions never
/// send a prompt or interrupt a real coding turn.
@MainActor final class ClawdPerformanceDirector {
    let bubble = ClawdBubbleWindow()
    let audio: ClawdAudio
    private let preferences: InterfacePreferences
    private let phonemizer = ClawdPhonemizer()
    private var streams: [String: ClawdReplyStream] = [:]
    private var foreground = ""
    private var observedTurns = Set<String>()
    private var speakingTurns: [String:String] = [:]
    private var mutedTurns = Set<String>()
    private var unfinishedSoundTurns = Set<String>()
    private var pendingCompletionSound:String?
    private var currentRows: [ClawdConversation] = []
    private var turn = ""
    private let playback=ClawdReplyPlayback()
    var dialogueSession:String? { playback.session }
    private var spoken:ClawdBubbleContent? { playback.active }
    private let speech:ClawdSpeechPlayback
    private let characterSpeech = CompanionCharacterSpeech(enableCoreML: false)
    private var desktopCharacter: CompanionCallCharacter?
    private var characterSpeechEnd = 0.0
    private var characterReplyCursor = BotVoiceReplyCursor()
    private var characterSpeechUnavailable = false
    private var beginAt = 0.0
    private var finishAt = Double.infinity
    private var frameTimer: Timer?
    private var lastFrame = ProcessInfo.processInfo.systemUptime
    private var decision: ClawdBubbleContent?
    private var reaction: (ClawdBubbleContent, Double)?
    private var delivery: (ClawdBubbleContent, Double)?
    private var deliverySeen: [String:String] = [:]
    private var knownDelivered: [String:LocalArtifact] = [:]
    private var wantedStatus: ClawdBubbleContent?
    private var shownStatus: ClawdBubbleContent?
    private var statusSince = 0.0
    private var statusShownAt = 0.0
    private var statusFadeAt: Double?
    private var lastDecision = ""
    private var lastPhase: DesktopClawdPhase = .idle
    private(set) var previewAudio: ClawdAudio?
    private var previewTask: Task<Void, Never>?
    private var previewVoice:Bool?
    private let dryRun:Bool?
    private var sequence = 0
    private var allowed = false
    private var entryVisible = false
    private var entryBlocksReplies:Bool { entryVisible && !bubble.acceptsDialogueReplies }
    private var blocked = false
    private var reduced = false
    private var daydreamAllowed = false
    private var crab = CGRect.zero
    private var canonicalBodyWidth: CGFloat?
    private var screen = CGRect.zero
    private weak var owner: NSWindow?
    var onSpeechPulse: (() -> Void)?
    var onOpenConversation: ((String) -> Void)?
    var onThoughtPop:(() -> Void)?
    var holdsMotion: Bool {
        decision != nil || playback.isReading || playback.hasQueued || reaction != nil || delivery != nil ||
        characterSpeech.pending || characterSpeechEnd > now
    }
    var isSpeaking: Bool { playback.isReading }
    private(set) var lastPresentedID = ""

    init(store: AppStore, preferences: InterfacePreferences, dryRun: Bool? = nil) {
        self.preferences=preferences
        self.dryRun=dryRun
        audio=ClawdAudio(preferences:preferences,dryRun:dryRun)
        speech=ClawdSpeechPlayback(audio:audio,preferences:preferences)
        speech.onBabble = { [weak self] in guard let self,!self.reduced else { return };self.onSpeechPulse?() }
        characterSpeech.onPCM = { [weak self] samples, _ in self?.playCharacterPCM(samples) }
        characterSpeech.onFailure = { [weak self] in self?.characterSpeechUnavailable = true }
        audio.onVoiceUnit = { [weak self] in
            guard let self, self.allowed, !self.blocked, !self.reduced else { return }; self.onSpeechPulse?()
        }
        bubble.model.sound = { [weak self] cue in self?.audio.cue(cue) }
        bubble.model.popThought = { [weak self] in
            guard let self,self.bubble.popThought() else { return }
            self.reaction=nil;self.audio.cue(.pop);self.onThoughtPop?()
        }
        bubble.onWillInteract = { [weak self] in self?.cancelSpeech(); self?.playback.clearRetained(); self?.reaction = nil }
        bubble.onDismissNarrative = { [weak self] in self?.playback.clearRetained() }
        bubble.model.stopGeneration = { [weak self, weak store] session in
            guard let self,let store,let row=self.currentRows.first(where: { $0.id == session }),row.ownsReply,row.running else { return }
            guard store.cancelFromCompanion(session:session) else { return }
            self.stopReplyPresentation(session:session)
        }
        bubble.model.openDelivery = { [weak self] files in
            guard let self, self.allowed else { return }
            let actual = files.compactMap { self.knownDelivered[$0.id] }
            guard !actual.isEmpty else { return }
            self.delivery = nil; self.bubble.showArtifacts(actual)
        }
        bubble.model.answer = { [weak self, weak store] content, index, answer in
            guard let self, let store, self.allowed, self.decision?.id == content.id else { return }
            if let request = content.permission, let index {
                let choices = PermissionPrompt(request.params).options
                guard choices.indices.contains(index) else { return }
                store.resolveFromCompanion(session: content.session, requestID: request.id, optionID: choices[index].id)
            } else if let question = content.question {
                store.answerFromCompanion(session: content.session, requestID: question.id, answer: answer)
            } else { return }
            self.audio.cue(.select)
        }
        bubble.model.openConversation = { [weak self] in guard let self, let session = self.decision?.session else { return }; self.onOpenConversation?(session) }
    }

    /// Select the voice used by ordinary desktop-pet replies. A nil selection
    /// retains the native Small C phoneme bank.
    func setCharacter(_ selected: CompanionCallCharacter?) {
        guard desktopCharacter != selected else { return }
        desktopCharacter = selected
        characterReplyCursor = BotVoiceReplyCursor()
        characterSpeechEnd = 0
        characterSpeechUnavailable = false
        finishAt = .infinity
        characterSpeech.stop()
        speech.stop()
        audio.stopVoice()
        if let selected { characterSpeech.warm(selected) }
        else { speech.warmUp() }
    }

    func stopReplyPresentation(session:String) {
        guard let row=currentRows.first(where: { $0.id == session }) else { return }
        mutedTurns.insert(row.id+"|"+row.turnID)
        unfinishedSoundTurns.remove(row.id+"|"+row.turnID);pendingCompletionSound=nil
        playback.stopReading();speech.stop();frameTimer?.invalidate();frameTimer=nil
        step(0)
    }
    func beginDialogue(session:String) {
        playback.begin(session:session)
        if shownStatus?.session == session,shownStatus?.icon == .done { shownStatus=nil;wantedStatus=nil;statusFadeAt=nil }
    }
    func acceptTurn(session:String,turnID:String) {
        guard !turnID.isEmpty else { return }
        beginDialogue(session:session)
        speakingTurns[session]=turnID;observedTurns.insert(session+"|"+turnID)
        unfinishedSoundTurns.insert(session+"|"+turnID);pendingCompletionSound=nil
        streams[session]=ClawdReplyStream()
    }
    func endDialogue() { speakingTurns=[:];unfinishedSoundTurns=[];playback.end();cancelSpeech();bubble.clearNarrative() }
    // An explicit opening can precede the next activity projection. Synchronize
    // output eligibility before its UI cue, without starting another sound path.
    func prepareInteractionAudio(visible:Bool) { audio.setShown(visible) }
    func updateAnchor(frame: CGRect, screen: CGRect, owner: NSWindow, reduced: Bool, bodyWidth: CGFloat?) {
        crab=frame;canonicalBodyWidth=bodyWidth;self.screen=screen;self.owner=owner
        if allowed { bubble.anchor(to:frame,screen:screen,owner:owner,reduced:reduced,bodyWidth:bodyWidth) }
    }

    func update(rows: [ClawdConversation], dominant: DesktopClawdActivity, phase: DesktopClawdPhase,
                frame: CGRect, screen: CGRect, owner: NSWindow, visible: Bool,
                dragging: Bool, menu: Bool, entry: Bool, typing: Bool, reduced: Bool, bodyWidth: CGFloat? = nil) {
        crab = frame; canonicalBodyWidth = bodyWidth; self.screen = screen; self.owner = owner; self.reduced = reduced
        if visible { bubble.anchor(to: frame, screen: screen, owner: owner, reduced: reduced, bodyWidth: canonicalBodyWidth) }
        entryVisible = entry; blocked = dragging || menu
        let wasAllowed = allowed; allowed = visible
        daydreamAllowed = ClawdDaydream.allowed(visible: visible,phase: phase,busy: rows.contains { $0.running || !$0.permissions.isEmpty || $0.questionRequest != nil },interacting: dragging || menu || entry,typing: typing)
        if !daydreamAllowed, reaction?.0.dream != nil { reaction = nil }
        audio.setShown(visible);audio.setVoiceEnabled(!typing)
        let current = rows.first { $0.id == dialogueSession } ?? rows.first
        currentRows=rows
        let blocksReply=typing && !bubble.acceptsDialogueReplies
        let previousTurn = turn
        if foreground != current?.id || turn != current?.turnID {
            cancelSpeech(); playback.clearRetained(); reaction = nil; delivery = nil
            foreground = current?.id ?? ""; turn = current?.turnID ?? ""
        }
        knownDelivered = Dictionary(rows.flatMap(\.deliverables).map { ($0.id,$0) },uniquingKeysWith: { _,last in last })
        if let pending = delivery, !pending.0.deliverables.contains(where: { knownDelivered[$0.id] != nil }) { delivery = nil }
        for row in rows {
            var stream = streams[row.id] ?? ClawdReplyStream()
            let ownedKey=row.id+"|"+row.turnID
            let newlyOwned=row.ownsReply && observedTurns.insert(ownedKey).inserted
            let freshSession = visible && wasAllowed && row.id == foreground && !row.turnID.isEmpty && row.turnID != previousTurn && (row.running || row.activity.phase == .attention)
            if newlyOwned,visible,row.id == dialogueSession,!blocksReply {
                speakingTurns[row.id]=row.turnID
                stream=ClawdReplyStream()
                if row.running { unfinishedSoundTurns.insert(ownedKey) }
            }
            let shouldSpeak=row.ownsReply && speakingTurns[row.id] == row.turnID && row.id == dialogueSession && !mutedTurns.contains(ownedKey)
            if !shouldSpeak {
                // Navigation/history has no speech event. Do not even format
                // its potentially huge transcript just to discard it.
                streams.removeValue(forKey:row.id)
            } else if !visible || row.id != foreground || blocksReply || row.cancelled {
                stream.prime(id: row.replyID, text: row.reply)
            } else {
                let parts = stream.consume(id: row.replyID, text: row.reply, running: row.running)
                for part in parts {
                    if playback.append(part,row:row,metrics:bubble.model.metrics) {
                        if desktopCharacter == nil, let text=spoken?.text { speech.append(text) }
                        finishAt = .infinity
                    }
                }
                if let selected = desktopCharacter, !characterSpeechUnavailable,
                   preferences.clawdSounds, preferences.clawdVoice,
                   preferences.clawdSoundVolume > 0 {
                    for phrase in characterReplyCursor.take(id: row.replyID, text: row.reply, complete: !row.running) {
                        characterSpeech.enqueue(phrase, character: selected, expression: .neutral)
                    }
                }
            }
            if shouldSpeak { streams[row.id] = stream }
            if shouldSpeak,!row.running,desktopCharacter == nil { speech.finish() }
            if playback.generation(session:row.id,running:row.running) { finishAt = .infinity }
            // A terminal snapshot alone is not a new completion event. Only a
            // submitted/observed live turn may finish, once, after its output.
            if !row.running,unfinishedSoundTurns.remove(ownedKey) != nil,
               shouldSpeak,visible,!blocked,!row.cancelled,row.activity.phase != .error,
               row.permissions.isEmpty,row.questionRequest == nil,!row.reply.isEmpty {
                pendingCompletionSound=ownedKey
            }
            let revision = row.turnID + ":" + row.deliverables.map(\.revision).joined(separator:"|")
            if visible, wasAllowed, (deliverySeen[row.id] != nil || freshSession), deliverySeen[row.id] != revision,
               row.deliveryReady, !row.running, !row.cancelled, !row.deliverables.isEmpty {
                delivery = (.init(id:"delivery:\(row.id):\(revision)",kind:.delivery,text:"",session:row.id,deliverables:row.deliverables),now+45)
                reaction = nil
            }
            deliverySeen[row.id] = revision
        }
        // Do not retain large histories when sessions leave the projection.
        let liveIDs = Set(rows.map(\.id)); streams = streams.filter { liveIDs.contains($0.key) }; deliverySeen = deliverySeen.filter { liveIDs.contains($0.key) }
        let liveTurns=Set(rows.map { $0.id+"|"+$0.turnID });unfinishedSoundTurns.formIntersection(liveTurns)
        guard visible else { hide(); lastPhase = phase; return }
        if current?.cancelled == true || blocksReply { cancelSpeech() }
        decision = decisionContent(rows.first { $0.id == dominant.sessionID })
        bubble.updatePendingDecision(decision)
        if let decision {
            if lastDecision != decision.id { if !bubble.acceptsDialogueReplies { cancelSpeech() };reaction = nil;audio.cue(.attention);lastDecision = decision.id }
            if !dragging, bubble.isMenuPresented { blocked = false }
        } else { lastDecision = "" }
        if phase != lastPhase {
            if phase == .attention,dominant.sessionID != dialogueSession { audio.cue(.happy) }
            if phase == .error { audio.cue(.attention) }
            lastPhase = phase
        }
        let statusActivity = current?.ownsReply == true && current?.running == true ? current!.activity : dominant
        let next = preferences.clawdStatusBubbles ? statusContent(statusActivity, phase: statusActivity.phase) : nil
        if wantedStatus?.icon != next?.icon { statusSince = now }
        wantedStatus = next
        if blocked { cancelSpeech(); bubble.clearNarrative(); return }
        step(0)
    }
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func decisionContent(_ row: ClawdConversation?) -> ClawdBubbleContent? {
        guard let row else { return nil }
        if let request = row.permissions.first {
            let prompt = PermissionPrompt(request.params)
            return .init(id: "permission:\(row.id):\(request.id)", kind: .decision, text: InterfaceLanguage.text(prompt.title), icon: .decision,
                         detail: prompt.detail, choices: prompt.options.map { InterfaceLanguage.text($0.label) }, session: row.id, permission: request)
        }
        if let q = row.questionRequest {
            return .init(id: "question:\(row.id):\(q.id)", kind: .decision, text: q.message, icon: .decision,
                         choices: q.choices, multiple: q.multiple, ownAnswer: true, session: row.id, question: q)
        }
        return nil
    }
    private func statusContent(_ activity: DesktopClawdActivity, phase: DesktopClawdPhase) -> ClawdBubbleContent? {
        let icon: ClawdWorkKind
        let text: String
        switch phase {
        case .thinking: icon = .think; text = ""
        case .working:
            icon = activity.workKind ?? .execute
            text = [.read: "正在读取", .search: "正在查找", .write: "正在修改", .execute: "正在工作"][icon] ?? "正在工作"
        case .juggling: icon = .delegate; text = "正在协调 \(max(1, activity.subagents)) 个子任务"
        case .sweeping: icon = .context; text = "正在整理上下文"
        case .carrying: icon = .workspace; text = "正在准备工作区"
        case .attention:
            guard activity.sessionID != dialogueSession else { return nil }
            icon = .done; text = "任务完成"
        case .notification: icon = .decision; text = "等待你的确认"
        case .error: icon = .error; text = "任务遇到了问题"
        default: return nil
        }
        let label = InterfaceLanguage.text(text) + ((activity.detail?.isEmpty == false && phase == .working) ? " · " + (activity.detail ?? "") : "")
        return .init(id: "status:\(activity.sessionID):\(icon.rawValue)", kind: .status, text: label, icon: icon, session: activity.sessionID)
    }
    @discardableResult func daydream(_ dream: ClawdDaydream, duration: Double = 5, playSound:Bool = true) -> Bool {
        guard allowed, daydreamAllowed, decision == nil, spoken == nil, playback.retained == nil, !playback.hasQueued, delivery == nil, !blocked, !entryVisible else { return false }
        sequence += 1
        reaction = (.init(id:"dream:\(sequence):\(dream.rawValue)",kind:.daydream,text:"",dream:dream), now+duration)
        // The pose owns dance/bubble/sleep sounds; the bubble only opens once.
        if playSound { audio.cue(dream == .treasure || dream == .stars ? .sparkle:.pop) }
        step(0); return true
    }
    func react(_ kind: String, busy: Bool) {
        guard !busy else { return }
        daydream(kind == "pet" || kind == "land" ? .stars : .bubbles,duration: 3.5,playSound:false)
    }
    func cue(_ cue: ClawdSoundCue, value: Int = 0) { audio.cue(cue, value: value) }
    func interrupt() { cancelSpeech(); playback.clearRetained(); reaction = nil; bubble.clearNarrative() }
    func preview() {
        stopPreview()
        guard preferences.clawdSounds else { return }
        let sound = ClawdAudio(preferences:preferences,dryRun:dryRun)
        previewAudio=sound;previewVoice=preferences.clawdVoice;sound.setShown(true)
        // Effects-only mode must audition an actual effect, independent of the
        // voice bank and the pet's visibility/movement preference.
        sound.cue(preferences.clawdVoice ? .pop:.happy)
        finishPreview(sound,after:1.5)
        guard preferences.clawdVoice else { return }
        phonemizer.units(InterfaceLanguage.text("你好，我是 Clawd。"), language: InterfaceLanguage.current.hasPrefix("en") ? "en" : InterfaceLanguage.current.hasPrefix("ja") ? "ja" : "zh") { [weak self, weak sound] units in
            guard let self,let sound,self.previewAudio === sound,self.preferences.clawdSounds,self.preferences.clawdVoice else { return }
            var clock = ClawdVoiceClock(); clock.reset(self.now)
            for unit in units {
                let length = sound.length(of: unit)
                if let time = clock.place(now: self.now + 0.12, weak: false, final: true, rate: ClawdVoiceTempo.rate(self.preferences.clawdVoiceRate,language:unit.language), length: length) { sound.voice(unit, at: time) }
            }
            self.finishPreview(sound,after:max(1,clock.end-self.now+0.2))
        }
    }
    func refreshSoundPreview() {
        guard let previewAudio else { return }
        guard preferences.clawdSounds,previewVoice == preferences.clawdVoice else { stopPreview();return }
        previewAudio.setShown(true)
    }
    private func finishPreview(_ sound:ClawdAudio,after duration:Double) {
        previewTask?.cancel()
        previewTask=Task { @MainActor [weak self,weak sound] in
            try? await Task.sleep(for:.seconds(duration))
            guard !Task.isCancelled,let self,let sound,self.previewAudio === sound else { return }
            self.stopPreview()
        }
    }
    private func stopPreview() {
        previewTask?.cancel();previewTask=nil;previewAudio?.setShown(false);previewAudio=nil;previewVoice=nil
    }
    private func start(_ content: ClawdBubbleContent) {
        if desktopCharacter == nil { speech.begin(content.text) }
        beginAt=now+0.02;finishAt = .infinity
        lastFrame=now
        if frameTimer == nil {
            let t=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in MainActor.assumeIsolated {
                guard let self else { return };let n=self.now
                self.step(min(0.1,n-self.lastFrame));self.lastFrame=n
            } }
            t.tolerance=0.001;RunLoop.main.add(t,forMode:.common);frameTimer=t
        }
    }
    private func step(_ dt: Double) {
        let preview = spoken?.id.hasPrefix("preview:") == true
        guard (allowed && !blocked) || preview else { return }
        if reaction?.1 ?? .infinity < now { reaction = nil }
        if delivery?.1 ?? .infinity < now { delivery = nil }
        if entryBlocksReplies, decision == nil { bubble.clearNarrative(); return }
        if spoken == nil,decision == nil,let next=playback.startNext() { start(next) }
        if let spoken, now >= beginAt {
            // Reduce Motion keeps the surface still; the speech clock retains
            // its cadence without an animated character-by-character display.
            let range = playback.advance(dt,speed:preferences.clawdBubbleSpeed)
            if desktopCharacter == nil { speech.reveal(range) }
            if playback.writer.finished,(!spoken.streaming || playback.hasQueued),finishAt == .infinity {
                let hold = !playback.hasQueued ? 1.2+Double(spoken.text.count)*0.025:0.18
                let voiceEnd = desktopCharacter == nil ? speech.end : characterSpeechEnd
                finishAt=max(now+hold/preferences.clawdBubbleSpeed,min(now+0.3,voiceEnd+0.05))
            }
            let characterAudioPending = desktopCharacter != nil && (characterSpeech.pending || characterSpeechEnd > now)
            if now >= finishAt && !characterAudioPending {
                playback.finishPage();speech.stop()
                if let next=playback.startNext() { start(next) }
                else { frameTimer?.invalidate();frameTimer=nil }
                if preview { audio.setShown(allowed) }
            }
        }
        if pendingCompletionSound != nil,!playback.isReading,!playback.hasQueued {
            pendingCompletionSound=nil;audio.cue(.happy)
        }
        if let decision,!bubble.acceptsDialogueReplies { present(decision, text: decision.text); return }
        if let spoken {
            if !entryBlocksReplies && !preview { present(spoken, text: reduced ? spoken.text : playback.writer.visible) } else { bubble.clearNarrative() }
            return
        }
        if let retained=playback.retained { present(retained,text:retained.text);return }
        if let delivery { present(delivery.0,text:""); return }
        if let reaction { if !entryVisible { present(reaction.0, text: reaction.0.text) }; return }
        guard !entryVisible else { bubble.clearNarrative(); return }
        let wanted = wantedStatus
        if wanted?.icon == .think, now-statusSince < 0.6 { return }
        if shownStatus?.id == wanted?.id, let wanted {
            shownStatus = wanted; statusFadeAt = nil
        } else if shownStatus == nil || now-statusShownAt >= 1.2 || wanted?.icon == .error {
            if let wanted { shownStatus = wanted; statusShownAt = now; statusFadeAt = nil }
            else if shownStatus != nil, statusFadeAt == nil { statusFadeAt = now }
        }
        if let fade = statusFadeAt {
            if now-fade >= 0.2 { shownStatus = nil; statusFadeAt = nil; bubble.clearNarrative() }
            else { bubble.alphaValue = CGFloat(max(0, 1-(now-fade)/0.2)) }
        } else if let shownStatus { present(shownStatus, text: shownStatus.text) }
        else { bubble.clearNarrative() }
    }
    private func present(_ content: ClawdBubbleContent, text: String) {
        guard allowed, let owner else { return }
        lastPresentedID = content.id
        bubble.alphaValue = 1
        var shown = content
        var revealed=text
        if content.kind == .reply { shown.canReply=true }
        if let row=currentRows.first(where: { $0.id == content.session }) {
            if row.ownsReply {
                shown.streaming=row.running;shown.cancelling=row.cancelling
                if content.kind == .status { shown.canReply=row.running }
            }
            if content.kind == .reply {
                // A notification's lifetime does not own delivered files.
                // Opening/closing it must not erase the reply's file cards.
                shown.deliverables=row.deliverables
                shown.text=ClawdReplyText.display(content.text,files:row.deliverables)
                revealed=ClawdReplyText.display(text,files:row.deliverables)
            }
        }
        bubble.present(shown, revealed: revealed, near: crab, screen: screen, owner: owner, reduced: reduced, bodyWidth: canonicalBodyWidth)
    }
    private func cancelSpeech() {
        pendingCompletionSound=nil
        playback.cancel();speech.stop();characterSpeech.cancel();characterSpeechEnd=0;characterReplyCursor=BotVoiceReplyCursor()
        frameTimer?.invalidate(); frameTimer = nil
    }
    private func playCharacterPCM(_ samples: [Float]) {
        guard desktopCharacter != nil, !characterSpeechUnavailable, allowed, !blocked,
              preferences.clawdSounds, preferences.clawdVoice else { return }
        let start = max(now, characterSpeechEnd)
        guard audio.playCharacterPCM(samples, at: start) else { return }
        characterSpeechEnd = start + Double(samples.count) / 22_050
    }
    func hide(preservingInteraction: Bool = false) {
        unfinishedSoundTurns=[]
        cancelSpeech(); playback.clearRetained(); playback.end(); decision = nil; reaction = nil; delivery = nil; knownDelivered = [:]; wantedStatus = nil; shownStatus = nil; statusFadeAt = nil
        if preservingInteraction && bubble.hasInteraction {
            bubble.updatePendingDecision(nil);bubble.clearNarrative()
        } else { bubble.hide() }
        audio.setShown(false); allowed = false; daydreamAllowed = false; lastPresentedID = ""
    }
    func stop() { hide();audio.stop();stopPreview() }
}

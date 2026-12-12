import Foundation
import Combine

/// Optional wake listening reuses Apple's on-device dictation. It sends no
/// ambient transcript to Pi and never enables call audio processing while
/// collapsed. A single recognizer yields before the real call takes the mic.
@MainActor final class ClawdWakeListener {
    private let voice: VoiceInput
    private let preferences: InterfacePreferences
    private var subscription: AnyCancellable?
    private var failed = false
    private var permitted = false
    private var nextStart = Date.distantPast
    private var recognitionPhrases: [String] = []
    private var levelSubscription: AnyCancellable?
    private var recentLevels:[(Double,Float)]=[]
    private var candidateText = ""
    private var pending:Task<Void,Never>?
    var onWake: (() -> Void)?
    init(preferences: InterfacePreferences, voice: VoiceInput? = nil) {
        self.preferences = preferences; self.voice = voice ?? VoiceInput()
        subscription = self.voice.$error.sink { [weak self] error in
            guard let self, let error else { return }
            self.failed = true; self.preferences.companionWakeError = error
            self.clearCandidate()
        }
        levelSubscription=self.voice.$level.sink { [weak self] value in
            guard let self else { return };let now=ProcessInfo.processInfo.systemUptime
            self.recentLevels.removeAll{$0.0<now-0.8};self.recentLevels.append((now,value))
        }
    }
    func configure(available: Bool) {
        if !preferences.companionWakeEnabled { failed = false; if preferences.companionWakeError != nil { preferences.companionWakeError = nil } }
        permitted = available && preferences.companionWakeEnabled
        guard permitted else { stopIfListening(); return }
        let phrases = ClawdWakePhrase.hints(preferences.companionWakePhrase).filter { !ClawdVoiceCommands.normalized($0).isEmpty }
        let reconfigure = voice.active && phrases != recognitionPhrases
        if phrases != recognitionPhrases {
            clearCandidate()
            if voice.active { voice.cancel() }
            recognitionPhrases = phrases
        }
        guard !voice.active, !failed, !phrases.isEmpty, reconfigure || Date.now >= nextStart else { return }
        nextStart = .now.addingTimeInterval(2)
        recentLevels=[]
        voice.start(wakePhrases: phrases) { [weak self] text in self?.heard(text) }
    }
    private func heard(_ text: String) {
        guard permitted, preferences.companionWakeEnabled else { return }
        let now=ProcessInfo.processInfo.systemUptime,peak=recentLevels.filter{$0.0>=now-0.8}.map(\.1).max() ?? 0
        guard Double(peak) >= preferences.companionWakeMinimumLevel,
              ClawdWakePhrase.matches(text, configured: preferences.companionWakePhrase) else {
            clearCandidate()
            return
        }
        if pending != nil { candidateText = text; return }
        clearCandidate()
        candidateText = text
        pending=Task { [weak self] in
            guard let self else { return }
            do { try await Task.sleep(for:.seconds(preferences.companionWakeStability)) } catch { return }
            let matchesCurrentPhrase = ClawdWakePhrase.matches(candidateText, configured: preferences.companionWakePhrase)
            guard permitted, preferences.companionWakeEnabled, matchesCurrentPhrase else {
                clearCandidate()
                return
            }
            self.wake()
        }
    }
    private func wake() {
        // The wake utterance is not a model command. Open the same conversation
        // and let subsequent speech use its actual endpoint/interruption path.
        stopIfListening()
        nextStart = .now.addingTimeInterval(preferences.companionWakeCooldown)
        onWake?()
    }
    private func clearCandidate() {
        pending?.cancel()
        pending = nil
        candidateText = ""
    }
    private func stopIfListening() {
        permitted = false
        clearCandidate()
        if voice.active { voice.cancel() }
    }
    func stop() { stopIfListening() }
}

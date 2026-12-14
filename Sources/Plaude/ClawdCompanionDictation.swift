import Combine
import Foundation

/// One capture contributes text to the AppStore draft after explicit review.
/// The microphone and its partial transcript are scoped to the current editor.
@MainActor final class ClawdCompanionDictation: ObservableObject {
    enum Trigger { case button, shortcut }

    let voice: VoiceInput
    @Published private(set) var partial = ""
    private weak var store: AppStore?
    private struct Capture {
        let trigger: Trigger
        let profile: String
        let session: String

        @MainActor func ownsDraft(in store: AppStore) -> Bool {
            store.profile == profile && store.companionInputSessionID == session
        }
    }
    private var capture: Capture?
    private var observation: AnyCancellable?

    init(store: AppStore, voice: VoiceInput? = nil) {
        self.store = store
        self.voice = voice ?? VoiceInput()
        observation = self.voice.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    func start(_ trigger: Trigger) {
        guard let store, !voice.active else { return }
        guard !store.isDictating, store.conversationVoice == nil else { voice.error = "请先完成主窗口的听写"; return }
        guard store.botVoice?.active != true else { voice.error = "请先结束同事通话"; return }
        partial = ""
        let owner = Capture(trigger: trigger, profile: store.profile, session: store.companionInputSessionID)
        capture = owner
        voice.start { [weak self] text in
            guard let self, let store = self.store, owner.ownsDraft(in: store) else { return }
            self.partial = text
        }
    }

    func finish(_ trigger: Trigger? = nil) {
        guard let store, let owner = capture, voice.active, voice.phase != .finishing,
              trigger == nil || trigger == owner.trigger else { return }
        let revision = voice.captureRevision
        Task { [weak self] in
            guard let self, voice.captureRevision == revision else { return }
            await voice.finish()
            guard voice.captureRevision == revision + 1, voice.error == nil, capture != nil else { return }
            if owner.ownsDraft(in: store), !partial.isEmpty {
                store.companionInput.text = preview(after: store.companionInput.text)
            }
            capture = nil
            partial = ""
        }
    }

    func cancel() {
        if voice.active { voice.cancel() }
        if voice.error != nil { voice.error = nil }
        capture = nil
        partial = ""
    }

    func preview(after draft: String) -> String {
        let line = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = line.first else { return draft }
        guard let last = draft.last else { return line }
        let separator = last.isWhitespace || first.isPunctuation || (compactScript(last) && compactScript(first)) ? "" : " "
        return draft + separator + line
    }

    private func compactScript(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return scalar.properties.isIdeographic || (0x3000...0x30FF).contains(scalar.value)
    }
}

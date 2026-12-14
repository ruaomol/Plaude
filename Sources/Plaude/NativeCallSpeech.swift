import Foundation

/// Calls use the same fresh per-utterance multilingual recognition as dictation.
/// Only capture differs: the shared duplex graph manages route-appropriate echo
/// cancellation, playback and input ownership. No independent continuous decoder can
/// accumulate a wrong-language history across the rest of the call.
@available(macOS 26.0, *)
@MainActor final class NativeCallSpeech: DictationSession {
    private let recognizer: SpeechListen
    init(graph: ClawdAudioGraph? = nil, audioFileURL: URL? = nil) {
        recognizer = SpeechListen(audioFileURL: audioFileURL, callGraph: graph ?? ClawdAudioGraph(), ownsCallGraph: graph == nil)
        recognizer.configureForCall()
    }
    var onPartial: ((String) -> Void)? { get { recognizer.onPartial } set { recognizer.onPartial = newValue } }
    var onError: ((String) -> Void)? { get { recognizer.onError } set { recognizer.onError = newValue } }
    var onStatus: ((String) -> Void)? { get { recognizer.onStatus } set { recognizer.onStatus = newValue } }
    var onLevel: ((Float) -> Void)? { get { recognizer.onLevel } set { recognizer.onLevel = newValue } }
    var onUtterance: ((String) -> Void)? { get { recognizer.onUtterance } set { recognizer.onUtterance = newValue } }
    var onSpeechStart: (() -> Void)? { get { recognizer.onSpeechStart } set { recognizer.onSpeechStart = newValue } }
    var onEndpoint: (() -> Void)? { get { recognizer.onEndpoint } set { recognizer.onEndpoint = newValue } }
    var onDiagnostic: ((String) -> Void)? { get { recognizer.onDiagnostic } set { recognizer.onDiagnostic = newValue } }
    func configureForCall() { recognizer.configureForCall() }
    func configureForDuet() { recognizer.configureForDuet() }
    func start() { recognizer.start() }
    func finish() async -> String { await recognizer.finish() }
    func cancel() { recognizer.cancel() }
}

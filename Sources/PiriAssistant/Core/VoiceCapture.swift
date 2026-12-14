import AVFoundation
import Speech

/// The request utterance after "Hi Piri". Reuses Oregairu's on-device multilingual
/// recognizer in call mode (`NativeCallSpeech` → `SpeechListen` + `CallAudioGraph`), which
/// adds acoustic endpointing so a natural pause ends the request like Siri.
@MainActor
final class VoiceCapture {
    var onReady: (() -> Void)?
    var onPartial: ((SpeechPartialSnapshot) -> Void)?
    var onLevel: ((Float, TimeInterval) -> Void)?
    var onSpeechStart: (() -> Void)?
    var onUtterance: ((String, String?) -> Void)?
    var onError: ((String) -> Void)?

    private let graph: CallAudioGraph
    private var session: DictationSession?
    private var generation = UUID()

    var isRunning: Bool { session != nil }
    var hasPendingSpeech: Bool {
        if #available(macOS 26, *), let native = session as? NativeCallSpeech { return native.hasPendingSpeech }
        return (session as? LegacyCallSpeech)?.hasPendingSpeech == true
    }
    private(set) var isReady = false

    init(graph: CallAudioGraph) {
        self.graph = graph
    }

    func start() {
        cancel()
        let token = UUID()
        generation = token
        let voice: DictationSession
        if #available(macOS 26, *) { voice = NativeCallSpeech(graph: graph) }
        else { voice = LegacyCallSpeech(graph: graph) }
        voice.onStatus = { [weak self] status in
            guard let self, generation == token, status == "正在听写…" else { return }
            isReady = true
            onReady?()
        }
        let partial: (SpeechPartialSnapshot) -> Void = { [weak self] snapshot in
            guard let self, generation == token else { return }
            onPartial?(snapshot)
        }
        let meter: (Float, TimeInterval) -> Void = { [weak self] level, capturedAt in
            guard let self, generation == token else { return }
            onLevel?(level, capturedAt)
        }
        if #available(macOS 26, *), let native = voice as? NativeCallSpeech {
            native.onPartialSnapshot = partial
            native.onTimedLevel = meter
        } else {
            voice.onPartial = { partial(.init(text: $0, confirmedPrefix: "")) }
            voice.onLevel = { meter($0, ProcessInfo.processInfo.systemUptime) }
        }
        voice.onSpeechStart = { [weak self] in
            guard let self, generation == token else { return }
            onSpeechStart?()
        }
        voice.onUtterance = { [weak self, weak voice] text in
            guard let self, generation == token else { return }
            let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if #available(macOS 26, *), let native = voice as? NativeCallSpeech {
                onUtterance?(request, native.recognizedLocale)
            } else { onUtterance?(request, nil) }
        }
        voice.onError = { [weak self] message in
            guard let self, generation == token else { return }
            cancel()
            onError?(message)
        }
        session = voice
        voice.start()
    }

    func cancel() {
        generation = UUID()
        isReady = false
        let retired = session
        session = nil
        retired?.cancel()
    }

    func finish() async {
        guard let session else { return }
        let token = generation
        isReady = false
        if #available(macOS 26, *), let native = session as? NativeCallSpeech {
            await native.finish()
        } else if let legacy = session as? LegacyCallSpeech {
            await legacy.finish()
        } else { session.cancel() }
        guard generation == token else { return }
        generation = UUID()
        self.session = nil
    }

    /// Only the legacy recognizer needs the speech service grant.
    static func requestPermissions() async -> String? {
        guard await PiriPermissions.microphoneAllowed() else {
            return "请在系统设置的「隐私与安全性 → 麦克风」中允许 Plaude。"
        }
        if #available(macOS 26, *) { return nil }
        guard !Task.isCancelled else { return "本次收音已取消。" }
        let authorized = await PiriPermissions.legacySpeechAllowed()
        return authorized ? nil : "请在“系统设置 → 隐私与安全性 → 语音识别”中允许 Plaude。"
    }
}

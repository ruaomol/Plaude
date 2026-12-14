import AVFoundation
import Foundation
import OSLog
import Speech

@available(macOS 26.0, *)
extension SpeechListen: DictationSession {}

/// Owns the idle microphone. A match hands only a character identity to the call.
@MainActor
final class VoiceWakeListener {
    private static let logger = Logger(subsystem: "local.piri.assistant", category: "VoiceWake")

    enum State: Equatable {
        case idle
        case preparing(String)
        case listening
        case failed(String)
    }

    private var state = State.idle {
        didSet { if state != oldValue { onState?(state) } }
    }
    private var enabled = false
    private var allowed = false
    private var phrases: [String: String] = [:]
    private var generation = UUID()
    private var session: (any DictationSession)?
    private var startup: Task<Void, Never>?
    private var notBefore = ContinuousClock.now
    private var retryIndex = 0
    private var listeningSince: ContinuousClock.Instant?

    private let requestPermissions: () async -> String?
    private let makeSession: ([String]) -> any DictationSession
    private let retryDelays: [Duration]
    var onState: ((State) -> Void)?
    var onWake: ((String) -> Void)?

    init(
        requestPermissions: (() async -> String?)? = nil,
        makeSession: (([String]) -> any DictationSession)? = nil,
        retryDelays: [Duration] = [.seconds(1), .seconds(3), .seconds(8)]
    ) {
        self.requestPermissions = requestPermissions ?? { await VoiceCapture.requestPermissions() }
        self.makeSession = makeSession ?? Self.newSession
        self.retryDelays = retryDelays
    }

    func configure(enabled: Bool, available: Bool, phrases: [String: String]) {
        let reconfigured = self.phrases != phrases || self.enabled != enabled
        if reconfigured { stopCapture() }
        self.enabled = enabled
        self.phrases = phrases
        let hints = CallWakeWords.hints(for: phrases)
        allowed = enabled && available && !hints.isEmpty
        guard allowed else {
            stopCapture()
            state = enabled && available && hints.isEmpty ? .failed("请填写至少一个角色的唤醒词。") : .idle
            return
        }
        guard startup == nil, session == nil else { return }
        // A later configuration pass can restart a failed listener, for example
        // after microphone permission is granted while Piri is dormant.
        retryIndex = 0
        schedule(hints: hints, delay: .milliseconds(220))
    }

    private func schedule(hints: [String], delay: Duration) {
        let token = generation
        let startAt = max(notBefore, .now + delay)
        startup = Task { [weak self] in
            do { try await ContinuousClock().sleep(until: startAt) } catch { return }
            guard let self, allowed, generation == token else { return }
            let denial = await requestPermissions()
            guard allowed, generation == token else { return }
            startup = nil
            // Permission denials require an authorization change, not an automatic retry.
            if let denial {
                state = .failed(denial)
                return
            }
            begin(hints: hints, token: token)
        }
    }

    func deferListening(for interval: Duration) {
        notBefore = max(notBefore, .now + interval)
    }

    func stop() {
        allowed = false
        stopCapture()
        state = .idle
    }

    private func begin(hints: [String], token: UUID) {
        let voice = makeSession(hints)
        voice.onStatus = { [weak self] message in
            guard let self, allowed, generation == token else { return }
            if message == "正在听写…" {
                if listeningSince == nil { state = .preparing("正在打开麦克风…") }
            } else {
                state = .preparing(message)
            }
        }
        voice.onLevel = { [weak self] _ in
            guard let self, allowed, generation == token, listeningSince == nil else { return }
            listeningSince = .now
            state = .listening
            Self.logger.notice("Wake listener is receiving microphone frames")
        }
        voice.onUtterance = { [weak self] text in
            guard let self, allowed, generation == token else { return }
            guard let role = CallWakeWords.match(text, phrases: phrases) else { return }
            deferListening(for: .milliseconds(1500))
            stop()
            onWake?(role)
        }
        voice.onError = { [weak self] message in
            guard let self, allowed, generation == token else { return }
            recover(from: message, hints: hints)
        }
        session = voice
        state = .preparing("正在准备本机语音识别…")
        voice.start()
    }

    private func stopCapture() {
        generation = UUID()
        startup?.cancel()
        startup = nil
        listeningSince = nil
        session?.cancel()
        session = nil
    }

    private func recover(from message: String, hints: [String]) {
        if let listeningSince, listeningSince.duration(to: .now) >= .seconds(12) { retryIndex = 0 }
        stopCapture()
        guard allowed, retryIndex < retryDelays.count else {
            state = .failed(message)
            return
        }
        let delay = retryDelays[retryIndex]
        retryIndex += 1
        state = .preparing("正在重新连接语音唤醒…")
        schedule(hints: hints, delay: delay)
    }

    private static func newSession(hints: [String]) -> any DictationSession {
        if #available(macOS 26.0, *) {
            let voice = SpeechListen()
            voice.configureForWake(phrases: hints)
            return voice
        }
        return LegacyCallSpeech(graph: CallAudioGraph(), wakePhrases: hints)
    }
}

import AVFoundation
import Foundation
import Speech

@MainActor protocol DictationSession: AnyObject {
    var onPartial: ((String) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    var onStatus: ((String) -> Void)? { get set }
    var onLevel: ((Float) -> Void)? { get set }
    var onUtterance: ((String) -> Void)? { get set }
    var onSpeechStart: (() -> Void)? { get set }
    func start()
    func cancel()
}

/// Calls use the same fresh per-utterance multilingual recognition as dictation.
/// Only capture differs: the shared duplex graph manages route-appropriate echo
/// cancellation, playback and input ownership. No independent continuous decoder can
/// accumulate a wrong-language history across the rest of the call.
@available(macOS 26.0, *)
@MainActor final class NativeCallSpeech: DictationSession {
    private let recognizer: SpeechListen
    init(graph: CallAudioGraph? = nil, audioFileURL: URL? = nil) {
        recognizer = SpeechListen(
            audioFileURL: audioFileURL, callGraph: graph ?? CallAudioGraph(), ownsCallGraph: graph == nil)
        recognizer.configureForCall()
    }
    var recognizedLocale: String { recognizer.language }
    var hasPendingSpeech: Bool { recognizer.hasPendingSpeech }
    var onPartial: ((String) -> Void)? {
        get { recognizer.onPartial }
        set { recognizer.onPartial = newValue }
    }
    var onPartialSnapshot: ((SpeechPartialSnapshot) -> Void)? {
        get { recognizer.onPartialSnapshot }
        set { recognizer.onPartialSnapshot = newValue }
    }
    var onError: ((String) -> Void)? {
        get { recognizer.onError }
        set { recognizer.onError = newValue }
    }
    var onStatus: ((String) -> Void)? {
        get { recognizer.onStatus }
        set { recognizer.onStatus = newValue }
    }
    var onLevel: ((Float) -> Void)? {
        get { recognizer.onLevel }
        set { recognizer.onLevel = newValue }
    }
    var onTimedLevel: ((Float, TimeInterval) -> Void)? {
        get { recognizer.onTimedLevel }
        set { recognizer.onTimedLevel = newValue }
    }
    var onUtterance: ((String) -> Void)? {
        get { recognizer.onUtterance }
        set { recognizer.onUtterance = newValue }
    }
    var onSpeechStart: (() -> Void)? {
        get { recognizer.onSpeechStart }
        set { recognizer.onSpeechStart = newValue }
    }
    var onEndpoint: (() -> Void)? {
        get { recognizer.onEndpoint }
        set { recognizer.onEndpoint = newValue }
    }
    var onDiagnostic: ((String) -> Void)? {
        get { recognizer.onDiagnostic }
        set { recognizer.onDiagnostic = newValue }
    }
    func start() { recognizer.start() }
    func cancel() { recognizer.cancel() }
    func finish() async { _ = await recognizer.finish() }
}

/// Apple on-device recognition on macOS 14–25.
@MainActor final class LegacyCallSpeech: DictationSession {
    var onPartial: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?
    var onSpeechStart: (() -> Void)?

    private let graph: CallAudioGraph
    private let wakePhrases: [String]
    private let feed = RecognitionFeed()
    private var wakeEngine: AVAudioEngine?
    private var wakeQuietSeconds = 0.0
    private var wakeHeardAudio = false
    private var inputToken: UUID?
    private var recognizer: SFSpeechRecognizer?
    private var finishing = false
    private var recognition: SFSpeechRecognitionTask?
    private var endpoint: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var epoch = UUID()
    private var active = false
    var hasPendingSpeech: Bool { heard }
    private var heard = false
    private var text = ""

    init(graph: CallAudioGraph, wakePhrases: [String] = []) {
        self.graph = graph
        self.wakePhrases = wakePhrases
    }

    func start() {
        guard !active else { return }
        active = true
        let preferred = Locale.preferredLanguages + ["zh-CN", "en-US", "ja-JP"]
        let languages = wakePhrases.isEmpty ? preferred : ["zh-CN"] + preferred
        recognizer = languages.lazy.compactMap { SFSpeechRecognizer(locale: Locale(identifier: $0)) }
            .first(where: { $0.isAvailable && $0.supportsOnDeviceRecognition })
        guard recognizer != nil else {
            fail("找不到可用的本机听写模型。请在 macOS 设置中启用听写。")
            return
        }
        let token = UUID()
        inputToken = token
        if !wakePhrases.isEmpty {
            startWakeInput(token)
            return
        }
        graph.reserveInput(token)
        Task { [self] in
            do {
                try await graph.prepareInput(token)
                guard active, inputToken == token,
                    let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)
                else { return }
                try await graph.startInput(token, format: format) { [weak self, feed] buffer, level in
                    feed.append(buffer)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.inputToken == token else { return }
                        self.onLevel?(level)
                    }
                }
                guard active, inputToken == token else { return }
                begin()
                onStatus?("正在听写…")
            } catch {
                if inputToken == token { fail("麦克风无法打开。\(error.localizedDescription)") }
            }
        }
    }

    private func startWakeInput(_ token: UUID) {
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail("没有可用于语音唤醒的麦克风。")
            return
        }
        do {
            try node.installCallAudioTap(onBus: 0, bufferSize: 2048) { [weak self, feed] buffer, _ in
                feed.append(buffer)
                let level = CallPCM.level(of: buffer)
                let seconds = Double(buffer.frameLength) / format.sampleRate
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.inputToken == token else { return }
                    self.onLevel?(level)
                    self.receiveWakeLevel(level, seconds: seconds)
                }
            }
            wakeEngine = engine
            begin()
            engine.prepare()
            try engine.start()
            onStatus?("正在听写…")
        } catch {
            fail("麦克风无法打开。\(error.localizedDescription)")
        }
    }

    func finish() async {
        guard active, recognition != nil else { cancel(); return }
        finishing = true
        let owner = epoch
        endpoint?.cancel()
        feed.set(nil) // endAudio lets the final recognition revision drain.
        recognition?.finish()
        let deadline = ContinuousClock.now + .milliseconds(900)
        while finishing, epoch == owner, !Task.isCancelled, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(15))
        }
        if epoch == owner { cancel() }
    }

    func cancel() {
        finishing = false
        active = false
        if let inputToken, wakePhrases.isEmpty { graph.cancelInput(inputToken, stopDevice: false) }
        inputToken = nil
        if let wakeEngine {
            wakeEngine.stop()
            wakeEngine.inputNode.removeTap(onBus: 0)
            self.wakeEngine = nil
        }
        reset()
        recognizer = nil
    }

    private func reset() {
        epoch = UUID()
        endpoint?.cancel()
        endpoint = nil
        watchdog?.cancel()
        watchdog = nil
        feed.set(nil)
        recognition?.cancel()
        recognition = nil
        heard = false
        text = ""
        wakeQuietSeconds = 0
        wakeHeardAudio = false
    }

    private func begin() {
        guard active, let recognizer else { return }
        let current = epoch
        let input = SFSpeechAudioBufferRecognitionRequest()
        input.requiresOnDeviceRecognition = true
        input.shouldReportPartialResults = true
        input.addsPunctuation = true
        if !wakePhrases.isEmpty { input.contextualStrings = Array(wakePhrases.prefix(100)) }
        recognition = recognizer.recognitionTask(with: input) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.epoch == current, self.active else { return }
                if let result {
                    self.receive(result.bestTranscription.formattedString, final: result.isFinal)
                } else if let error {
                    let issue = error as NSError
                    if issue.domain == "kAFAssistantErrorDomain", issue.code == 1110 {
                        self.finishUtterance()
                    } else {
                        self.fail(error.localizedDescription)
                    }
                }
            }
        }
        feed.set(input)
        watchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(50)) } catch { return }
            guard let self else { return }
            if wakePhrases.isEmpty { finishUtterance() }
            else {
                reset()
                begin()
            }
        }
    }

    private func receive(_ value: String, final: Bool) {
        let previous = text
        text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !heard, !text.isEmpty {
            heard = true
            onSpeechStart?()
        }
        onPartial?(text)
        if final {
            finishUtterance()
            return
        }
        guard wakePhrases.isEmpty, !text.isEmpty, text != previous else { return }
        endpoint?.cancel()
        endpoint = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            self?.finishUtterance()
        }
    }

    private func receiveWakeLevel(_ level: Float, seconds: Double) {
        if level >= 0.008 {
            wakeHeardAudio = true
            wakeQuietSeconds = 0
        } else if wakeHeardAudio {
            wakeQuietSeconds += seconds
            if heard, wakeQuietSeconds >= 0.65 { finishUtterance() }
        }
    }

    private func finishUtterance() {
        if finishing {
            let last = text
            cancel()
            if !last.isEmpty { onUtterance?(last) }
            return
        }
        let final = text
        let admitted = heard
        reset()
        if admitted { onUtterance?(final) }
        begin()
    }

    private func fail(_ message: String) {
        cancel()
        onError?(message)
    }
}

/// Core Audio keeps this feed while the legacy recognizer rotates requests.
private final class RecognitionFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ next: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        let previous = request
        request = next
        lock.unlock()
        previous?.endAudio()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        request?.append(buffer)
    }
}

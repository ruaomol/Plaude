// Adapted from the user-owned AmadeusYukino native dictation implementation.
// This copy owns its audio engine and analyzers; it has no Yukino runtime dependency.
import AVFoundation
import CoreMedia
import Foundation
import Speech

/// Display text and the prefix already accepted in capture order.
struct SpeechPartialSnapshot {
    let text: String
    let confirmedPrefix: String
}

/// On-device dictation adapted from AmadeusYukino. Independent per-language
/// analyzers stream provisional text and finalize once an utterance ends.
@available(macOS 26.0, *)
@MainActor
final class SpeechListen {
    var onPartial: ((String) -> Void)?
    var onPartialSnapshot: ((SpeechPartialSnapshot) -> Void)?
    var onError: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onTimedLevel: ((Float, TimeInterval) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onUtterance: ((String) -> Void)?
    var onSpeechStart: (() -> Void)?
    var onEndpoint: (() -> Void)?
    private var callMode = false
    func configureForCall() { callMode = true }
    private var wakePhrases: [String] = []
    func configureForWake(phrases: [String]) { wakePhrases = phrases }
    /// Fired whenever an utterance resolves to a different leading language.
    var onLanguage: ((String) -> Void)?

    private(set) var transcript = ""
    private(set) var listening = false
    /// Language of the most recently resolved utterance, e.g. `zh-CN` / `en-US` / `ja-JP`.
    private(set) var language = ""

    // MARK: Tunables

    /// Languages listened for in parallel. Order only breaks confidence ties.
    private static let languages: [(code: String, region: String)] = [
        ("zh", "CN"),
        ("en", "US"),
        ("ja", "JP"),
    ]
    /// Silence long enough to consider the utterance finished.
    private static let gapSeconds: Double = 0.42
    /// A conversational breath is not a completed request. This is measured
    /// in captured silence, never a delay added after transcription finishes.
    private static let callGapSeconds: Double = 0.65
    /// Hard cap so a long monologue cannot drift into a single wrong language.
    private static let maxSegmentSeconds: Double = 18.0
    /// Utterances shorter than this are noise, not speech.
    private static let minSegmentSeconds: Double = 0.28
    /// Below this confidence, a native decoder's text alone is weak evidence
    /// for an acoustic segment that the speech detector did not confirm.
    private static let minFinalConfidenceWithoutDetector = 0.55

    // MARK: State

    private let engine = AVAudioEngine()
    private let audioFileURL: URL?
    private var filePump: Task<Void, Never>?
    private let callGraph: CallAudioGraph?
    private let ownsCallGraph: Bool
    private var inputToken: UUID?
    init(audioFileURL: URL? = nil, callGraph: CallAudioGraph? = nil, ownsCallGraph: Bool = false) {
        self.audioFileURL = audioFileURL
        self.callGraph = callGraph
        self.ownsCallGraph = ownsCallGraph
    }
    private var analyzerFormat: AVAudioFormat?
    private var frameFeed: AsyncStream<AudioFrame>.Continuation?
    private var pump: Task<Void, Never>?
    /// Bumped on every reset so in-flight async work from a previous session cannot write back.
    private var generation = 0
    /// Whether the user is still holding the talk button. Separate from `listening`, which only
    /// turns true once the engine is actually running — the permission callback lands later.
    private var active = false
    private var installedTap = false
    private var inputWatchdog: Task<Void, Never>?
    private var receivedFrames = 0

    private var locales: [Locale] = []
    private var wakeLocales: [Locale] = []
    private var committed = ""
    private var segment: [AVAudioPCMBuffer] = []
    private var segmentSeconds: Double = 0
    private var quietSeconds: Double = 0
    private var speech = false
    private var speechNotified = false
    var hasPendingSpeech: Bool {
        utteranceAdmitted || !pendingDecoders.isEmpty || (speech && (evidence.hasWords || evidence.detectorReportedSpeech))
    }
    private var evidence = CallSpeechEvidence()
    private var detectorReportedQuiet = false
    private var utteranceAdmitted = false
    private var activity = SpeechActivityGate()
    private var preRoll: [AVAudioPCMBuffer] = []
    private var decoder: SpeechRecognitionSegment?
    private var preparedDecoder: SpeechRecognitionSegment?
    private var segmentID = 0
    private var nextCompletion = 1
    private var partials: [Int: SpeechPartialSnapshot] = [:]
    private var pendingDecoders: [Int: SpeechRecognitionSegment] = [:]
    private var finalizers: [Int: Task<Void, Never>] = [:]
    private struct Completion {
        let candidate: SpeechLanguageDecision.Candidate?
        let failed: Bool
        let detectedSpeech: Bool
    }
    private var completions: [Int: Completion] = [:]

    private struct AudioFrame {
        let buffer: AVAudioPCMBuffer
        let level: Float
        let capturedAt = ProcessInfo.processInfo.systemUptime
    }
    // MARK: Lifecycle

    func start() {
        guard !active else { return }
        active = true
        reset()
        let token = generation
        // SpeechAnalyzer transcribes locally. Microphone consent belongs to
        // the capture owner. Only legacy SFSpeechRecognizer needs the other grant.
        Task { [weak self] in
            guard let self, self.active, self.generation == token else { return }
            await self.begin(token: token)
        }
    }

    func finish() async -> String {
        active = false
        guard listening else {
            // The button was released before the engine even came up; throw the request away
            // and clear whatever status text ("正在下载听写模型…") it had put in the composer.
            reset()
            emitPartial("")
            return ""
        }
        filePump?.cancel()
        filePump = nil
        stopEngine()
        frameFeed?.finish()
        frameFeed = nil
        // Draining the pump also drains the audio queued while we were decoding an utterance.
        await pump?.value
        pump = nil
        if !segment.isEmpty {
            closeSegment()
        }
        let token = generation
        while token == generation, let job = finalizers.values.first { await job.value }
        guard token == generation else { return "" }
        let text = currentText()
        if text.isEmpty { emitPartial("") }
        reset()
        return text
    }

    func cancel() {
        active = false
        filePump?.cancel()
        filePump = nil
        stopEngine()
        frameFeed?.finish()
        frameFeed = nil
        pump?.cancel()
        pump = nil
        reset()
    }

    private func reset() {
        generation += 1
        inputWatchdog?.cancel()
        inputWatchdog = nil
        receivedFrames = 0
        committed = ""
        transcript = ""
        // A completed utterance must not lock the next one to its language.
        language = ""
        segment = []
        segmentSeconds = 0
        quietSeconds = 0
        speech = false
        speechNotified = false
        evidence = CallSpeechEvidence()
        utteranceAdmitted = false
        detectorReportedQuiet = false
        activity = SpeechActivityGate()
        preRoll = []
        decoder?.cancel()
        decoder = nil
        preparedDecoder?.cancel()
        preparedDecoder = nil
        finalizers.values.forEach { $0.cancel() }
        finalizers = [:]
        pendingDecoders.values.forEach { $0.cancel() }
        pendingDecoders = [:]
        completions = [:]
        partials = [:]
        segmentID = 0
        nextCompletion = 1
        locales = []
        wakeLocales = []
        analyzerFormat = nil
        listening = false
    }

    private func currentText() -> String {
        committed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Start-up

    private func begin(token: Int) async {
        do {
            async let hardware: Void = prepareCallInput(token: token)
            guard let format = await prepare(token: token) else {
                guard token == generation else { return }
                onError?("没有可用的听写模型")
                active = false
                return
            }
            try await hardware
            guard active, token == generation else { return }
            analyzerFormat = format
            if callMode {
                warmNextDecoder()
                guard await preparedDecoder?.prepare() == true, active, token == generation else {
                    if active, token == generation {
                        cancel()
                        onError?("听写打不开")
                    }
                    return
                }
            }
            if let audioFileURL {
                analyzerFormat = format
                startPump()
                try startFile(audioFileURL, format: format, token: token)
                listening = true
                onStatus?("正在听写…")
                return
            }
            if callMode, let callGraph, let inputToken {
                analyzerFormat = format
                startPump()
                let feed = frameFeed
                try await callGraph.startInput(inputToken, format: format) { buffer, level in
                    feed?.yield(AudioFrame(buffer: buffer, level: level))
                }
                guard active, token == generation else { return }
                listening = true
                armInputWatchdog()
                onStatus?("正在听写…")
                return
            }
            guard hardwareInputFormat() != nil, format.sampleRate > 0, format.channelCount > 0 else {
                onError?("听写打不开")
                active = false
                return
            }
            analyzerFormat = format
            startPump()
            try startEngine(analyzer: format)
            listening = true
            onStatus?("正在听写…")
        } catch {
            guard token == generation else { return }
            stopEngine()
            frameFeed?.finish()
            frameFeed = nil
            pump?.cancel()
            pump = nil
            onError?("听写打不开")
            active = false
            reset()
        }
    }

    /// Resolve locales, make sure every model is on disk, and ask the framework for the one
    /// audio format all of them accept.
    private func prepare(token: Int) async -> AVAudioFormat? {
        guard SpeechTranscriber.isAvailable else { return nil }
        let supported = await SpeechTranscriber.supportedLocales
        let installed = await SpeechTranscriber.installedLocales
        var found: [Locale] = []
        var missing: [Locale] = []
        for entry in Self.languages {
            let matches = supported.filter { $0.language.languageCode?.identifier == entry.code }
            guard let locale = matches.first(where: { $0.identifier.contains(entry.region) }) ?? matches.first else {
                continue
            }
            found.append(locale)
            if !installed.contains(where: { $0.identifier == locale.identifier }) {
                missing.append(locale)
            }
        }
        guard !found.isEmpty else { return nil }

        // `AssetInventory.status(forModules:)` answers `.supported` even for locales whose
        // models are already on disk, so it always looked "not installed" here and every
        // press of the microphone re-requested an install. `installedLocales` is the
        // authoritative on-disk list.
        if !missing.isEmpty {
            onStatus?("正在下载系统听写模型…")
            let probes = missing.map { makeTranscriber($0) }
            if let request = try? await AssetInventory.assetInstallationRequest(supporting: probes) {
                try? await request.downloadAndInstall()
            }
        }

        let ready = await SpeechTranscriber.installedLocales
        found = found.filter { locale in ready.contains { $0.identifier == locale.identifier } }
        guard !found.isEmpty else { return nil }

        var wakeModels: [Locale] = []
        if !wakePhrases.isEmpty {
            // The ordinary transcribers remain available when an optional wake model
            // is missing. Use installed phrase-biased English and Mandarin models
            // without holding the idle microphone up for an optional download.
            let installedWakeModels = await DictationTranscriber.installedLocales
            for native in found where ["zh", "en"].contains(native.language.languageCode?.identifier ?? "") {
                if let locale = await DictationTranscriber.supportedLocale(equivalentTo: native),
                   installedWakeModels.contains(where: { $0.identifier == locale.identifier }) {
                    wakeModels.append(locale)
                }
            }
        }

        // Pin the models we listen for so the system cannot evict one behind our back;
        // an evicted 日本語 model silently never wins, which reads as "it heard English".
        for locale in found {
            _ = try? await AssetInventory.reserve(locale: locale)
        }

        guard active, generation == token else { return nil }
        locales = found
        wakeLocales = wakeModels
        var modules: [any SpeechModule] = found.map { makeTranscriber($0) }
        modules.append(contentsOf: wakeModels.map { SpeechRecognitionSegment.makeWakeTranscriber($0) })
        if callMode {
            modules.append(SpeechDetector(detectionOptions: .init(sensitivityLevel: .medium), reportResults: true))
        }
        return await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules)
    }

    private func makeTranscriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: callMode ? [.volatileResults, .fastResults] : [.volatileResults],
            attributeOptions: [.transcriptionConfidence]
        )
    }

    private func prepareCallInput(token: Int) async throws {
        guard callMode, audioFileURL == nil, let callGraph, active, generation == token else { return }
        let input = UUID()
        inputToken = input
        callGraph.reserveInput(input)
        try await callGraph.prepareInput(input)
    }

    private func hardwareInputFormat() -> AVAudioFormat? {
        if callMode {
            do { try CallAudioPolicy.configure(engine.inputNode) } catch {
                onError?("无法开启通话回声消除，请重新选择麦克风")
                return nil
            }
        }
        let hardware = engine.inputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else { return nil }
        return hardware
    }

    // MARK: Audio in

    private func startPump() {
        let (stream, continuation) = AsyncStream<AudioFrame>.makeStream(of: AudioFrame.self)
        frameFeed = continuation
        let token = generation
        pump = Task { [weak self] in
            for await frame in stream {
                guard let self, token == self.generation else { return }
                await self.ingest(frame)
            }
        }
    }

    private func startEngine(analyzer: AVAudioFormat) throws {
        let converter = CallInputConverter(to: analyzer)
        let node = engine.inputNode
        if installedTap {
            node.removeTap(onBus: 0)
            installedTap = false
        }
        let feed = frameFeed
        try node.installCallAudioTap(onBus: 0, bufferSize: 2048) { buffer, _ in
            guard buffer.frameLength > 0 else { return }
            let level = CallPCM.level(of: buffer)
            for converted in converter.convert(buffer) {
                feed?.yield(AudioFrame(buffer: converted, level: level))
            }
        }
        installedTap = true
        engine.prepare()
        try engine.start()
        armInputWatchdog()
    }

    private func armInputWatchdog() {
        let token = generation
        inputWatchdog = Task { [weak self] in
            var observed = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self, self.active, self.generation == token else { return }
                // Silence still delivers PCM. A device switch can strand an
                // established tap, long after the initial readiness callback.
                if self.receivedFrames == observed {
                    self.onDiagnostic?("microphone stopped delivering PCM frames")
                    self.cancel()
                    self.onError?("听写打不开")
                    return
                }
                guard self.callMode else { return }
                observed = self.receivedFrames
            }
        }
    }

    private func startFile(_ url: URL, format: AVAudioFormat, token: Int) throws {
        let file = try AVAudioFile(forReading: url)
        guard let converter = AVAudioConverter(from: file.processingFormat, to: format) else {
            throw NSError(domain: "DictationFileFormat", code: 1)
        }
        let feed = frameFeed
        filePump = Task {
            while file.framePosition < file.length {
                guard active, generation == token, !Task.isCancelled,
                    let buffer = AVAudioPCMBuffer(
                        pcmFormat: file.processingFormat,
                        frameCapacity: AVAudioFrameCount(file.processingFormat.sampleRate * 0.02))
                else { return }
                do {
                    try file.read(into: buffer)
                    try await Task.sleep(for: .milliseconds(20))
                } catch { return }
                let level = CallPCM.level(of: buffer)
                for part in CallPCM.convert(buffer, using: converter, to: format) {
                    feed?.yield(AudioFrame(buffer: part, level: level))
                }
            }
            for _ in 0..<40 {
                guard generation == token, !Task.isCancelled,
                    let buffer = AVAudioPCMBuffer(
                        pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * 0.02))
                else { return }
                buffer.frameLength = buffer.frameCapacity
                for channel in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
                    if let data = channel.mData { memset(data, 0, Int(channel.mDataByteSize)) }
                }
                feed?.yield(AudioFrame(buffer: buffer, level: 0))
                do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
            }
        }
    }

    private func stopEngine() {
        if let inputToken, let callGraph {
            callGraph.cancelInput(inputToken, stopDevice: ownsCallGraph)
            self.inputToken = nil
        }
        if audioFileURL == nil, engine.isRunning { engine.stop() }
        if installedTap {
            engine.inputNode.removeTap(onBus: 0)
            installedTap = false
        }
        listening = false
    }

    /// Voice-activity bookkeeping. Utterances are the unit we decode, because a single
    /// analyzer would otherwise lock onto one language for the whole stream.
    private func ingest(_ frame: AudioFrame) async {
        receivedFrames += 1
        onLevel?(frame.level)
        onTimedLevel?(frame.level, frame.capturedAt)
        let threshold = speech ? activity.continuationThreshold : activity.threshold
        let seconds = Double(frame.buffer.frameLength) / max(1, frame.buffer.format.sampleRate)

        guard speech else {
            if frame.level >= threshold {
                speech = true
                segmentID += 1
                if !wakePhrases.isEmpty { onPartial?("") }
                evidence = CallSpeechEvidence()
                evidence.observe(voiced: true, seconds: seconds)
                detectorReportedQuiet = false
                speechNotified = !callMode
                if !callMode { onSpeechStart?() }
                quietSeconds = 0
                segment = preRoll + [frame.buffer]
                preRoll = []
                segmentSeconds = segment.reduce(0) { $0 + Double($1.frameLength) / $1.format.sampleRate }
                if let format = analyzerFormat {
                    let live =
                        preparedDecoder
                        ?? SpeechRecognitionSegment(
                            locales: locales, format: format, detectSpeech: callMode, wakeLocales: wakeLocales,
                            wakePhrases: wakePhrases)
                    preparedDecoder = nil
                    let token = generation
                    let id = segmentID
                    live.onDiagnostic = { [weak self] in self?.onDiagnostic?($0) }
                    live.onPartial = { [weak self] snapshot in
                        let text = snapshot.text
                        guard let self, token == self.generation, id == self.segmentID, self.speech else { return }
                        if !self.wakePhrases.isEmpty {
                            self.onPartial?(text)
                            return
                        }
                        self.partials[id] = snapshot
                        self.evidence.recognize(text)
                        self.confirmSpeech()
                        self.publishPartial()
                    }
                    live.onSpeechEvidence = { [weak self] detected in
                        guard let self, token == self.generation, id == self.segmentID, self.speech else { return }
                        self.detectorReportedQuiet = !detected
                        self.evidence.detect(detected)
                        self.confirmSpeech()
                    }
                    decoder = live
                    for buffer in segment { live.append(buffer) }
                }
            } else {
                activity.observeQuiet(frame.level)
                preRoll.append(frame.buffer)
                while preRoll.reduce(0, { $0 + Double($1.frameLength) / $1.format.sampleRate }) > 0.20 {
                    preRoll.removeFirst()
                }
            }
            return
        }

        segment.append(frame.buffer)
        decoder?.append(frame.buffer)
        segmentSeconds += seconds
        evidence.observe(voiced: frame.level >= threshold, seconds: seconds)
        if frame.level < threshold {
            quietSeconds += seconds
        } else {
            quietSeconds = 0
        }
        if callMode, !speechNotified, detectorReportedQuiet, !evidence.hasWords {
            // Learn steady room noise only after the system has classified it
            // as non-speech; a quiet speaker is not an ambient calibration.
            activity.observeQuiet(frame.level)
        }
        confirmSpeech()
        let gap = callMode ? Self.callGapSeconds : Self.gapSeconds
        if quietSeconds >= gap || segmentSeconds >= Self.maxSegmentSeconds, pendingDecoders.count < 2 {
            closeSegment()
        }
    }

    private func confirmSpeech() {
        guard callMode, evidence.takeStart() else { return }
        speechNotified = true
        utteranceAdmitted = true
        onDiagnostic?(
            "speech admitted: detector=\(evidence.detectorReportedSpeech), words=\(evidence.hasWords), acoustic=\(evidence.longestVoice)"
        )
        onSpeechStart?()
    }

    private func warmNextDecoder() {
        guard callMode, preparedDecoder == nil, let format = analyzerFormat else { return }
        let live = SpeechRecognitionSegment(locales: locales, format: format, detectSpeech: true)
        let token = generation
        live.onDiagnostic = { [weak self] message in
            guard let self, token == self.generation else { return }
            self.onDiagnostic?(message)
        }
        preparedDecoder = live
    }

    private func publishPartial() {
        transcript = partials.keys.sorted().reduce(committed) { SpeechText.join($0, partials[$1]?.text ?? "") }
        guard !callMode || utteranceAdmitted else { return }
        // An older segment can still be finalizing while a new one is live.
        // Do not promote a stable suffix across that provisional gap.
        let prefix = SpeechText.join(committed, partials[nextCompletion]?.confirmedPrefix ?? "")
        emitPartial(transcript, confirmedPrefix: transcript.hasPrefix(prefix) ? prefix : committed)
    }

    private func emitPartial(_ text: String, confirmedPrefix: String = "") {
        onPartial?(text)
        onPartialSnapshot?(SpeechPartialSnapshot(text: text, confirmedPrefix: confirmedPrefix))
    }

    /// Finalization never stops the audio pump. A continuation captured while
    /// an earlier range finalizes belongs to the same pending utterance; commit
    /// ranges in capture order before handing that utterance to the agent.
    private func closeSegment() {
        let id = segmentID
        let token = generation
        // Short replies ("对", "好", "yes") can end before the interruption
        // threshold. Decode them without pausing playback for a click or a breath.
        let eligible = !callMode || evidence.canFinalize
        let live = decoder
        decoder = nil
        if callMode, utteranceAdmitted { onEndpoint?() }
        speechNotified = false
        let frames = segment
        segment = []
        segmentSeconds = 0
        quietSeconds = 0
        speech = false
        guard !frames.isEmpty, let format = analyzerFormat else { return }

        let duration = frames.reduce(0.0) { $0 + Double($1.frameLength) } / max(1, format.sampleRate)
        guard duration >= Self.minSegmentSeconds, eligible, let live else {
            live?.cancel()
            warmNextDecoder()
            completions[id] = Completion(candidate: nil, failed: false, detectedSpeech: false)
            commitCompletedSegments()
            return
        }
        pendingDecoders[id] = live
        warmNextDecoder()
        finalizers[id] = Task { [weak self] in
            let winner = await live.finish()
            guard let self, token == self.generation, !Task.isCancelled else { return }
            self.pendingDecoders.removeValue(forKey: id)
            self.finalizers.removeValue(forKey: id)
            self.completions[id] = Completion(candidate: winner, failed: live.failed, detectedSpeech: live.detectedSpeech)
            self.commitCompletedSegments()
        }
    }

    private func commitCompletedSegments() {
        while let result = completions.removeValue(forKey: nextCompletion) {
            let id = nextCompletion
            partials.removeValue(forKey: nextCompletion)
            nextCompletion += 1
            if result.failed {
                onError?("听写打不开")
                return
            }
            if !wakePhrases.isEmpty {
                let text = result.candidate?.text ?? ""
                if id == segmentID { onPartial?(text) }
                if !text.isEmpty {
                    // Another PCM segment may already have started while the wake
                    // phrase was finalizing. Deliver confirmed results in capture order.
                    onUtterance?(text)
                    return
                }
                continue
            }
            guard let winner = result.candidate else { continue }
            if callMode {
                var words = CallSpeechEvidence()
                words.recognize(winner.text)
                guard words.hasWords else { continue }
                guard result.detectedSpeech
                    || (winner.confidence.isFinite && winner.confidence >= Self.minFinalConfidenceWithoutDetector) else {
                    onDiagnostic?("ignored low-confidence final text without speech detector evidence")
                    continue
                }
                if !utteranceAdmitted {
                    utteranceAdmitted = true
                    onSpeechStart?()
                    onEndpoint?()
                }
            }
            if language != winner.identifier {
                language = winner.identifier
                onLanguage?(language)
            }
            committed = SpeechText.join(committed, winner.text)
            if !callMode { onUtterance?(winner.text) }
        }
        if !wakePhrases.isEmpty { return }
        publishPartial()
        guard callMode, !speech, pendingDecoders.isEmpty, completions.isEmpty else { return }
        let text = committed
        if utteranceAdmitted { onUtterance?(text) }
        utteranceAdmitted = false
        committed = ""
        transcript = ""
    }
}

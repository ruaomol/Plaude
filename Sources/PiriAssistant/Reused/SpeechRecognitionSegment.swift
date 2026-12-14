import AVFoundation
import CoreMedia
import Speech

@available(macOS 26.0, *)
private protocol NativeTextResult: SpeechModuleResult {
    var text: AttributedString { get }
    var alternatives: [AttributedString] { get }
}

@available(macOS 26.0, *)
private protocol NativeTextModule: SpeechModule where Result: NativeTextResult {}

@available(macOS 26.0, *)
extension SpeechTranscriber.Result: NativeTextResult {}
@available(macOS 26.0, *)
extension SpeechTranscriber: NativeTextModule {}
@available(macOS 26.0, *)
extension DictationTranscriber.Result: NativeTextResult {}
@available(macOS 26.0, *)
extension DictationTranscriber: NativeTextModule {}

/// Independent native conversational transcribers, fed while speaking.
/// Each utterance gets fresh analyzers; neither a slow model nor cancellation may
/// leave the editor waiting forever for its results stream to terminate.
@available(macOS 26.0, *)
@MainActor final class SpeechRecognitionSegment {
    private final class Channel {
        let locale: Locale
        let wakeModel: Bool
        let detector: SpeechDetector?
        let analyzer: SpeechAnalyzer
        let input: AsyncStream<AnalyzerInput>
        let feed: AsyncStream<AnalyzerInput>.Continuation
        var pieces:
            [(start: Double, end: Double, text: String, confidence: Double, final: Bool, alternatives: [String])] = []
        var done = false
        var doneAt: Double?
        var prepared = false
        var failed = false
        init(_ locale: Locale, module: any SpeechModule, detectSpeech: Bool, wakeModel: Bool) {
            self.locale = locale
            self.wakeModel = wakeModel
            detector =
                detectSpeech
                ? SpeechDetector(detectionOptions: .init(sensitivityLevel: .medium), reportResults: true) : nil
            var modules: [any SpeechModule] = [module]
            if let detector { modules.append(detector) }
            analyzer = SpeechAnalyzer(
                modules: modules, options: .init(priority: .userInitiated, modelRetention: .lingering))
            (input, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        }
        var candidate: SpeechLanguageDecision.Candidate {
            let ordered = pieces.sorted { $0.start < $1.start }
            return .init(
                identifier: locale.identifier, text: ordered.map(\.text).reduce("") { SpeechText.join($0, $1) },
                confidence: SpeechLanguageDecision.meanConfidence(
                    ordered.map { ($0.confidence, max(0.001, $0.end - $0.start)) }))
        }

        func matchingAlternative(from phrases: [String: String]) -> String? {
            let ordered = pieces.sorted { $0.start < $1.start }
            guard ordered.contains(where: { !$0.alternatives.isEmpty }) else { return nil }
            let options = ordered.enumerated().map { index, piece in
                Set(([piece.text] + piece.alternatives).compactMap { text in
                    CallWakeWords.alternativeKey(text, isLastPiece: index == ordered.count - 1)
                }.filter { !$0.isEmpty })
            }
            guard options.allSatisfy({ !$0.isEmpty }) else { return nil }
            // Compare native alternatives in time order to configured complete
            // phrases. Retain only prefixes of those phrases, never a free-form
            // combination of alternatives or a loose phonetic match.
            var matches: [String] = []
            for (key, phrase) in phrases {
                var suffixes: Set<Substring> = [key[...]]
                for piece in options {
                    suffixes = Set(
                        suffixes.flatMap { suffix in
                            piece.compactMap { suffix.hasPrefix($0) ? suffix.dropFirst($0.count) : nil }
                        })
                    if suffixes.isEmpty { break }
                }
                if suffixes.contains("") { matches.append(phrase) }
            }
            return matches.count == 1 ? matches.first : nil
        }
    }
    private let channels: [Channel]
    private let wakePhrases: [String]
    private let wakeKeys: [String: String]
    private var jobs: [Task<Void, Never>] = []
    private var readers: [Task<Void, Never>] = []
    private var cancelled = false
    private var progressWaiters: [UUID: AsyncStream<Void>.Continuation] = [:]
    var onPartial: ((SpeechPartialSnapshot) -> Void)?
    var onSpeechEvidence: ((Bool) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    private(set) var detectedSpeech = false
    var failed: Bool { channels.allSatisfy(\.failed) }
    var completed: Bool { channels.allSatisfy(\.done) }

    static func makeWakeTranscriber(_ locale: Locale) -> DictationTranscriber {
        DictationTranscriber(
            locale: locale, contentHints: [.shortForm], transcriptionOptions: [],
            reportingOptions: [.volatileResults, .alternativeTranscriptions],
            attributeOptions: [.transcriptionConfidence])
    }

    nonisolated private static func wakeKey(_ text: String) -> String {
        let simplified = text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
        let folded = simplified.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "zh_CN"))
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    init(
        locales: [Locale], format: AVAudioFormat, detectSpeech: Bool = false, wakeLocales: [Locale] = [],
        wakePhrases: [String] = []
    ) {
        var models: [(Locale, any NativeTextModule)] = locales.map { locale in
            (
                locale,
                SpeechTranscriber(
                    locale: locale, transcriptionOptions: [],
                    reportingOptions: detectSpeech ? [.volatileResults, .fastResults] : [.volatileResults],
                    attributeOptions: [.transcriptionConfidence])
            )
        }
        models.append(contentsOf: wakeLocales.map { ($0, Self.makeWakeTranscriber($0)) })
        self.wakePhrases = wakePhrases
        wakeKeys = Dictionary(
            wakePhrases.map { (Self.wakeKey($0), $0) }.filter { !$0.0.isEmpty }, uniquingKeysWith: { first, _ in first }
        )
        channels = models.enumerated().map { index, model in
            Channel(
                model.0, module: model.1, detectSpeech: detectSpeech && index == 0, wakeModel: index >= locales.count)
        }
        for (channel, model) in zip(channels, models) {
            let detectionReader: Task<Void, Never>? = channel.detector.map { detector in
                Task { [weak self] in
                    do {
                        for try await result in detector.results {
                            guard let self, !self.cancelled else { return }
                            self.detectedSpeech = self.detectedSpeech || result.speechDetected
                            self.onSpeechEvidence?(result.speechDetected)
                        }
                    } catch {
                        if !Task.isCancelled { self?.onDiagnostic?("speech detection: \(error)") }
                    }
                }
            }
            if let detectionReader { readers.append(detectionReader) }
            let reader = read(model.1, for: channel)
            readers.append(reader)
            jobs.append(
                Task { [weak self] in
                    defer {
                        channel.doneAt = ProcessInfo.processInfo.systemUptime
                        channel.done = true
                        self?.notifyProgress()
                    }
                    do {
                        if channel.wakeModel {
                            let context = AnalysisContext()
                            context.contextualStrings[.general] = Array(wakePhrases.prefix(100))
                            try? await channel.analyzer.setContext(context)
                        }
                        try await channel.analyzer.prepareToAnalyze(in: format)
                        channel.prepared = true
                        self?.notifyProgress()
                        guard let self, !self.cancelled, !Task.isCancelled else { return }
                        // analyzeSequence waits for all submitted audio. Finalize only
                        // after consumption, then drain the framework's final revisions.
                        if let end = try await channel.analyzer.analyzeSequence(channel.input) {
                            try await channel.analyzer.finalizeAndFinish(through: end)
                        } else {
                            await channel.analyzer.cancelAndFinishNow()
                        }
                        await reader.value
                        await detectionReader?.value
                    } catch {
                        channel.failed = self?.isWakeRejection(error) != true
                        self?.notifyProgress()
                        self?.onDiagnostic?("analyze \(channel.locale.identifier): \(error)")
                        reader.cancel()
                        detectionReader?.cancel()
                        await channel.analyzer.cancelAndFinishNow()
                    }
                })
        }
    }

    private func read<Module: NativeTextModule>(_ module: Module, for channel: Channel) -> Task<Void, Never> {
        Task { [weak self] in
            do {
                for try await result in module.results {
                    guard let self, !self.cancelled else { return }
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let start = result.range.start.seconds
                    let end = CMTimeRangeGetEnd(result.range).seconds
                    guard start.isFinite, end.isFinite else { continue }
                    let confidence = SpeechLanguageDecision.meanConfidence(
                        result.text.runs.compactMap { run in
                            guard let value = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self] else {
                                return nil
                            }
                            return (Double(value), Double(result.text[run.range].characters.count))
                        })
                    let alternatives =
                        channel.wakeModel && result.isFinal ? result.alternatives.map { String($0.characters) } : []
                    // A revision replaces only its own range.
                    channel.pieces.removeAll { $0.end > start + 0.001 && $0.start < end - 0.001 }
                    if !text.isEmpty {
                        channel.pieces.append((start, end, text, confidence, result.isFinal, alternatives))
                    }
                    // The phrase-biased model can provisionally complete a
                    // repeated name before its second half is spoken.
                    if !channel.wakeModel {
                        let candidate = self.winner()
                        let chosen = self.channels.first { !$0.wakeModel && $0.locale.identifier == candidate?.identifier }
                        let prefix = chosen?.pieces.sorted { $0.start < $1.start }.prefix(while: \.final)
                            .reduce("") { SpeechText.join($0, $1.text) } ?? ""
                        self.onPartial?(.init(text: candidate?.text ?? "", confirmedPrefix: prefix))
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                channel.failed = self?.isWakeRejection(error) != true
                self?.notifyProgress()
                self?.onDiagnostic?("results \(channel.locale.identifier): \(error)")
            }
        }
    }
    func append(_ buffer: AVAudioPCMBuffer) {
        guard !cancelled else { return }
        for channel in channels where !channel.done {
            if let owned = PCMBufferSnapshot.copy(buffer) { channel.feed.yield(AnalyzerInput(buffer: owned)) }
        }
    }
    func prepare() async -> Bool {
        // Each analyzer buffers its own input during preparation. One ready
        // native channel can start capture; a slow secondary locale must not
        // hold the entire call at the ten-second preparation deadline.
        await waitForProgress(timeout: 10) {
            channels.contains(where: \.prepared) || channels.allSatisfy { $0.failed || $0.done }
        }
        return !cancelled && !Task.isCancelled && channels.contains(where: \.prepared)
    }
    private func notifyProgress() {
        for waiter in progressWaiters.values { waiter.yield() }
    }
    private func waitForProgress(timeout: Double, until ready: () -> Bool) async {
        guard !cancelled, !Task.isCancelled, !ready(), timeout > 0 else { return }
        let id = UUID()
        let (updates, waiter) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        progressWaiters[id] = waiter
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            waiter.finish()
        }
        defer {
            progressWaiters.removeValue(forKey: id)
            deadline.cancel()
            waiter.finish()
        }
        for await _ in updates {
            if cancelled || Task.isCancelled || ready() { return }
        }
    }
    private func winner() -> SpeechLanguageDecision.Candidate? {
        let values = channels.filter { !$0.wakeModel }.map(\.candidate)
        return SpeechLanguageDecision.choose(values).map { values[$0.index] }
    }

    private func confirmedWake() -> SpeechLanguageDecision.Candidate? {
        let ready = channels.filter { $0.done && !$0.failed && $0.pieces.allSatisfy(\.final) }
        let matches = ready.map(\.candidate).filter { CallWakeWords.matchesLeading($0.text, hints: wakePhrases) }
        if let exact = matches.last(where: { wakeKeys[Self.wakeKey($0.text)] != nil }) { return exact }
        if let best = SpeechLanguageDecision.choose(matches) { return matches[best.index] }
        for channel in ready where channel.wakeModel {
            if let phrase = channel.matchingAlternative(from: wakeKeys) {
                return .init(identifier: channel.locale.identifier, text: phrase, confidence: channel.candidate.confidence)
            }
        }
        return nil
    }

    private func isWakeRejection(_ error: Error) -> Bool {
        // A non-speech range can be rejected by all native models without the
        // recorder having failed. Treat that as a negative wake result.
        let failure = error as NSError
        return !wakePhrases.isEmpty && failure.domain == "SFSpeechErrorDomain"
            && failure.code == 1 && failure.localizedDescription == "RecogRejected"
    }

    func finish(timeout: Double = 6) async -> SpeechLanguageDecision.Candidate? {
        channels.forEach { $0.feed.finish() }
        let started = ProcessInfo.processInfo.systemUptime
        let isWake = !wakePhrases.isEmpty
        await waitForProgress(timeout: isWake ? min(timeout, 3) : timeout) {
            channels.allSatisfy(\.done) || (isWake && confirmedWake() != nil)
        }
        let resumed = ProcessInfo.processInfo.systemUptime
        if let completed = channels.compactMap(\.doneAt).max(), channels.allSatisfy(\.done) {
            let delivery = max(0, resumed - max(started, completed))
            onDiagnostic?("segment ready-to-delivery us=\(Int(delivery * 1_000_000))")
        }
        let result = cancelled ? nil : (isWake ? confirmedWake() : winner())
        onDiagnostic?(
            "segment finalized ms=\(Int((ProcessInfo.processInfo.systemUptime-started)*1000)) prepared=\(channels.filter(\.prepared).count) done=\(channels.filter(\.done).count) failed=\(channels.filter(\.failed).count)"
        )
        if channels.contains(where: { !$0.done }), !isWake || result == nil {
            onDiagnostic?("segment finalization deadline")
        }
        cancel()
        return result
    }
    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        for waiter in progressWaiters.values { waiter.finish() }
        channels.forEach { $0.feed.finish() }
        jobs.forEach { $0.cancel() }
        readers.forEach { $0.cancel() }
        for channel in channels { Task { await channel.analyzer.cancelAndFinishNow() } }
        jobs = []
        readers = []
    }
}

/// The old fixed RMS floor (0.008–0.025) discarded quiet microphones entirely.
/// Track their local noise instead; decoder input keeps the original waveform.
struct SpeechActivityGate {
    private(set) var noiseFloor: Float = 0.0004
    var threshold: Float { max(0.0006, noiseFloor * 2.5) }
    var continuationThreshold: Float { threshold * 0.55 }
    mutating func observeQuiet(_ level: Float) {
        noiseFloor = min(0.02, max(0.0001, noiseFloor * 0.98 + level * 0.02))
    }
}

enum SpeechText {
    static func join(_ head: String, _ tail: String) -> String {
        let piece = tail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !piece.isEmpty else { return head }
        guard !head.isEmpty else { return piece }
        func latin(_ c: Character?) -> Bool { c.map { $0.isASCII && ($0.isLetter || $0.isNumber) } ?? false }
        return head + (latin(head.last) || latin(piece.first) ? " " : "") + piece
    }
}

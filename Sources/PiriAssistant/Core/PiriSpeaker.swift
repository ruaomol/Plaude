import AVFoundation
import OSLog

/// Splits streaming LLM text into low-latency speakable segments.
/// Only the opening clause splits on a comma/pause so the first audio arrives early
/// without breaking full-sentence prosody on the rest of the reply.
enum PiriSentenceStreamer {
    struct Segment: Equatable {
        let text: String
        let isClause: Bool
    }

    private static let sentenceTerminators: Set<Character> = ["。", "！", "？", "!", "?", "；", ";", "\n", "…"]
    private static let clauseTerminators: Set<Character> = ["，", "、", "："]
    private static let minimumOpeningClauseCharacters = 7

    static func extract(
        from response: String,
        start: String.Index,
        allowOpeningClause: Bool,
        final: Bool
    ) -> (segments: [Segment], nextStart: String.Index, usedOpeningClause: Bool) {
        guard start <= response.endIndex else { return ([], response.endIndex, !allowOpeningClause) }
        var segments: [Segment] = []
        var segmentStart = start
        var index = start
        var consumedOpening = !allowOpeningClause

        while index < response.endIndex {
            let character = response[index]
            let next = response.index(after: index)
            let isLatinStop = character == "." && (next == response.endIndex ? final : response[next] == " ")
            if sentenceTerminators.contains(character) || isLatinStop {
                let sentence = String(response[segmentStart..<next])
                if !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    segments.append(Segment(text: sentence, isClause: false))
                    consumedOpening = true
                }
                segmentStart = next
            }
            index = next
        }

        if !final, !consumedOpening, segmentStart < response.endIndex {
            var cursor = segmentStart
            var count = 0
            while cursor < response.endIndex {
                let character = response[cursor]
                let next = response.index(after: cursor)
                if !character.isWhitespace { count += 1 }
                let isLatinClause = (character == "," || character == ":") && next < response.endIndex && response[next] == " "
                if count >= minimumOpeningClauseCharacters, clauseTerminators.contains(character) || isLatinClause {
                    let clauseEnd = isLatinClause ? response.index(after: next) : next
                    let clause = String(response[segmentStart..<clauseEnd])
                    if !clause.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        segments.append(Segment(text: clause, isClause: true))
                        segmentStart = clauseEnd
                        consumedOpening = true
                    }
                    break
                }
                cursor = next
            }
        }

        if final, segmentStart < response.endIndex {
            let tail = String(response[segmentStart...])
            if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                segments.append(Segment(text: tail, isClause: false))
                consumedOpening = true
            }
            segmentStart = response.endIndex
        }

        return (segments, final ? response.endIndex : segmentStart, consumedOpening)
    }
}

/// Streams synthesized replies through the capture graph so its echo canceller sees the playback.
@MainActor
final class PiriSpeaker: NSObject {
    private struct QueuedItem {
        let text: String
        let isClause: Bool
    }

    var onLevel: ((Double) -> Void)?
    var onDrained: ((UUID) -> Void)?

    private let graph: CallAudioGraph
    private let synthesizer = AVSpeechSynthesizer()
    private var warmupSynthesizer: AVSpeechSynthesizer?
    private var didPrewarm = false
    private let format = AVAudioFormat(standardFormatWithSampleRate: CallAudioGraph.playbackSampleRate, channels: 1)!
    private var queue: [QueuedItem] = []
    private var current: Int?
    private var currentUtterance: AVSpeechUtterance?
    private var serial = 0
    private var pendingBuffers = 0
    private var closed = true
    private var notifiedDrain = true
    private var generation = 0
    private var replyOwner: UUID?
    private var envelope: [(time: TimeInterval, level: Double)] = []
    private var scheduledEnd: TimeInterval = 0
    private var pausedAt: TimeInterval?
    private var meter: Timer?

    var voiceIdentifier = ""
    var rate: Float = AVSpeechUtteranceDefaultSpeechRate

    var isBusy: Bool { current != nil || !queue.isEmpty || pendingBuffers > 0 }

    init(graph: CallAudioGraph) {
        self.graph = graph
        super.init()
        synthesizer.delegate = self
    }

    /// Warms macOS neural TTS assets in the background so the first spoken reply avoids cold-start latency.
    func prewarm() {
        guard !didPrewarm else { return }
        didPrewarm = true
        let warmup = AVSpeechSynthesizer()
        warmupSynthesizer = warmup
        let utterance = AVSpeechUtterance(string: "好")
        utterance.voice = voice(for: "好")
        utterance.volume = 0
        warmup.write(utterance) { [weak self] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength == 0 else { return }
            DispatchQueue.main.async { self?.warmupSynthesizer = nil }
        }
    }

    /// Opens a new reply. Sentences may arrive while earlier ones are still playing.
    func begin(owner: UUID) {
        stop()
        replyOwner = owner
        closed = false
        notifiedDrain = false
    }

    func speak(_ sentence: String, isClause: Bool = false) {
        let text = Self.speakable(sentence)
        guard !closed, !text.isEmpty else { return }
        queue.append(QueuedItem(text: text, isClause: isClause))
        pump()
    }

    /// No more sentences follow; `onDrained` fires after the last sample plays.
    func close() {
        closed = true
        checkDrained()
    }

    func pause() {
        guard replyOwner != nil, pausedAt == nil else { return }
        pausedAt = ProcessInfo.processInfo.systemUptime
        graph.pausePlayback()
        stopMeter()
        onLevel?(0)
    }

    func resume() {
        guard let pausedAt else { return }
        self.pausedAt = nil
        let elapsed = ProcessInfo.processInfo.systemUptime - pausedAt
        envelope = envelope.map { ($0.time + elapsed, $0.level) }
        if scheduledEnd > 0 { scheduledEnd += elapsed }
        graph.resumePlayback()
        if pendingBuffers > 0, !envelope.isEmpty { startMeter() }
    }

    func stop() {
        generation += 1
        // Retire queued PCM on the audio device before waiting for synthesis to cancel.
        graph.stopPlayback()
        replyOwner = nil
        queue.removeAll()
        current = nil
        currentUtterance = nil
        pendingBuffers = 0
        closed = true
        notifiedDrain = true
        synthesizer.stopSpeaking(at: .immediate)
        envelope.removeAll()
        scheduledEnd = 0
        pausedAt = nil
        stopMeter()
        onLevel?(0)
    }

    // MARK: Synthesis

    nonisolated private static let firstChunkThreshold = 384   // ~8ms @ 48kHz for instant voice onset
    nonisolated private static let steadyChunkThreshold = 1200 // ~25ms @ 48kHz to avoid micro-buffer jitter

    private func pump() {
        guard current == nil, !queue.isEmpty else { return }
        let item = queue.removeFirst()
        let utterance = AVSpeechUtterance(string: item.text)
        utterance.voice = voice(for: item.text)
        utterance.rate = rate
        utterance.pitchMultiplier = 1.0
        utterance.postUtteranceDelay = item.isClause ? 0.0 : 0.025
        let token = generation
        serial += 1
        let id = serial
        current = id
        currentUtterance = utterance
        let target = format

        var converter: AVAudioConverter?
        var stagedSamples: [Float] = []
        stagedSamples.reserveCapacity(Self.steadyChunkThreshold * 2)
        var sentFirstChunk = false

        let flushStaged: ([Float]) -> Void = { [weak self] samples in
            guard !samples.isEmpty else { return }
            let levels = Self.envelope(of: samples, sampleRate: target.sampleRate)
            DispatchQueue.main.async { self?.schedule(samples, levels: levels, token: token, utteranceID: id) }
        }

        synthesizer.write(utterance) { [weak self] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                if let converter, let tail = Self.flushConverter(converter, to: target),
                   let channel = tail.floatChannelData?[0] {
                    stagedSamples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(tail.frameLength)))
                }
                if !stagedSamples.isEmpty {
                    let remaining = stagedSamples
                    stagedSamples.removeAll(keepingCapacity: false)
                    flushStaged(remaining)
                }
                DispatchQueue.main.async { self?.utteranceFinished(id) }
                return
            }

            if let direct = Self.directFloatSamples(from: pcm, matching: target) {
                stagedSamples.append(contentsOf: direct)
            } else {
                if converter == nil || converter?.inputFormat != pcm.format {
                    converter = AVAudioConverter(from: pcm.format, to: target)
                }
                if let converter, let converted = Self.convert(pcm, with: converter, to: target),
                   let channel = converted.floatChannelData?[0] {
                    stagedSamples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(converted.frameLength)))
                }
            }

            let threshold = sentFirstChunk ? Self.steadyChunkThreshold : Self.firstChunkThreshold
            if stagedSamples.count >= threshold {
                sentFirstChunk = true
                let batch = stagedSamples
                stagedSamples.removeAll(keepingCapacity: true)
                flushStaged(batch)
            }
        }
    }

    private func schedule(_ samples: [Float], levels: [Double], token: Int, utteranceID: Int) {
        guard token == generation, current == utteranceID, !samples.isEmpty else { return }
        pendingBuffers += 1
        let duration = Double(samples.count) / format.sampleRate
        graph.playCharacterPCM(samples, completion: { [weak self] in
            DispatchQueue.main.async { self?.bufferPlayed(token) }
        }, failure: { error in
            Logger(subsystem: "local.piri.assistant", category: "SpeechPlayback")
                .error("Reply playback failed: \(error.localizedDescription, privacy: .public)")
        }, scheduled: { [weak self] in
            let now = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async { self?.trackPlayback(levels, duration: duration, now: now, token: token) }
        })
    }

    private func trackPlayback(_ levels: [Double], duration: TimeInterval, now: TimeInterval, token: Int) {
        guard token == generation, pendingBuffers > 0 else { return }
        let start = max(min(now, pausedAt ?? now) + 0.02, scheduledEnd)
        for (index, level) in levels.enumerated() {
            envelope.append((start + Double(index) * Self.window, level))
        }
        scheduledEnd = start + duration
        if pausedAt == nil { startMeter() }
    }

    private func bufferPlayed(_ token: Int) {
        guard token == generation else { return }
        pendingBuffers = max(0, pendingBuffers - 1)
        checkDrained()
    }

    private func utteranceFinished(_ id: Int) {
        guard current == id else { return }
        current = nil
        currentUtterance = nil
        pump()
        checkDrained()
    }

    private func checkDrained() {
        guard closed, !notifiedDrain, !isBusy, let replyOwner else { return }
        notifiedDrain = true
        stopMeter()
        onLevel?(0)
        let token = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token else { return }
            self.onDrained?(replyOwner)
        }
    }

    // MARK: Metering

    nonisolated private static let window = 0.02

    private func startMeter() {
        guard meter == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        meter = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopMeter() {
        meter?.invalidate()
        meter = nil
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        while envelope.count > 1, envelope[1].time <= now { envelope.removeFirst() }
        guard let first = envelope.first, first.time <= now + Self.window, now < first.time + 2 * Self.window else {
            onLevel?(0)
            return
        }
        onLevel?(first.level)
    }

    nonisolated static func envelope(of samples: [Float], sampleRate: Double) -> [Double] {
        guard !samples.isEmpty else { return [] }
        let step = max(1, Int(sampleRate * window))
        let count = samples.count
        return stride(from: 0, to: count, by: step).map { start in
            let end = min(count, start + step)
            var sum: Float = 0
            for index in start..<end { sum += samples[index] * samples[index] }
            let rms = sqrt(sum / Float(max(1, end - start)))
            // Perceptual mapping: speech RMS sits roughly between 0.01 and 0.3.
            return Double(min(1, max(0, (20 * log10(max(rms, 1e-5)) + 48) / 40)))
        }
    }

    private nonisolated static func directFloatSamples(
        from buffer: AVAudioPCMBuffer,
        matching target: AVAudioFormat
    ) -> UnsafeBufferPointer<Float>? {
        guard buffer.format.sampleRate == target.sampleRate,
              buffer.format.channelCount == 1,
              buffer.format.commonFormat == .pcmFormatFloat32,
              !buffer.format.isInterleaved,
              let channel = buffer.floatChannelData?[0]
        else { return nil }
        return UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
    }

    private nonisolated static func convert(_ buffer: AVAudioPCMBuffer, with converter: AVAudioConverter,
                                            to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 256)
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }

    private nonisolated static func flushConverter(_ converter: AVAudioConverter,
                                                   to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024) else { return nil }
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, outStatus in
            outStatus.pointee = .endOfStream
            return nil
        }
        guard status != .error, output.frameLength > 0 else { return nil }
        return output
    }

    // MARK: Voices

    func resolvedVoice(for sampleText: String = "你好") -> AVSpeechSynthesisVoice? {
        voice(for: sampleText)
    }

    private func voice(for text: String) -> AVSpeechSynthesisVoice? {
        let language = PiriReplyLanguage.detect(in: text)
        if !voiceIdentifier.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: voiceIdentifier),
           language.map({ chosen.language.hasPrefix($0) }) ?? true {
            return chosen
        }
        return Self.bestVoice(language: language ?? "zh")
    }

    nonisolated static func isLegacyFormantOrSuperCompact(_ voice: AVSpeechSynthesisVoice) -> Bool {
        let id = voice.identifier
        return id.hasPrefix("com.apple.eloquence.") || id.hasPrefix("com.apple.voice.super-compact.")
    }

    nonisolated private static func voiceScore(_ voice: AVSpeechSynthesisVoice, preferredRegion: String?) -> (Int, Int, Int, Int) {
        let id = voice.identifier.lowercased()
        let name = voice.name.lowercased()
        let isSiriNatural = id.contains("siri.natural")
        let isNeuralBundle = id.contains("neural") || id.contains("_premium")
        let qualityTier: Int
        if voice.quality.rawValue >= AVSpeechSynthesisVoiceQuality.premium.rawValue {
            qualityTier = 4
        } else if voice.quality == .enhanced && (isSiriNatural || isNeuralBundle) {
            qualityTier = 3
        } else if voice.quality == .enhanced {
            qualityTier = 2
        } else {
            qualityTier = isLegacyFormantOrSuperCompact(voice) ? 0 : 1
        }

        let regionTier = preferredRegion.map { voice.language == $0 ? 1 : 0 } ?? 0
        let preferredNames = ["yue", "悦", "lilian", "lili", "莉莉", "yun", "云", "han", "涵", "linfei", "samantha", "ava", "zoe", "kyoko", "otoja"]
        let nameTier = preferredNames.enumerated().first { _, token in
            id.contains(token) || name.contains(token)
        }.map { preferredNames.count - $0.offset } ?? 0
        let naturalTier = isSiriNatural ? 2 : (isNeuralBundle ? 1 : 0)
        return (qualityTier, regionTier, naturalTier, nameTier)
    }

    static func bestVoice(language: String) -> AVSpeechSynthesisVoice? {
        let preferredRegion = ["zh": "zh-CN", "en": "en-US", "ja": "ja-JP"][language]
        let allCandidates = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) }
        let filtered = allCandidates.filter { !isLegacyFormantOrSuperCompact($0) }
        let pool = filtered.isEmpty ? allCandidates : filtered
        return pool.max { lhs, rhs in
            voiceScore(lhs, preferredRegion: preferredRegion) < voiceScore(rhs, preferredRegion: preferredRegion)
        } ?? AVSpeechSynthesisVoice(language: preferredRegion ?? language)
    }

    struct VoiceOption: Equatable, Sendable {
        let identifier: String
        let title: String
    }

    nonisolated static func selectableVoices(including selectedIdentifier: String = "") -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { voice in
                if !selectedIdentifier.isEmpty && voice.identifier == selectedIdentifier { return true }
                guard ["zh", "en", "ja"].contains(String(voice.language.prefix(2))),
                      !voice.voiceTraits.contains(.isNoveltyVoice),
                      !isLegacyFormantOrSuperCompact(voice)
                else { return false }
                return true
            }
            .sorted { first, second in
                let langOrder = { (lang: String) -> Int in
                    if lang.hasPrefix("zh") { return 0 }
                    if lang.hasPrefix("en") { return 1 }
                    return 2
                }
                let l0 = langOrder(first.language), l1 = langOrder(second.language)
                if l0 != l1 { return l0 < l1 }
                let s0 = voiceScore(first, preferredRegion: nil)
                let s1 = voiceScore(second, preferredRegion: nil)
                if s0 != s1 { return s0 > s1 }
                return first.name < second.name
            }
    }

    nonisolated static func selectableVoiceOptions(including selectedIdentifier: String = "") -> [VoiceOption] {
        selectableVoices(including: selectedIdentifier).map {
            VoiceOption(identifier: $0.identifier, title: "\($0.name)（\($0.language)）")
        }
    }

    static func speakable(_ text: String) -> String {
        var value = text
        for token in ["**", "__", "`", "#", "> ", "* ", "- "] { value = value.replacingOccurrences(of: token, with: " ") }
        value = value.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        value = value.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension PiriSpeaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // Retain the object through the dispatch. The main queue only compares its identity.
        nonisolated(unsafe) let completed = utterance
        Task { @MainActor [weak self] in
            // Most voices emit an empty final buffer. Allow its PCM tail to reach the main
            // queue before retiring the utterance in the delegate-only fallback.
            try? await Task.sleep(for: .milliseconds(40))
            guard let self, let current = self.current, self.currentUtterance === completed else { return }
            self.utteranceFinished(current)
        }
    }
}

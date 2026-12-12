import Foundation
import PiKit

@MainActor protocol BotVoiceOutput: AnyObject {
    var onSpeaking: ((Bool, String) -> Void)? { get set }
    var onLevel: ((Float) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    var isDrained: Bool { get }
    func enqueue(_ text: String, speaker: String)
    func stop()
    func setMuted(_ muted: Bool)
}

extension BotVoiceOutput { var isDrained: Bool { true } }

/// Bot and Small C share the original phoneme bank, multilingual pronunciation,
/// pitch contours and voice clock. PCM uses the call's existing duplex graph;
/// there is no system TTS voice, extra model or second audio device.
@MainActor final class BotVoiceSpeech: BotVoiceOutput {
    var onSpeaking: ((Bool, String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onError: ((String) -> Void)?
    typealias Schedule = ([Float], Double, @escaping () -> Void) -> Void
    private let graph: ClawdAudioGraph
    private let schedule: Schedule?
    private let preferences: InterfacePreferences
    private let bank: ClawdAudio
    private var queue: [(String, String)] = []
    private var generation = UUID()
    private var writing = false, muted = false
    private var pending = 0
    private var lane = 0
    private var clock = ClawdVoiceClock()
    var isDrained: Bool { !writing && pending == 0 && queue.isEmpty }
    init(graph: ClawdAudioGraph, preferences: InterfacePreferences? = nil, schedule: Schedule? = nil) {
        self.graph = graph; self.schedule = schedule
        let preferences = preferences ?? InterfacePreferences()
        self.preferences = preferences
        bank = ClawdAudio(preferences: preferences, dryRun: true, graph: graph)
        ClawdPhonemizer.shared.warmUp()
    }
    func setMuted(_ muted: Bool) { self.muted = muted; if muted { stop() } }
    func enqueue(_ text: String, speaker: String) {
        guard !muted, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        queue.append((text, speaker)); pump()
    }
    private func pump() {
        guard !muted, !writing, !queue.isEmpty else { return }
        let (text, speaker) = queue.removeFirst(), token = generation
        writing = true
        let language = ClawdPhonemizer.language(for: text, fallback: "zh")
        ClawdPhonemizer.shared.units(text, language: language) { [weak self] units in
            guard let self, self.generation == token, !self.muted else { return }
            self.render(text, units: units, speaker: speaker, token: token)
        }
    }
    private func render(_ text: String, units: [ClawdSpeechUnit], speaker: String, token: UUID) {
        let byOffset = Dictionary(grouping: units, by: \.at)
        let now = ProcessInfo.processInfo.systemUptime, start = now + 0.02
        if clock.end < start - 2 { clock.reset(start) }
        let lagScale = max(1, units.map { 1 / ClawdVoiceTempo.multiplier(for: $0.language) }.max() ?? 1)
        var scheduled = 0
        for (offset, code) in text.utf16.enumerated() {
            if let scalar = UnicodeScalar(code) { clock.mark(Character(String(scalar))) }
            for unit in byOffset[offset] ?? [] {
                guard let time = clock.place(now: start, weak: unit.weak, final: unit.position >= unit.count - 2,
                    rate: ClawdVoiceTempo.rate(preferences.clawdVoiceRate, language: unit.language), length: bank.length(of: unit), lagScale: lagScale) else { continue }
                let samples = bank.voiceSamples(for: unit)
                guard !samples.isEmpty else { continue }
                scheduled += 1; pending += 1
                let first = scheduled == 1, volume = Float(preferences.clawdSoundVolume)
                // Small C's 735-frame envelope follows scheduled PCM, rather
                // than a synthetic pulse or an additional model response.
                for at in stride(from: 0, to: samples.count, by: 735) {
                    let chunk = samples[at..<min(samples.count, at + 735)]
                    let rms = sqrt(chunk.reduce(Float(0)) { $0 + $1 * $1 } / Float(chunk.count)) * volume
                    DispatchQueue.main.asyncAfter(deadline: .now() + max(0, time - now) + Double(at) / 22050) { [weak self] in
                        guard let self, self.generation == token else { return }
                        if first && at == 0 { self.onSpeaking?(true, speaker) }
                        self.onLevel?(min(1, rms * 5))
                    }
                }
                let completion: () -> Void = { [weak self] in
                    Task { @MainActor in
                        guard let self, self.generation == token else { return }
                        self.pending = max(0, self.pending - 1)
                        if self.pending == 0 { self.finish(speaker: speaker) }
                    }
                }
                if let schedule { schedule(samples, time, completion) }
                else {
                    // The same six voice lanes as Small C allow natural
                    // phoneme overlap without replacing an earlier unit.
                    let index = lane; lane = (lane + 1) % 6
                    graph.play(samples, index: index, at: time, voice: true, volume: volume, completion: completion, failure: { [weak self] _ in
                        Task { @MainActor in
                            guard let self, self.generation == token else { return }
                            self.stop(); self.onError?("语音播放失败，可以继续查看文字。")
                        }
                    })
                }
            }
        }
        // Pronounce the next stable chunk while earlier PCM is playing.
        // The shared voice clock places it after already scheduled speech.
        writing = false; pump()
        if pending == 0 { finish(speaker: speaker) }
    }
    private func finish(speaker: String) {
        guard !writing, queue.isEmpty, pending == 0 else { return }
        onLevel?(0); onSpeaking?(false, speaker)
    }
    func stop() {
        generation = UUID(); queue = []; writing = false; pending = 0; lane = 0
        clock.reset(); graph.stop(voiceOnly: true); onLevel?(0); onSpeaking?(false, "")
    }
}

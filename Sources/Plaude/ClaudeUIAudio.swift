import AppKit
import AVFAudio

/// Subtle, restrained procedural acoustic feedback designed for Claude Desktop's
/// warm-paper aesthetic: muted wood/paper transients with soft lowpass damping,
/// zero harsh digital beeps, lazy hardware startup, and automatic idle pause.
enum ClaudeUICue: String, CaseIterable {
    case launch, discovery, installed, shared
    case modeSwitch
    case send
    case softTap
    case panelOpen
    case panelClose
    case complete
    case characterTick
    case characterLock
    case attention, allow, decline, copy, teammate, handoff, workspaceTab, settled

    var minimumInterval: Double {
        switch self {
        case .launch, .installed, .shared: 0.65
        case .discovery: 0.12
        case .characterTick: 0.035
        case .softTap: 0.05
        case .modeSwitch, .panelOpen, .panelClose: 0.08
        case .send, .characterLock: 0.12
        case .complete: 2.5
        case .attention: 1.4
        case .allow, .decline, .copy: 0.18
        case .teammate, .handoff, .settled: 0.85
        case .workspaceTab: 0.12
        }
    }
}

@MainActor final class ClaudeUIAudio {
    static let shared = ClaudeUIAudio()

    private let silentProcess = ProcessInfo.processInfo.environment["PLAUDE_CLAWD_SILENT_TESTS"] == "1"
    private let worker = Worker()
    private var enabled = true
    private var volume: Float = 0.72
    private var lastPlayed: [ClaudeUICue: Double] = [:]

    func configure(enabled: Bool, volume: Double) {
        self.enabled = enabled
        self.volume = Float(min(1, max(0, volume)))
        if !enabled || self.volume <= 0.001 {
            worker.stop()
        }
    }

    func play(_ cue: ClaudeUICue) {
        guard !silentProcess, enabled, volume > 0.001 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastPlayed[cue], now - last < cue.minimumInterval { return }
        lastPlayed[cue] = now
        worker.play(cue, gain: volume)
    }

    #if DEBUG
    /// Run the same graph, buffer cache and scheduling path without opening a speaker.
    nonisolated static func offlineMix(_ cues: [ClaudeUICue], gain: Float) throws -> [[Float]] {
        try Worker().capture(cues, gain: gain)
    }
    #endif

    private final class Worker: @unchecked Sendable {
        private let queue = DispatchQueue(label: "local.plaude.ui-audio", qos: .userInitiated)
        private let sampleRate = 22050.0
        private var engine: AVAudioEngine?
        private var players: [AVAudioPlayerNode] = []
        private var buffers: [ClaudeUICue: AVAudioPCMBuffer] = [:]
        private var nextPlayer = 0
        private var idleStop: DispatchWorkItem?

        func play(_ cue: ClaudeUICue, gain: Float) {
            queue.async { [weak self] in
                self?.renderAndPlay(cue, gain: gain)
            }
        }

        func stop() {
            queue.async { [weak self] in
                self?.stopEngine()
            }
        }

        #if DEBUG
        func capture(_ cues: [ClaudeUICue], gain: Float) throws -> [[Float]] {
            let engine = ensureEngine()
            let frames = AVAudioFrameCount(sampleRate * 0.69)
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: frames)
            try engine.start()
            defer { stopEngine(); engine.stop() }
            let result = AVAudioPCMBuffer(pcmFormat:format, frameCapacity:frames)!
            return try cues.map { cue in
                renderAndPlay(cue, gain:gain)
                guard try engine.renderOffline(frames, to:result) == .success else {
                    throw CocoaError(.fileWriteUnknown)
                }
                return Array(UnsafeBufferPointer(start:result.floatChannelData![0], count:Int(result.frameLength)))
            }
        }
        #endif

        private func renderAndPlay(_ cue: ClaudeUICue, gain: Float) {
            guard let buffer = buffer(for: cue) else { return }
            let engine = ensureEngine()
            engine.mainMixerNode.outputVolume = gain
            if !engine.isRunning {
                do { try engine.start() } catch {
                    // An audio-route change can invalidate the paused graph.
                    self.engine = nil; players = []
                    let fresh = ensureEngine()
                    fresh.mainMixerNode.outputVolume = gain
                    do { try fresh.start() } catch { return }
                }
            }
            guard !players.isEmpty else { return }
            let player = players[nextPlayer % players.count]
            nextPlayer = (nextPlayer + 1) % players.count
            if player.isPlaying { player.stop() }
            player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            player.play()
            if engine.isInManualRenderingMode != true { scheduleIdleStop() }
        }

        private func ensureEngine() -> AVAudioEngine {
            if let engine { return engine }
            let value = AVAudioEngine()
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
            var pool: [AVAudioPlayerNode] = []
            for _ in 0..<4 {
                let node = AVAudioPlayerNode()
                value.attach(node)
                value.connect(node, to: value.mainMixerNode, format: format)
                pool.append(node)
            }
            engine = value
            players = pool
            return value
        }

        private func scheduleIdleStop() {
            idleStop?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.stopEngine() }
            idleStop = item
            queue.asyncAfter(deadline: .now() + 4.5, execute: item)
        }

        private func stopEngine() {
            idleStop?.cancel()
            idleStop = nil
            players.forEach { $0.stop() }
            if engine?.isRunning == true { engine?.pause() }
        }

        private func buffer(for cue: ClaudeUICue) -> AVAudioPCMBuffer? {
            if let cached = buffers[cue] { return cached }
            let samples = ClaudeUIAudio.synthesize(cue, sampleRate: sampleRate)
            guard !samples.isEmpty,
                  let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
                  let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
                return nil
            }
            buf.frameLength = AVAudioFrameCount(samples.count)
            if let channel = buf.floatChannelData?[0] {
                for i in 0..<samples.count { channel[i] = samples[i] }
            }
            buffers[cue] = buf
            return buf
        }
    }

    /// Warm, lowpass-shaped procedural micro-foley.
    nonisolated static func synthesize(_ cue: ClaudeUICue, sampleRate: Double = 22050.0) -> [Float] {
        switch cue {
        case .launch:
            return mix(duration: 0.435, sampleRate: sampleRate, layers: [
                .noise(at: 0, dur: 0.052, cutoff: 1070, q: 0.75, vol: 0.05, attack: 0.011),
                .tone(at: 0, dur: 0.305, f0: 290, f1: 293.66, vol: 0.17, attack: 0.012, cutoff: 940),
                .tone(at: 0.063, dur: 0.357, f0: 438, f1: 440, vol: 0.128, attack: 0.012, cutoff: 1050),
                .tone(at: 0.108, dur: 0.31, f0: 660, f1: 659.25, vol: 0.055, attack: 0.015, cutoff: 1150)
            ])
        case .discovery:
            return mix(duration: 0.111, sampleRate: sampleRate, layers: [
                .noise(at: 0, dur: 0.042, cutoff: 1510, q: 0.82, vol: 0.085, attack: 0.004),
                .tone(at: 0.009, dur: 0.098, f0: 410, f1: 330, vol: 0.16, attack: 0.003, cutoff: 880)
            ])
        case .installed:
            return mix(duration: 0.266, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.115, f0: 373, f1: 367, vol: 0.17, attack: 0.004, cutoff: 1200),
                .tone(at: 0.055, dur: 0.204, f0: 554, f1: 551, vol: 0.15, attack: 0.007, cutoff: 1280)
            ])
        case .shared:
            return mix(duration: 0.197, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.15, f0: 390, f1: 392, vol: 0.14, attack: 0.008, cutoff: 940),
                .tone(at: 0.038, dur: 0.155, f0: 587, f1: 584, vol: 0.09, attack: 0.01, cutoff: 1080)
            ])
        // The same felted A/D/E voicing throughout. Short answers have
        // opposite pitch contours. Longer intervals are reserved for events.
        case .attention:
            return mix(duration: 0.245, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.138, f0: 438, f1: 440, vol: 0.082, attack: 0.009, cutoff: 1040),
                .tone(at: 0.078, dur: 0.164, f0: 584, f1: 587.33, vol: 0.068, attack: 0.012, cutoff: 1230)
            ])
        case .allow:
            return mix(duration: 0.105, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.045, f0: 302, f1: 285, vol: 0.105, attack: 0.002, cutoff: 890),
                .tone(at: 0.024, dur: 0.078, f0: 431, f1: 440, vol: 0.079, attack: 0.004, cutoff: 1140)
            ])
        case .decline:
            return mix(duration: 0.097, sampleRate: sampleRate, layers: [
                .noise(at: 0, dur: 0.035, cutoff: 810, q: 1.6, vol: 0.055, attack: 0.002),
                .tone(at: 0, dur: 0.094, f0: 323, f1: 190, vol: 0.116, attack: 0.003, cutoff: 730)
            ])
        case .copy:
            return mix(duration: 0.061, sampleRate: sampleRate, layers: [
                .noise(at: 0, dur: 0.024, cutoff: 1590, q: 1.4, vol: 0.063, attack: 0.002),
                .tone(at: 0.018, dur: 0.041, f0: 515, f1: 388, vol: 0.083, attack: 0.0018, cutoff: 1230)
            ])
        case .teammate:
            return mix(duration: 0.25, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.098, f0: 284, f1: 293.66, vol: 0.10, attack: 0.005, cutoff: 850),
                .tone(at: 0.047, dur: 0.135, f0: 436, f1: 440, vol: 0.078, attack: 0.006, cutoff: 1050),
                .tone(at: 0.101, dur: 0.148, f0: 655, f1: 659.25, vol: 0.058, attack: 0.008, cutoff: 1250)
            ])
        case .handoff:
            return mix(duration: 0.134, sampleRate: sampleRate, layers: [
                .noise(at: 0, dur: 0.086, cutoff: 980, q: 1.3, vol: 0.056, attack: 0.011),
                .tone(at: 0, dur: 0.068, f0: 223, f1: 265, vol: 0.08, attack: 0.005, cutoff: 740),
                .tone(at: 0.051, dur: 0.080, f0: 329.63, f1: 370, vol: 0.09, attack: 0.006, cutoff: 840)
            ])
        case .workspaceTab:
            return mix(duration: 0.044, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.041, f0: 380, f1: 246, vol: 0.087, attack: 0.002, cutoff: 920),
                .noise(at: 0.001, dur: 0.019, cutoff: 1130, q: 1.7, vol: 0.038, attack: 0.001)
            ])
        case .settled:
            return mix(duration: 0.29, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.205, f0: 589, f1: 587.33, vol: 0.075, attack: 0.009, cutoff: 1090),
                .tone(at: 0.065, dur: 0.222, f0: 442, f1: 440, vol: 0.07, attack: 0.011, cutoff: 890),
                .tone(at: 0.07, dur: 0.198, f0: 294, f1: 293.66, vol: 0.054, attack: 0.012, cutoff: 760)
            ])
        case .modeSwitch:
            return mix(duration: 0.046, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.036, f0: 330, f1: 235, vol: 0.13, attack: 0.002, cutoff: 1050),
                .noise(at: 0, dur: 0.014, cutoff: 1200, q: 1.4, vol: 0.045, attack: 0.001)
            ])
        case .send:
            return mix(duration: 0.068, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.056, f0: 275, f1: 425, vol: 0.13, attack: 0.004, cutoff: 1100),
                .noise(at: 0.002, dur: 0.028, cutoff: 950, q: 1.2, vol: 0.032, attack: 0.004)
            ])
        case .softTap:
            return mix(duration: 0.030, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.024, f0: 430, f1: 300, vol: 0.10, attack: 0.0015, cutoff: 1150)
            ])
        case .panelOpen:
            return mix(duration: 0.052, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.044, f0: 235, f1: 315, vol: 0.095, attack: 0.005, cutoff: 920)
            ])
        case .panelClose:
            return mix(duration: 0.046, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.040, f0: 300, f1: 215, vol: 0.09, attack: 0.004, cutoff: 880)
            ])
        case .complete:
            return mix(duration: 0.19, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.13, f0: 523.25, f1: 523.25, vol: 0.095, attack: 0.006, cutoff: 1200),
                .tone(at: 0.042, dur: 0.145, f0: 783.99, f1: 783.99, vol: 0.075, attack: 0.008, cutoff: 1250)
            ])
        case .characterTick:
            return mix(duration: 0.026, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.020, f0: 520, f1: 390, vol: 0.11, attack: 0.0012, cutoff: 1350)
            ])
        case .characterLock:
            return mix(duration: 0.088, sampleRate: sampleRate, layers: [
                .tone(at: 0, dur: 0.040, f0: 250, f1: 165, vol: 0.14, attack: 0.002, cutoff: 900),
                .tone(at: 0.028, dur: 0.054, f0: 490, f1: 560, vol: 0.11, attack: 0.003, cutoff: 1350)
            ])
        }
    }

    struct Layer {
        let isNoise: Bool
        let at: Double
        let dur: Double
        let f0: Double
        let f1: Double
        let vol: Double
        let attack: Double
        let cutoff: Double
        let q: Double

        static func tone(at: Double, dur: Double, f0: Double, f1: Double, vol: Double, attack: Double, cutoff: Double) -> Layer {
            Layer(isNoise: false, at: at, dur: dur, f0: f0, f1: f1, vol: vol, attack: attack, cutoff: cutoff, q: 0.707)
        }
        static func noise(at: Double, dur: Double, cutoff: Double, q: Double, vol: Double, attack: Double) -> Layer {
            Layer(isNoise: true, at: at, dur: dur, f0: cutoff, f1: cutoff, vol: vol, attack: attack, cutoff: cutoff, q: q)
        }
    }

    nonisolated static func mix(duration: Double, sampleRate: Double, layers: [Layer]) -> [Float] {
        let total = max(1, Int(ceil(duration * sampleRate)))
        var out = [Float](repeating: 0, count: total)
        var rng: UInt32 = 2463534242
        for layer in layers {
            let start = max(0, Int(layer.at * sampleRate))
            let count = max(1, Int(layer.dur * sampleRate))
            var phase = 0.0
            var lp = Lowpass(cutoff: layer.cutoff, q: layer.q, sampleRate: sampleRate, bandpass: layer.isNoise)
            for i in 0..<count where start + i < total {
                let t = Double(i) / sampleRate
                let p = min(1, t / max(0.0001, layer.dur))
                let raw: Double
                if layer.isNoise {
                    rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5
                    raw = Double(rng) / Double(UInt32.max) * 2 - 1
                } else {
                    let freq = layer.f0 * pow(max(20, layer.f1) / max(20, layer.f0), p)
                    phase += freq / sampleRate
                    // Blend sine with subtle 2nd harmonic warmth.
                    let s = sin(phase * 2 * .pi)
                    raw = s * 0.88 + sin(phase * 4 * .pi) * 0.12
                }
                let filtered = lp.process(raw)
                let env: Double
                if t < layer.attack {
                    env = sin((t / max(0.0001, layer.attack)) * (.pi * 0.5)) * layer.vol
                } else {
                    let rem = (t - layer.attack) / max(0.0001, layer.dur - layer.attack)
                    env = layer.vol * pow(1 - min(1, rem), 2.3)
                }
                out[start + i] += Float(filtered * env)
            }
        }
        return out.map { min(0.5, max(-0.5, $0)) }
    }

    private struct Lowpass {
        let b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        init(cutoff: Double, q: Double, sampleRate: Double, bandpass: Bool) {
            let w = 2 * .pi * min(sampleRate * 0.44, max(30, cutoff)) / sampleRate
            let c = cos(w), alpha = sin(w) / (2 * max(0.15, q)), a0 = 1 + alpha
            if bandpass {
                b0 = alpha / a0; b1 = 0; b2 = -alpha / a0
            } else {
                b0 = ((1 - c) * 0.5) / a0; b1 = (1 - c) / a0; b2 = ((1 - c) * 0.5) / a0
            }
            a1 = (-2 * c) / a0
            a2 = (1 - alpha) / a0
        }
        mutating func process(_ x: Double) -> Double {
            let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x; y2 = y1; y1 = y
            return y
        }
    }
}

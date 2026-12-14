import AppKit
import AVFAudio
import PiriAssistant

/// Subtle, restrained physical craft-desk foley designed for Claude Desktop's
/// warm-paper aesthetic: walnut/maple wood, cotton paper, cardstock slide,
/// fountain-pen ink, wool felt, and damped pen-cap latch. Zero oscillators,
/// zero harsh digital beeps, lazy hardware startup, and automatic idle pause.
enum ClaudeUICue: String, CaseIterable {
    // Original core cues
    case launch, launchLanding, pageTurn, discovery, installed, shared
    case modeSwitch
    case send
    case softTap, firstInk
    case panelOpen
    case panelClose
    case complete
    case characterTick
    case characterLock
    case attention, allow, decline, copy, teammate, handoff, workspaceTab, settled

    // Expanded tactile workspace cues
    case newConversation
    case cancelStop
    case toggleOn, toggleOff
    case effortDetent
    case menuOpen, menuSelect
    case attachmentRemove
    case sidebarToggle
    case dictationStart, dictationStop
    case callConnect, callMute, callUnmute, callHangup
    case deleteArchive
    case errorSoft
    case captureSnap
    case questionSubmit
    case artifactInsert

    var isFoley: Bool {
        switch self {
        case .softTap, .panelOpen, .panelClose, .modeSwitch, .workspaceTab,
             .pageTurn, .characterTick, .menuOpen, .menuSelect, .sidebarToggle, .effortDetent:
            true
        default:
            false
        }
    }

    var isAudible: Bool { self != .discovery }

    var minimumInterval: Double {
        switch self {
        case .launch, .launchLanding, .installed, .shared: 0.65
        case .discovery: 0.12
        case .pageTurn: 0.95
        case .characterTick, .effortDetent: 0.032
        case .softTap, .menuSelect: 0.05
        case .firstInk: 0.45
        case .modeSwitch, .panelOpen, .panelClose, .menuOpen, .sidebarToggle: 0.08
        case .toggleOn, .toggleOff, .attachmentRemove: 0.07
        case .send, .characterLock, .newConversation, .cancelStop, .questionSubmit, .artifactInsert, .captureSnap: 0.12
        case .dictationStart, .dictationStop, .callConnect, .callMute, .callUnmute, .callHangup: 0.15
        case .complete: 2.5
        case .attention: 1.4
        case .errorSoft: 0.9
        case .allow, .decline, .copy, .deleteArchive: 0.18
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
    private var lastEffortTick = -Double.infinity
    private var previousFoleyTime = -Double.infinity
    private var startupPlayed: Set<ClaudeUICue> = []

    // Each cold process has one opening stroke and at most one landing.
    // Window reconstruction and connection retries cannot replay either.
    func playStartupStage(_ cue: ClaudeUICue) {
        guard cue == .launch || cue == .launchLanding, startupPlayed.insert(cue).inserted else { return }
        play(cue)
    }

    func configure(enabled: Bool, volume: Double) {
        self.enabled = enabled
        self.volume = volume.isFinite ? Float(min(1, max(0, volume))) : 0
        if !enabled || self.volume <= 0.001 {
            worker.stop()
        }
    }

    func play(_ cue: ClaudeUICue) {
        guard !silentProcess, enabled, volume > 0.001, cue.isAudible else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastPlayed[cue], now - last < cue.minimumInterval { return }
        // Multiple native observers can report one navigation or collapse.
        if cue.isFoley {
            let foleyFloor: Double = (cue == .characterTick || cue == .effortDetent) ? 0.032 : 0.075
            guard now - previousFoleyTime >= foleyFloor else { return }
            previousFoleyTime = now
        }
        lastPlayed[cue] = now
        worker.play(cue, gain: volume)
    }

    /// Plays a tactile wood detent tick whose density scales subtly across slider steps.
    func playEffortDetent(step: Int, count: Int) {
        guard !silentProcess, enabled, volume > 0.001 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastEffortTick >= 0.032 else { return }
        lastEffortTick = now
        previousFoleyTime = now
        let clampedCount = max(2, count)
        let clampedStep = max(0, min(clampedCount - 1, step))
        worker.playEffortStep(clampedStep, of: clampedCount, gain: volume)
    }

    #if DEBUG
    var debugConfiguration: (enabled: Bool, volume: Float) { (enabled, volume) }

    /// Run the same graph, buffer cache and scheduling path without opening a speaker.
    nonisolated static func offlineMix(_ cues: [ClaudeUICue], gain: Float) throws -> [[Float]] {
        try Worker().capture(cues, gain: gain)
    }
    #endif

    private final class Worker: @unchecked Sendable {
        private let queue = DispatchQueue(label: "local.plaude.ui-audio", qos: .userInitiated)
        private let liveSampleRate = 44_100.0
        private let offlineSampleRate = 22_050.0
        private var engine: AVAudioEngine?
        private var players: [AVAudioPlayerNode] = []
        private var stereoByCue: [ClaudeUICue: ([Float], [Float])] = [:]
        private var stereoBuffers: [ClaudeUICue: (gain: Float, pcm: AVAudioPCMBuffer)] = [:]
        private var effortCache: [String: ([Float], [Float])] = [:]
        private var monoByCue: [ClaudeUICue: [Float]] = [:]
        private var monoBuffers: [ClaudeUICue: (gain: Float, pcm: AVAudioPCMBuffer)] = [:]
        private var nextPlayer = 0
        private var idleStop: DispatchWorkItem?

        func play(_ cue: ClaudeUICue, gain: Float) {
            queue.async { [weak self] in
                self?.renderAndPlayStereo(cue, gain: gain)
            }
        }

        func playEffortStep(_ step: Int, of count: Int, gain: Float) {
            queue.async { [weak self] in
                self?.renderAndPlayEffort(step: step, count: count, gain: gain)
            }
        }

        func stop() {
            queue.async { [weak self] in
                self?.stopEngine()
            }
        }

        #if DEBUG
        func capture(_ cues: [ClaudeUICue], gain: Float) throws -> [[Float]] {
            let engine = ensureEngine(channels: 1, sampleRate: offlineSampleRate)
            let frames = AVAudioFrameCount(offlineSampleRate * 0.69)
            let format = AVAudioFormat(standardFormatWithSampleRate: offlineSampleRate, channels: 1)!
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: frames)
            try engine.start()
            defer { stopEngine(); engine.stop() }
            let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
            return try cues.map { cue in
                renderAndPlayMono(cue, gain: gain)
                guard try engine.renderOffline(frames, to: result) == .success else {
                    throw CocoaError(.fileWriteUnknown)
                }
                return Array(UnsafeBufferPointer(start: result.floatChannelData![0], count: Int(result.frameLength)))
            }
        }
        #endif

        private func renderAndPlayStereo(_ cue: ClaudeUICue, gain: Float) {
            guard gain.isFinite, gain > 0.001, let buffer = stereoBuffer(for: cue, gain: gain) else { return }
            scheduleLive(buffer)
        }

        private func renderAndPlayEffort(step: Int, count: Int, gain: Float) {
            guard gain.isFinite, gain > 0.001 else { return }
            let key = "\(step)/\(count)"
            let samples: ([Float], [Float])
            if let cached = effortCache[key] {
                samples = cached
            } else {
                let frac = Double(step) / Double(max(1, count - 1))
                let shade = 0.86 + frac * 0.34
                let pan = (frac - 0.5) * 0.18
                let rendered = PlaudeDeskFoley.renderStereo(
                    duration: 0.052,
                    layers: [
                        .init(.latch, at: 0, dur: 0.030, vol: 0.80, shade: shade, pan: pan),
                        .init(.maple, at: 0.002, dur: 0.035, vol: 0.45, shade: shade * 1.10, pan: pan)
                    ],
                    sampleRate: liveSampleRate,
                    warmthHz: 2700,
                    peakTarget: 0.16 + frac * 0.045
                )
                effortCache[key] = rendered
                samples = rendered
            }
            guard let pcm = makeStereoPCM(samples.0, samples.1, gain: gain) else { return }
            scheduleLive(pcm)
        }

        private func scheduleLive(_ buffer: AVAudioPCMBuffer) {
            let engine = ensureEngine(channels: 2, sampleRate: liveSampleRate)
            if !engine.isRunning {
                do { try engine.start() } catch {
                    self.engine = nil; players = []
                    let fresh = ensureEngine(channels: 2, sampleRate: liveSampleRate)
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

        private func renderAndPlayMono(_ cue: ClaudeUICue, gain: Float) {
            guard gain.isFinite, gain > 0.001, let buffer = monoBuffer(for: cue, gain: gain) else { return }
            let engine = ensureEngine(channels: 1, sampleRate: offlineSampleRate)
            if !engine.isRunning {
                do { try engine.start() } catch { return }
            }
            guard !players.isEmpty else { return }
            let player = players[nextPlayer % players.count]
            nextPlayer = (nextPlayer + 1) % players.count
            if player.isPlaying { player.stop() }
            player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            player.play()
        }

        private func ensureEngine(channels: AVAudioChannelCount, sampleRate: Double) -> AVAudioEngine {
            if let engine { return engine }
            let value = AVAudioEngine()
            let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!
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

        private func stereoBuffer(for cue: ClaudeUICue, gain: Float) -> AVAudioPCMBuffer? {
            if let cached = stereoBuffers[cue], cached.gain == gain { return cached.pcm }
            let samples = stereoByCue[cue] ?? ClaudeUIAudio.synthesizeStereo(cue, sampleRate: liveSampleRate)
            stereoByCue[cue] = samples
            guard let pcm = makeStereoPCM(samples.0, samples.1, gain: gain) else { return nil }
            stereoBuffers[cue] = (gain, pcm)
            return pcm
        }

        private func makeStereoPCM(_ left: [Float], _ right: [Float], gain: Float) -> AVAudioPCMBuffer? {
            guard !left.isEmpty, left.count == right.count,
                  let format = AVAudioFormat(standardFormatWithSampleRate: liveSampleRate, channels: 2),
                  let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count)) else {
                return nil
            }
            buf.frameLength = AVAudioFrameCount(left.count)
            if let ch0 = buf.floatChannelData?[0], let ch1 = buf.floatChannelData?[1] {
                for i in 0..<left.count {
                    ch0[i] = left[i] * gain
                    ch1[i] = right[i] * gain
                }
            }
            return buf
        }

        private func monoBuffer(for cue: ClaudeUICue, gain: Float) -> AVAudioPCMBuffer? {
            if let cached = monoBuffers[cue], cached.gain == gain { return cached.pcm }
            let samples = monoByCue[cue] ?? ClaudeUIAudio.synthesize(cue, sampleRate: offlineSampleRate)
            monoByCue[cue] = samples
            guard !samples.isEmpty,
                  let format = AVAudioFormat(standardFormatWithSampleRate: offlineSampleRate, channels: 1),
                  let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
                return nil
            }
            buf.frameLength = AVAudioFrameCount(samples.count)
            if let channel = buf.floatChannelData?[0] {
                for i in 0..<samples.count { channel[i] = samples[i] * gain }
            }
            monoBuffers[cue] = (gain, buf)
            return buf
        }
    }

    private struct Recipe {
        let duration: Double
        let peak: Double
        let warmth: Double
        let trailingSilence: Double
        let layers: [PlaudeDeskFoley.Layer]

        init(
            _ duration: Double,
            peak: Double = 0.22,
            warmth: Double = 2600,
            trailingSilence: Double = 0,
            _ layers: [PlaudeDeskFoley.Layer]
        ) {
            self.duration = duration
            self.peak = peak
            self.warmth = warmth
            self.trailingSilence = trailingSilence
            self.layers = layers
        }
    }

    private nonisolated static func recipe(for cue: ClaudeUICue) -> Recipe? {
        typealias L = PlaudeDeskFoley.Layer
        switch cue {
        case .discovery:
            return nil

        case .launch:
            // Starts after 36 ms of clean silence, strokes warm paper + nib into walnut base, then rests cleanly.
            return Recipe(0.258, peak: 0.22, warmth: 2500, trailingSilence: 0.020, [
                L(.paper, at: 0.036, dur: 0.140, vol: 0.34, shade: 0.86, pan: -0.14, crisp: 0.42),
                L(.ink, at: 0.052, dur: 0.092, vol: 0.26, shade: 0.92, pan: 0.02),
                L(.walnut, at: 0.116, dur: 0.105, vol: 0.85, shade: 0.82, pan: 0.08)
            ])

        case .launchLanding:
            return Recipe(0.170, peak: 0.21, warmth: 2200, [
                L(.felt, at: 0.014, dur: 0.075, vol: 0.45, shade: 0.90, pan: -0.05),
                L(.walnut, at: 0.024, dur: 0.105, vol: 0.90, shade: 0.88, pan: 0.05)
            ])

        case .pageTurn:
            // Three-stage cotton folio turn: catch corner -> crisp mid flutter -> soft desk settle.
            return Recipe(0.290, peak: 0.22, warmth: 2900, [
                L(.paper, at: 0.005, dur: 0.095, vol: 0.48, shade: 0.84, pan: -0.18, crisp: 0.50),
                L(.paper, at: 0.052, dur: 0.145, vol: 0.92, shade: 1.12, pan: 0.04, crisp: 0.68),
                L(.paper, at: 0.155, dur: 0.105, vol: 0.42, shade: 0.78, pan: 0.18, crisp: 0.35),
                L(.felt, at: 0.195, dur: 0.065, vol: 0.28, shade: 0.85, pan: 0.14)
            ])

        case .firstInk:
            return Recipe(0.110, peak: 0.15, warmth: 2650, [
                L(.ink, at: 0.006, dur: 0.072, vol: 0.85, shade: 1.04, pan: -0.04),
                L(.paper, at: 0.012, dur: 0.058, vol: 0.22, shade: 1.05, pan: 0.04, crisp: 0.35)
            ])

        case .send:
            return Recipe(0.155, peak: 0.24, warmth: 2500, [
                L(.card, at: 0, dur: 0.072, vol: 0.42, shade: 0.85, shadeEnd: 1.18, pan: -0.10),
                L(.walnut, at: 0.016, dur: 0.088, vol: 0.92, shade: 0.94, pan: 0.06),
                L(.maple, at: 0.022, dur: 0.045, vol: 0.36, shade: 1.06, pan: 0.08)
            ])

        case .complete:
            return Recipe(0.220, peak: 0.22, warmth: 2400, [
                L(.paper, at: 0.004, dur: 0.085, vol: 0.30, shade: 0.92, pan: -0.10, crisp: 0.38),
                L(.walnut, at: 0.014, dur: 0.085, vol: 0.72, shade: 0.84, pan: -0.06),
                L(.walnut, at: 0.086, dur: 0.105, vol: 0.88, shade: 1.04, pan: 0.08)
            ])

        case .attention:
            return Recipe(0.220, peak: 0.25, warmth: 2500, [
                L(.walnut, at: 0, dur: 0.075, vol: 0.92, shade: 0.96, pan: -0.08),
                L(.walnut, at: 0.092, dur: 0.088, vol: 0.84, shade: 1.06, pan: 0.08)
            ])

        case .allow:
            return Recipe(0.140, peak: 0.24, warmth: 2650, [
                L(.walnut, at: 0, dur: 0.078, vol: 0.82, shade: 0.95, pan: -0.04),
                L(.latch, at: 0.032, dur: 0.055, vol: 0.65, shade: 1.05, pan: 0.06)
            ])

        case .decline:
            return Recipe(0.150, peak: 0.22, warmth: 1850, [
                L(.walnut, at: 0, dur: 0.068, vol: 0.68, shade: 0.82, pan: 0.05),
                L(.felt, at: 0.028, dur: 0.098, vol: 0.92, shade: 0.78, pan: -0.06)
            ])

        case .copy:
            return Recipe(0.105, peak: 0.22, warmth: 2800, [
                L(.paper, at: 0, dur: 0.042, vol: 0.36, shade: 1.15, pan: -0.06, crisp: 0.65),
                L(.latch, at: 0.018, dur: 0.048, vol: 0.88, shade: 1.12, pan: 0.06)
            ])

        case .installed:
            return Recipe(0.200, peak: 0.24, warmth: 2600, [
                L(.card, at: 0, dur: 0.075, vol: 0.42, shade: 0.88, shadeEnd: 1.12, pan: -0.10),
                L(.walnut, at: 0.058, dur: 0.088, vol: 0.85, shade: 0.96, pan: 0.04),
                L(.latch, at: 0.095, dur: 0.055, vol: 0.68, shade: 1.08, pan: 0.10)
            ])

        case .shared:
            return Recipe(0.140, peak: 0.22, warmth: 2750, [
                L(.paper, at: 0, dur: 0.078, vol: 0.56, shade: 1.06, pan: -0.08, crisp: 0.62),
                L(.maple, at: 0.036, dur: 0.058, vol: 0.78, shade: 1.02, pan: 0.08)
            ])

        case .modeSwitch:
            return Recipe(0.125, peak: 0.21, warmth: 2600, [
                L(.card, at: 0, dur: 0.058, vol: 0.40, shade: 0.90, shadeEnd: 1.15, pan: -0.12),
                L(.maple, at: 0.022, dur: 0.062, vol: 0.86, shade: 0.95, pan: 0.10)
            ])

        case .workspaceTab:
            return Recipe(0.085, peak: 0.18, warmth: 2700, [
                L(.paper, at: 0, dur: 0.044, vol: 0.34, shade: 1.08, pan: -0.05, crisp: 0.48),
                L(.maple, at: 0.008, dur: 0.046, vol: 0.78, shade: 1.04, pan: 0.05)
            ])

        case .panelOpen:
            return Recipe(0.130, peak: 0.19, warmth: 2650, [
                L(.card, at: 0, dur: 0.092, vol: 0.65, shade: 0.80, shadeEnd: 1.16, pan: -0.12),
                L(.maple, at: 0.036, dur: 0.052, vol: 0.56, shade: 1.06, pan: 0.08)
            ])

        case .panelClose:
            return Recipe(0.125, peak: 0.18, warmth: 2100, [
                L(.card, at: 0, dur: 0.080, vol: 0.56, shade: 1.08, shadeEnd: 0.76, pan: 0.10),
                L(.felt, at: 0.038, dur: 0.072, vol: 0.72, shade: 0.86, pan: -0.08)
            ])

        case .softTap:
            return Recipe(0.068, peak: 0.16, warmth: 2300, [
                L(.maple, at: 0, dur: 0.044, vol: 0.76, shade: 0.90, pan: 0),
                L(.felt, at: 0.002, dur: 0.048, vol: 0.34, shade: 0.95, pan: 0)
            ])

        case .teammate:
            return Recipe(0.180, peak: 0.22, warmth: 2550, [
                L(.paper, at: 0.004, dur: 0.065, vol: 0.34, shade: 0.96, pan: -0.14, crisp: 0.45),
                L(.walnut, at: 0.018, dur: 0.080, vol: 0.82, shade: 0.92, pan: -0.06),
                L(.maple, at: 0.072, dur: 0.062, vol: 0.64, shade: 1.08, pan: 0.12)
            ])

        case .handoff:
            return Recipe(0.180, peak: 0.23, warmth: 2500, [
                L(.card, at: 0, dur: 0.105, vol: 0.60, shade: 0.84, shadeEnd: 1.16, pan: -0.16),
                L(.walnut, at: 0.064, dur: 0.088, vol: 0.88, shade: 0.88, pan: 0.14)
            ])

        case .settled:
            return Recipe(0.135, peak: 0.19, warmth: 2050, [
                L(.felt, at: 0.004, dur: 0.085, vol: 0.62, shade: 0.86, pan: 0),
                L(.walnut, at: 0.010, dur: 0.088, vol: 0.72, shade: 0.80, pan: 0)
            ])

        case .characterTick:
            return Recipe(0.052, peak: 0.17, warmth: 2700, [
                L(.maple, at: 0, dur: 0.036, vol: 0.85, shade: 1.14, pan: 0)
            ])

        case .characterLock:
            return Recipe(0.135, peak: 0.23, warmth: 2550, [
                L(.walnut, at: 0, dur: 0.075, vol: 0.82, shade: 0.88, pan: -0.04),
                L(.latch, at: 0.030, dur: 0.052, vol: 0.76, shade: 1.02, pan: 0.06)
            ])

        case .newConversation:
            return Recipe(0.210, peak: 0.21, warmth: 2800, [
                L(.paper, at: 0, dur: 0.145, vol: 0.78, shade: 1.06, pan: -0.14, crisp: 0.58),
                L(.felt, at: 0.092, dur: 0.080, vol: 0.42, shade: 0.92, pan: 0.12)
            ])

        case .cancelStop:
            return Recipe(0.145, peak: 0.22, warmth: 1750, [
                L(.paper, at: 0, dur: 0.050, vol: 0.34, shade: 0.82, pan: 0, crisp: 0.30),
                L(.felt, at: 0.008, dur: 0.110, vol: 0.95, shade: 0.76, pan: 0),
                L(.walnut, at: 0.012, dur: 0.072, vol: 0.48, shade: 0.72, pan: 0)
            ])

        case .toggleOn:
            return Recipe(0.088, peak: 0.20, warmth: 2700, [
                L(.maple, at: 0, dur: 0.036, vol: 0.56, shade: 0.88, pan: -0.05),
                L(.latch, at: 0.020, dur: 0.046, vol: 0.84, shade: 1.12, pan: 0.06)
            ])

        case .toggleOff:
            return Recipe(0.092, peak: 0.19, warmth: 2100, [
                L(.maple, at: 0, dur: 0.036, vol: 0.62, shade: 0.94, pan: 0.05),
                L(.felt, at: 0.020, dur: 0.058, vol: 0.76, shade: 0.82, pan: -0.05)
            ])

        case .effortDetent:
            return Recipe(0.048, peak: 0.17, warmth: 2750, [
                L(.latch, at: 0, dur: 0.030, vol: 0.82, shade: 1.06, pan: 0),
                L(.maple, at: 0.002, dur: 0.034, vol: 0.44, shade: 1.18, pan: 0)
            ])

        case .menuOpen:
            return Recipe(0.088, peak: 0.17, warmth: 2750, [
                L(.paper, at: 0, dur: 0.068, vol: 0.66, shade: 1.08, pan: -0.05, crisp: 0.50),
                L(.maple, at: 0.018, dur: 0.038, vol: 0.42, shade: 1.05, pan: 0.04)
            ])

        case .menuSelect:
            return Recipe(0.075, peak: 0.19, warmth: 2650, [
                L(.maple, at: 0, dur: 0.048, vol: 0.86, shade: 1.02, pan: 0),
                L(.latch, at: 0.010, dur: 0.038, vol: 0.45, shade: 1.08, pan: 0.03)
            ])

        case .attachmentRemove:
            return Recipe(0.115, peak: 0.19, warmth: 2550, [
                L(.maple, at: 0, dur: 0.036, vol: 0.50, shade: 0.92, pan: 0.05),
                L(.paper, at: 0.014, dur: 0.082, vol: 0.72, shade: 0.88, pan: -0.10, crisp: 0.52)
            ])

        case .sidebarToggle:
            return Recipe(0.165, peak: 0.20, warmth: 2150, [
                L(.card, at: 0, dur: 0.125, vol: 0.68, shade: 0.76, shadeEnd: 1.02, pan: -0.16),
                L(.walnut, at: 0.068, dur: 0.078, vol: 0.62, shade: 0.80, pan: -0.06)
            ])

        case .dictationStart:
            return Recipe(0.125, peak: 0.21, warmth: 2500, [
                L(.walnut, at: 0, dur: 0.065, vol: 0.76, shade: 0.92, pan: -0.06),
                L(.maple, at: 0.038, dur: 0.058, vol: 0.72, shade: 1.14, pan: 0.06)
            ])

        case .dictationStop:
            return Recipe(0.125, peak: 0.20, warmth: 1950, [
                L(.maple, at: 0, dur: 0.052, vol: 0.68, shade: 0.94, pan: 0.06),
                L(.felt, at: 0.036, dur: 0.078, vol: 0.84, shade: 0.80, pan: -0.06)
            ])

        case .callConnect:
            return Recipe(0.210, peak: 0.23, warmth: 2450, [
                L(.felt, at: 0, dur: 0.062, vol: 0.36, shade: 0.90, pan: -0.10),
                L(.walnut, at: 0.010, dur: 0.082, vol: 0.78, shade: 0.86, pan: -0.08),
                L(.walnut, at: 0.082, dur: 0.095, vol: 0.88, shade: 1.06, pan: 0.08),
                L(.latch, at: 0.112, dur: 0.048, vol: 0.38, shade: 1.02, pan: 0.10)
            ])

        case .callMute:
            return Recipe(0.100, peak: 0.20, warmth: 1650, [
                L(.felt, at: 0, dur: 0.082, vol: 0.95, shade: 0.76, pan: 0),
                L(.walnut, at: 0.012, dur: 0.055, vol: 0.42, shade: 0.74, pan: 0)
            ])

        case .callUnmute:
            return Recipe(0.100, peak: 0.20, warmth: 2700, [
                L(.paper, at: 0, dur: 0.044, vol: 0.32, shade: 1.08, pan: -0.04, crisp: 0.42),
                L(.maple, at: 0.012, dur: 0.054, vol: 0.84, shade: 1.12, pan: 0.04)
            ])

        case .callHangup:
            return Recipe(0.200, peak: 0.22, warmth: 1900, [
                L(.walnut, at: 0, dur: 0.075, vol: 0.76, shade: 0.94, pan: 0.08),
                L(.walnut, at: 0.074, dur: 0.095, vol: 0.86, shade: 0.74, pan: -0.06),
                L(.felt, at: 0.090, dur: 0.092, vol: 0.65, shade: 0.78, pan: -0.08)
            ])

        case .deleteArchive:
            return Recipe(0.185, peak: 0.21, warmth: 2250, [
                L(.paper, at: 0, dur: 0.092, vol: 0.64, shade: 0.90, pan: 0.10, crisp: 0.58),
                L(.card, at: 0.052, dur: 0.088, vol: 0.52, shade: 0.96, shadeEnd: 0.72, pan: -0.10),
                L(.felt, at: 0.092, dur: 0.076, vol: 0.62, shade: 0.80, pan: -0.12)
            ])

        case .errorSoft:
            return Recipe(0.210, peak: 0.22, warmth: 1550, [
                L(.walnut, at: 0, dur: 0.078, vol: 0.74, shade: 0.74, pan: -0.06),
                L(.felt, at: 0.006, dur: 0.082, vol: 0.62, shade: 0.76, pan: -0.06),
                L(.walnut, at: 0.086, dur: 0.092, vol: 0.70, shade: 0.68, pan: 0.06),
                L(.felt, at: 0.092, dur: 0.096, vol: 0.68, shade: 0.72, pan: 0.06)
            ])

        case .captureSnap:
            return Recipe(0.135, peak: 0.23, warmth: 2800, [
                L(.latch, at: 0, dur: 0.036, vol: 0.88, shade: 1.16, pan: -0.05),
                L(.paper, at: 0.016, dur: 0.064, vol: 0.50, shade: 1.12, pan: 0.02, crisp: 0.64),
                L(.maple, at: 0.034, dur: 0.055, vol: 0.76, shade: 0.94, pan: 0.06)
            ])

        case .questionSubmit:
            return Recipe(0.165, peak: 0.22, warmth: 2700, [
                L(.ink, at: 0, dur: 0.052, vol: 0.66, shade: 1.00, pan: -0.08),
                L(.ink, at: 0.044, dur: 0.058, vol: 0.72, shade: 1.14, pan: 0.06),
                L(.maple, at: 0.082, dur: 0.058, vol: 0.76, shade: 1.02, pan: 0.08)
            ])

        case .artifactInsert:
            return Recipe(0.170, peak: 0.22, warmth: 2650, [
                L(.card, at: 0, dur: 0.095, vol: 0.64, shade: 0.92, shadeEnd: 1.18, pan: -0.12),
                L(.paper, at: 0.042, dur: 0.072, vol: 0.44, shade: 1.08, pan: 0.04, crisp: 0.56),
                L(.latch, at: 0.084, dur: 0.050, vol: 0.74, shade: 1.04, pan: 0.10)
            ])
        }
    }

    nonisolated static func synthesizeStereo(_ cue: ClaudeUICue, sampleRate: Double = 44_100.0) -> ([Float], [Float]) {
        guard let spec = recipe(for: cue) else { return ([], []) }
        var (l, r) = PlaudeDeskFoley.renderStereo(
            duration: spec.duration,
            layers: spec.layers,
            sampleRate: sampleRate,
            warmthHz: spec.warmth,
            peakTarget: spec.peak
        )
        if spec.trailingSilence > 0 {
            let pad = Int(ceil(spec.trailingSilence * sampleRate))
            l.append(contentsOf: repeatElement(0, count: pad))
            r.append(contentsOf: repeatElement(0, count: pad))
        }
        return (l, r)
    }

    /// Mono synthesis used by offline checks and legacy callers.
    nonisolated static func synthesize(_ cue: ClaudeUICue, sampleRate: Double = 22_050.0) -> [Float] {
        let (l, r) = synthesizeStereo(cue, sampleRate: sampleRate)
        guard !l.isEmpty else { return [] }
        return zip(l, r).map { ($0 + $1) * 0.5 }
    }

    struct Layer {
        let surface: PlaudeFoleyGrain.Surface
        let at: Double, dur: Double, vol: Double, attack: Double, shade: Double

        static func tone(at: Double, dur: Double, f0: Double, f1: Double, vol: Double, attack: Double, cutoff: Double) -> Self {
            .init(surface: f0 >= 320 ? .maple : .walnut, at: at, dur: dur, vol: vol, attack: attack, shade: max(0.72, min(1.25, cutoff / 950)))
        }
        static func noise(at: Double, dur: Double, cutoff: Double, q: Double, vol: Double, attack: Double) -> Self {
            .init(surface: cutoff <= 620 ? .felt : .paper, at: at, dur: dur, vol: vol, attack: attack, shade: max(0.72, min(1.25, cutoff / 900)))
        }
    }

    nonisolated static func mix(duration: Double, sampleRate: Double, layers: [Layer]) -> [Float] {
        let deskLayers: [PlaudeDeskFoley.Layer] = layers.map { layer in
            let mat: PlaudeDeskFoley.Material
            switch layer.surface {
            case .walnut, .wood: mat = .walnut
            case .maple: mat = .maple
            case .paper: mat = .paper
            case .card: mat = .card
            case .ink: mat = .ink
            case .felt: mat = .felt
            case .latch: mat = .latch
            }
            return .init(mat, at: layer.at, dur: layer.dur, vol: layer.vol, shade: layer.shade, attack: layer.attack)
        }
        return PlaudeDeskFoley.renderMono(duration: duration, layers: deskLayers, sampleRate: sampleRate, warmthHz: 2500, peakTarget: 0.23)
    }
}

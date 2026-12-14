import AVFoundation
import Foundation
import OSLog

/// Dry paper motion and short, broad-band wooden contact. No pitched cues.
enum PiriEarcon: String, CaseIterable, Identifiable, Sendable {
    case launchIntro
    case begin
    case wakeWord
    case voiceHeard
    case dictationStart
    case dictationStop
    case confirm
    case handoff
    case modeSwitch
    case panelExpand
    case panelCollapse
    case attach
    case waiting
    case operationWait
    case toolStep
    case messageAppear, firstInk
    case ready
    case actionDone
    case cancel
    case interrupt
    case failure
    case orbHover
    case orbTouch
    case orbSpring
    case messageTap
    case settingTick
    case copy
    case celebrate

    enum Category: String, CaseIterable, Sendable {
        case lifecycle, waiting, feedback, interaction

        var title: String {
            switch self {
            case .lifecycle: "唤起与聆听"
            case .waiting: "舒缓等待"
            case .feedback: "状态与结果"
            case .interaction: "光球与微交互"
            }
        }
    }

    var id: String { rawValue }

    static let defaultVolume = 0.36

    var title: String {
        switch self {
        case .launchIntro: "启动序曲"
        case .begin: "唤起聆听"
        case .wakeWord: "语音唤醒"
        case .voiceHeard: "语音捕获"
        case .dictationStart: "开始听写"
        case .dictationStop: "结束听写"
        case .confirm: "发送确认"
        case .handoff: "任务交接"
        case .modeSwitch: "模式切换"
        case .panelExpand: "面板展开"
        case .panelCollapse: "面板收缩"
        case .attach: "附件接入"
        case .waiting: "思考轻韵"
        case .operationWait: "操作等候"
        case .toolStep: "步骤推进"
        case .messageAppear: "消息浮现"
        case .firstInk: "落笔"
        case .ready: "回答就绪"
        case .actionDone: "操作完成"
        case .cancel: "收起取消"
        case .interrupt: "打断播报"
        case .failure: "柔和提示"
        case .orbHover: "轻拂光球"
        case .orbTouch: "轻触光球"
        case .orbSpring: "光球回弹"
        case .messageTap: "消息轻触"
        case .settingTick: "设置微调"
        case .copy: "拷贝成功"
        case .celebrate: "愉悦绽放"
        }
    }

    var symbol: String {
        switch self {
        case .launchIntro: "wand.and.stars"
        case .begin: "waveform"
        case .wakeWord: "sparkles"
        case .voiceHeard: "ear"
        case .dictationStart: "mic.fill"
        case .dictationStop: "mic.slash"
        case .confirm: "arrow.up.circle"
        case .handoff: "arrow.up.right.square"
        case .modeSwitch: "arrow.left.arrow.right"
        case .panelExpand: "arrow.up.left.and.arrow.down.right"
        case .panelCollapse: "arrow.down.right.and.arrow.up.left"
        case .attach: "paperclip"
        case .waiting: "cloud"
        case .operationWait: "circle.dotted"
        case .toolStep: "sparkle"
        case .messageAppear: "bubble.left"
        case .firstInk: "pencil"
        case .ready: "text.bubble"
        case .actionDone: "checkmark.circle"
        case .cancel: "xmark.circle"
        case .interrupt: "hand.raised"
        case .failure: "exclamationmark.triangle"
        case .orbHover: "sparkle"
        case .orbTouch: "drop"
        case .orbSpring: "circle.hexagongrid"
        case .messageTap: "hand.tap"
        case .settingTick: "slider.horizontal.3"
        case .copy: "doc.on.doc"
        case .celebrate: "sun.max"
        }
    }

    var category: Category {
        switch self {
        case .launchIntro, .begin, .wakeWord, .voiceHeard, .dictationStart, .dictationStop: .lifecycle
        case .waiting, .operationWait, .toolStep: .waiting
        case .confirm, .handoff, .messageAppear, .firstInk, .ready, .actionDone, .cancel, .interrupt, .failure: .feedback
        case .modeSwitch, .panelExpand, .panelCollapse, .attach, .orbHover, .orbTouch, .orbSpring, .messageTap, .settingTick, .copy, .celebrate: .interaction
        }
    }

    /// Curated showcase cues for the interactive Sound Studio in Settings.
    static let studioCues: [PiriEarcon] = [
        .launchIntro, .begin, .wakeWord, .voiceHeard,
        .confirm, .handoff, .messageAppear, .ready, .actionDone, .cancel, .failure,
        .panelExpand, .panelCollapse, .orbTouch, .messageTap
    ]

    /// Returns an estimate from now through the tail, so a new microphone capture can wait for it.
    @MainActor @discardableResult
    func play(volume: Double = Self.defaultVolume, scale: Double = 1) -> TimeInterval {
        guard isAudible, ProcessInfo.processInfo.environment["PLAUDE_CLAWD_SILENT_TESTS"] != "1" else { return 0 }
        let gain = Self.gain(for: volume * scale)
        guard gain > 0 else {
            EarconPlayer.shared.stop()
            return self == .begin || self == .wakeWord ? Self.quietIn : 0
        }
        return EarconPlayer.shared.play(self, gain: gain)
    }

    /// Remaining time before any active or pending cue has faded away.
    @MainActor static var quietIn: TimeInterval { EarconPlayer.shared.quietIn }

    @MainActor static func stop(_ cue: PiriEarcon? = nil) {
        EarconPlayer.shared.stop(cue)
    }

    /// Pre-generates the launch intro off the main thread so it stays frame-synced from frame 0.
    static func prewarmLaunch() {
        Task.detached(priority: .userInitiated) {
            _ = EarconAudioCache.shared.data(for: .launchIntro)
        }
    }

    /// Pre-generates the most frequent cues off the main thread so the first interaction has zero latency.
    static func prewarmCommon() {
        Task.detached(priority: .utility) {
            for cue in [PiriEarcon.begin, .wakeWord, .confirm, .handoff, .waiting, .operationWait, .ready, .cancel,
                        .panelExpand, .panelCollapse, .orbHover, .orbTouch, .orbSpring, .messageAppear, .messageTap] {
                _ = EarconAudioCache.shared.data(for: cue)
            }
        }
    }

    var isAudible: Bool {
        switch self {
        case .waiting, .operationWait, .orbHover, .toolStep, .messageAppear, .settingTick: false
        default: true
        }
    }

    var isSoothingWait: Bool {
        self == .waiting || self == .operationWait
    }

    private var isGentleAmbient: Bool {
        isSoothingWait || self == .launchIntro
    }

    fileprivate var priority: Int {
        switch self {
        case .begin, .wakeWord, .cancel, .failure: 4
        case .celebrate, .actionDone, .ready: 3
        case .launchIntro, .confirm, .handoff, .voiceHeard, .dictationStart, .dictationStop, .attach, .modeSwitch: 2
        case .panelExpand, .panelCollapse, .messageAppear, .firstInk, .orbTouch, .orbSpring, .messageTap, .copy, .interrupt: 1
        case .orbHover, .settingTick, .toolStep: 0
        case .waiting, .operationWait: -1
        }
    }

    fileprivate var debounceWindow: TimeInterval {
        switch self {
        case .settingTick: 0.055
        case .orbTouch: 0.085
        case .messageTap: 0.09
        case .toolStep: 0.45
        case .panelExpand, .panelCollapse: 0.18
        case .messageAppear: 0.28
        case .firstInk: 0.45
        case .orbHover: 0.60
        case .waiting, .operationWait: 0.35
        case .launchIntro: 0.60
        default: 0.20
        }
    }

    fileprivate static func gain(for volume: Double) -> Float {
        guard volume.isFinite else { return 0 }
        return Float(0.82 * pow(min(1, max(0, volume)), 1.16))
    }

    // MARK: - Physical craft-desk micro-foley (shared 7-material engine)

    private var deskLayers: [PlaudeDeskFoley.Layer] {
        typealias L = PlaudeDeskFoley.Layer
        switch self {
        case .launchIntro:
            return [
                L(.paper, at: 0.020, dur: 0.120, vol: 0.36, shade: 0.88, pan: -0.12, crisp: 0.44),
                L(.walnut, at: 0.088, dur: 0.100, vol: 0.85, shade: 0.84, pan: 0.06)
            ]
        case .begin:
            return [
                L(.walnut, at: 0.004, dur: 0.082, vol: 0.82, shade: 0.90, pan: -0.10),
                L(.maple, at: 0.056, dur: 0.072, vol: 0.72, shade: 1.08, pan: 0.12)
            ]
        case .wakeWord:
            return [
                L(.paper, at: 0.004, dur: 0.060, vol: 0.34, shade: 1.02, pan: -0.14, crisp: 0.46),
                L(.walnut, at: 0.014, dur: 0.080, vol: 0.78, shade: 0.88, pan: -0.08),
                L(.maple, at: 0.068, dur: 0.070, vol: 0.72, shade: 1.04, pan: 0.04),
                L(.latch, at: 0.118, dur: 0.048, vol: 0.52, shade: 1.12, pan: 0.16)
            ]
        case .voiceHeard:
            return [
                L(.maple, at: 0.004, dur: 0.058, vol: 0.78, shade: 1.02, pan: -0.06),
                L(.latch, at: 0.042, dur: 0.046, vol: 0.52, shade: 1.10, pan: 0.08)
            ]
        case .dictationStart:
            return [
                L(.walnut, at: 0.004, dur: 0.066, vol: 0.78, shade: 0.92, pan: -0.06),
                L(.maple, at: 0.040, dur: 0.058, vol: 0.72, shade: 1.14, pan: 0.08)
            ]
        case .dictationStop:
            return [
                L(.maple, at: 0.004, dur: 0.054, vol: 0.70, shade: 0.94, pan: 0.06),
                L(.felt, at: 0.038, dur: 0.080, vol: 0.86, shade: 0.80, pan: -0.08)
            ]
        case .confirm:
            return [
                L(.card, at: 0.004, dur: 0.068, vol: 0.44, shade: 0.86, shadeEnd: 1.16, pan: -0.08),
                L(.walnut, at: 0.018, dur: 0.086, vol: 0.90, shade: 0.94, pan: 0.06),
                L(.maple, at: 0.026, dur: 0.046, vol: 0.36, shade: 1.08, pan: 0.08)
            ]
        case .handoff:
            return [
                L(.card, at: 0.004, dur: 0.105, vol: 0.62, shade: 0.84, shadeEnd: 1.16, pan: -0.16),
                L(.walnut, at: 0.066, dur: 0.088, vol: 0.88, shade: 0.88, pan: 0.14)
            ]
        case .modeSwitch:
            return [
                L(.card, at: 0.004, dur: 0.056, vol: 0.40, shade: 0.90, shadeEnd: 1.14, pan: -0.12),
                L(.maple, at: 0.026, dur: 0.062, vol: 0.86, shade: 0.96, pan: 0.12)
            ]
        case .panelExpand:
            return [
                L(.card, at: 0.004, dur: 0.090, vol: 0.64, shade: 0.80, shadeEnd: 1.15, pan: -0.10),
                L(.maple, at: 0.038, dur: 0.052, vol: 0.58, shade: 1.06, pan: 0.10)
            ]
        case .panelCollapse:
            return [
                L(.card, at: 0.004, dur: 0.080, vol: 0.56, shade: 1.08, shadeEnd: 0.76, pan: 0.10),
                L(.felt, at: 0.040, dur: 0.072, vol: 0.74, shade: 0.84, pan: -0.08)
            ]
        case .attach:
            return [
                L(.paper, at: 0.004, dur: 0.076, vol: 0.58, shade: 1.06, pan: -0.08, crisp: 0.60),
                L(.maple, at: 0.040, dur: 0.058, vol: 0.78, shade: 1.02, pan: 0.10)
            ]
        case .waiting:
            return [L(.felt, at: 0.020, dur: 0.080, vol: 0.35, shade: 0.84, pan: 0)]
        case .operationWait:
            return [L(.felt, at: 0.020, dur: 0.085, vol: 0.35, shade: 0.80, pan: 0)]
        case .toolStep:
            return [L(.maple, at: 0.004, dur: 0.044, vol: 0.50, shade: 1.02, pan: 0.04)]
        case .firstInk:
            return [
                L(.ink, at: 0.007, dur: 0.072, vol: 0.85, shade: 1.02, pan: -0.04),
                L(.paper, at: 0.014, dur: 0.056, vol: 0.24, shade: 1.04, pan: 0.04, crisp: 0.36)
            ]
        case .messageAppear:
            return [L(.paper, at: 0.004, dur: 0.068, vol: 0.45, shade: 0.98, pan: 0, crisp: 0.40)]
        case .ready:
            return [
                L(.paper, at: 0.004, dur: 0.082, vol: 0.32, shade: 0.92, pan: -0.10, crisp: 0.40),
                L(.walnut, at: 0.016, dur: 0.084, vol: 0.74, shade: 0.84, pan: -0.06),
                L(.walnut, at: 0.084, dur: 0.102, vol: 0.88, shade: 1.04, pan: 0.08)
            ]
        case .actionDone:
            return [
                L(.card, at: 0.004, dur: 0.074, vol: 0.42, shade: 0.88, shadeEnd: 1.12, pan: -0.10),
                L(.walnut, at: 0.058, dur: 0.086, vol: 0.84, shade: 0.96, pan: 0.04),
                L(.latch, at: 0.096, dur: 0.054, vol: 0.66, shade: 1.08, pan: 0.12)
            ]
        case .cancel:
            return [
                L(.paper, at: 0.004, dur: 0.050, vol: 0.34, shade: 0.82, pan: 0.06, crisp: 0.30),
                L(.felt, at: 0.012, dur: 0.106, vol: 0.92, shade: 0.76, pan: -0.06),
                L(.walnut, at: 0.016, dur: 0.070, vol: 0.48, shade: 0.74, pan: -0.04)
            ]
        case .interrupt:
            return [
                L(.felt, at: 0.004, dur: 0.078, vol: 0.88, shade: 0.82, pan: 0),
                L(.walnut, at: 0.010, dur: 0.056, vol: 0.56, shade: 0.80, pan: 0)
            ]
        case .failure:
            return [
                L(.walnut, at: 0.004, dur: 0.076, vol: 0.76, shade: 0.74, pan: -0.06),
                L(.felt, at: 0.010, dur: 0.080, vol: 0.62, shade: 0.76, pan: -0.06),
                L(.walnut, at: 0.088, dur: 0.090, vol: 0.72, shade: 0.68, pan: 0.06),
                L(.felt, at: 0.094, dur: 0.094, vol: 0.68, shade: 0.72, pan: 0.06)
            ]
        case .orbHover:
            return [L(.felt, at: 0.004, dur: 0.050, vol: 0.30, shade: 0.92, pan: 0)]
        case .orbTouch:
            return [
                L(.maple, at: 0.004, dur: 0.046, vol: 0.76, shade: 0.94, pan: -0.04),
                L(.felt, at: 0.008, dur: 0.054, vol: 0.42, shade: 0.92, pan: 0.04)
            ]
        case .orbSpring:
            return [
                L(.walnut, at: 0.004, dur: 0.062, vol: 0.72, shade: 0.88, pan: -0.08),
                L(.maple, at: 0.044, dur: 0.056, vol: 0.66, shade: 1.12, pan: 0.10)
            ]
        case .messageTap:
            return [
                L(.maple, at: 0.004, dur: 0.042, vol: 0.78, shade: 1.00, pan: 0)
            ]
        case .settingTick:
            return [
                L(.latch, at: 0.004, dur: 0.030, vol: 0.72, shade: 1.06, pan: 0)
            ]
        case .copy:
            return [
                L(.paper, at: 0.004, dur: 0.042, vol: 0.36, shade: 1.14, pan: -0.06, crisp: 0.62),
                L(.latch, at: 0.020, dur: 0.048, vol: 0.88, shade: 1.12, pan: 0.06)
            ]
        case .celebrate:
            return [
                L(.paper, at: 0.004, dur: 0.075, vol: 0.38, shade: 1.04, pan: -0.16, crisp: 0.50),
                L(.walnut, at: 0.016, dur: 0.078, vol: 0.76, shade: 0.88, pan: -0.12),
                L(.maple, at: 0.074, dur: 0.068, vol: 0.72, shade: 1.04, pan: 0.02),
                L(.latch, at: 0.132, dur: 0.054, vol: 0.66, shade: 1.16, pan: 0.16)
            ]
        }
    }

    private var loudness: Double {
        switch self {
        case .launchIntro: 0.74
        case .begin: 0.90
        case .wakeWord: 0.94
        case .voiceHeard: 0.64
        case .dictationStart, .dictationStop: 0.62
        case .confirm: 0.74
        case .handoff: 0.80
        case .modeSwitch: 0.56
        case .panelExpand: 0.46
        case .panelCollapse: 0.44
        case .attach: 0.68
        case .waiting: 0.40
        case .operationWait: 0.44
        case .toolStep: 0.40
        case .messageAppear: 0.42
        case .firstInk: 0.42
        case .ready: 0.82
        case .actionDone: 0.84
        case .cancel: 0.60
        case .interrupt: 0.56
        case .failure: 0.72
        case .orbHover: 0.24
        case .orbTouch: 0.50
        case .orbSpring: 0.54
        case .messageTap: 0.38
        case .settingTick: 0.34
        case .copy: 0.52
        case .celebrate: 0.82
        }
    }

    private var tailPadding: Double {
        isGentleAmbient ? 0.08 : 0.045
    }

    fileprivate var duration: TimeInterval {
        let voiceEnd = deskLayers.map { $0.at + $0.dur }.max() ?? 0
        return voiceEnd + tailPadding
    }

    #if DEBUG
    static func offlineEarcons() -> [(String, [Float])] {
        allCases.filter(\.isAudible).map { ($0.rawValue, $0.synthesiseStereo()) }
    }
    #endif

    private static let sampleRate = 44_100

    fileprivate func synthesiseWaveData() -> Data {
        Self.stereoWaveData(synthesiseStereo())
    }

    /// Synthesizes stereo float samples `[L0, R0, L1, R1, ...]` via the shared physical desk foley engine.
    fileprivate func synthesiseStereo() -> [Float] {
        guard isAudible else { return [] }
        let peakLimit = (isGentleAmbient ? 0.095 : 0.155) * loudness
        let rmsLimit = (isGentleAmbient ? 0.032 : 0.052) * loudness
        let warmth: Double = isGentleAmbient ? 1_450 : (self == .failure || self == .cancel ? 1_750 : 2_350)
        let (left, right) = PlaudeDeskFoley.renderStereo(
            duration: duration,
            layers: deskLayers,
            sampleRate: Double(Self.sampleRate),
            warmthHz: warmth,
            peakTarget: peakLimit,
            rmsLimit: rmsLimit,
            quietTail: 0.018
        )
        var interleaved = [Float](repeating: 0, count: left.count * 2)
        for i in 0..<left.count {
            interleaved[i * 2] = left[i]
            interleaved[i * 2 + 1] = right[i]
        }
        return interleaved
    }

    private static func stereoWaveData(_ interleaved: [Float]) -> Data {
        let pcm = interleaved.map { Int16(($0 * Float(Int16.max)).rounded()).littleEndian }
        let sampleBytes = UInt32(pcm.count * MemoryLayout<Int16>.stride)
        let channels: UInt16 = 2
        let blockAlign: UInt16 = channels * 2
        let byteRate = UInt32(sampleRate) * UInt32(blockAlign)

        var data = Data(capacity: Int(sampleBytes) + 44)
        func append<T: FixedWidthInteger>(_ number: T) {
            var value = number.littleEndian
            withUnsafeBytes(of: &value) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        append(sampleBytes + 36)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))          // PCM
        append(channels)           // stereo
        append(UInt32(sampleRate))
        append(byteRate)
        append(blockAlign)
        append(UInt16(16))         // bits per sample
        data.append(contentsOf: "data".utf8)
        append(sampleBytes)
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}

/// Thread-safe lazy cache for synthesized WAV buffers so unused cues cost zero launch time.
private final class EarconAudioCache: @unchecked Sendable {
    static let shared = EarconAudioCache()
    private let lock = NSLock()
    private var storage: [PiriEarcon: Data] = [:]

    func data(for cue: PiriEarcon) -> Data {
        lock.lock()
        if let cached = storage[cue] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let generated = cue.synthesiseWaveData()
        lock.lock()
        storage[cue] = generated
        lock.unlock()
        return generated
    }
}

/// Plays a gentle, non-anxious waiting motif when the output voice is idle,
/// and notifies visual observers so the Orb breathes in harmony with the sound.
@MainActor
final class PiriWaitingCueSound {
    static let pulseNotification = Notification.Name("local.piri.waitingPulse")

    func play(kind: PiriOperationFeedback.Kind = .operation, volume setting: Double, scale: Double = 1) {
        guard ProcessInfo.processInfo.environment["PLAUDE_CLAWD_SILENT_TESTS"] != "1" else { return }
        // Keep the quiet visual breathing lifecycle, with no audio during work.
        guard setting.isFinite, setting * scale > 0 else { return }
        NotificationCenter.default.post(name: Self.pulseNotification, object: nil, userInfo: ["kind": kind.rawValue])
    }

    func stop() {
        EarconPlayer.shared.stop(.waiting)
        EarconPlayer.shared.stop(.operationWait)
    }
}

/// One output voice. A later, higher-priority cue may replace it after a short smooth fade.
@MainActor
private final class EarconPlayer {
    static let shared = EarconPlayer()
    private static let fade = 0.032
    private static let handoff = 0.040

    private var player: AVAudioPlayer?
    private var playing: PiriEarcon?
    private var lastStart: [PiriEarcon: TimeInterval] = [:]
    private var pending: (cue: PiriEarcon, gain: Float)?
    private var fadeTask: Task<Void, Never>?

    var quietIn: TimeInterval {
        if fadeTask != nil { return Self.handoff + min(0.32, pending?.cue.duration ?? 0) }
        guard let player, player.isPlaying else { return 0 }
        // Long soothing waiting pads and the launch intro fade out quickly if a higher-priority cue arrives,
        // so mic gating only needs to wait for short foreground cues.
        let cap: TimeInterval = (playing?.isSoothingWait == true || playing == .launchIntro) ? 0.08 : 0.30
        return min(cap, max(0, player.duration - player.currentTime))
    }

    func play(_ cue: PiriEarcon, gain: Float) -> TimeInterval {
        let now = ProcessInfo.processInfo.systemUptime
        let suppressed = (cue == .begin || cue == .wakeWord) ? quietIn : 0
        if let previous = lastStart[cue], now - previous < cue.debounceWindow { return suppressed }
        if fadeTask != nil {
            if let pending, pending.cue.priority > cue.priority || pending.cue == cue { return suppressed }
            pending = (cue, gain)
            return Self.handoff + cue.duration
        }
        if let player, player.isPlaying {
            guard let playing, cue.priority >= playing.priority, cue != playing else { return suppressed }
            pending = (cue, gain)
            fadePlayback(player)
            return Self.handoff + cue.duration
        }
        return start(cue, gain: gain)
    }

    func stop(_ cue: PiriEarcon? = nil) {
        if cue == nil || pending?.cue == cue { pending = nil }
        guard cue == nil || playing == cue else { return }
        guard fadeTask == nil, let player, player.isPlaying else { return }
        fadePlayback(player)
    }

    private func start(_ cue: PiriEarcon, gain: Float) -> TimeInterval {
        let data = EarconAudioCache.shared.data(for: cue)
        guard let audio = try? AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue) else { return 0 }
        audio.volume = gain
        guard audio.play() else { return 0 }
        player = audio
        playing = cue
        lastStart[cue] = ProcessInfo.processInfo.systemUptime
        return audio.duration
    }

    private func fadePlayback(_ outgoing: AVAudioPlayer) {
        outgoing.setVolume(0, fadeDuration: Self.fade)
        fadeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.handoff))
            guard let self else { return }
            outgoing.stop()
            self.player = nil
            self.playing = nil
            self.fadeTask = nil
            guard let request = self.pending else { return }
            self.pending = nil
            _ = self.start(request.cue, gain: request.gain)
        }
    }
}

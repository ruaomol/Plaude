import Foundation

/// Shared audio cues. Reading them does not advance the meter, so two orbs see the same motion.
final class PiriLevels: @unchecked Sendable {
    struct Snapshot {
        var input: Float = 0
        var inputBody: Float = 0
        var inputAccent: Float = 0
        var output: Float = 0
        var impulse: Float = 0
    }

    private let lock = NSLock()
    private var input: Float = 0
    private var inputBody: Float = 0
    private var inputAccent: Float = 0
    private var output: Float = 0
    private var impulse: Float = 0
    private var outputTime: TimeInterval?
    private var inputTime: TimeInterval?
    private var impulseTime: TimeInterval = 0

    var snapshot: Snapshot { sample(at: ProcessInfo.processInfo.systemUptime) }

    func sample(at time: TimeInterval) -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let aged = microphone(at: time)
        return Snapshot(input: aged.input, inputBody: aged.body, inputAccent: aged.accent,
                        output: playback(at: time), impulse: impulse(at: time))
    }

    func feedInput(_ raw: Float, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard raw.isFinite, time.isFinite else { return }
        let decibels = 20 * log10(max(Double(raw), 0.00001))
        // Compress across the useful speech range while retaining headroom for emphatic notes.
        let target = Float(pow(min(1, max(0, (decibels + 55) / 44)), 0.62))

        lock.lock()
        defer { lock.unlock() }
        let elapsed = inputTime.map { time - $0 } ?? 0.020
        guard elapsed > 0 else { return }
        let previous = microphone(at: time)
        let step = Float(min(0.060, elapsed))
        input = Self.approach(previous.input, target: target, step: step, attack: 43, release: 14)
        inputBody = Self.approach(previous.body, target: target, step: step, attack: 8, release: 6)
        // Relative energy exposes the rise of a syllable while a steady voice holds the films open.
        let onset = min(1, max(0, input - inputBody) * 2.4)
        inputAccent = max(onset, previous.accent * exp(-17 * step))
        inputTime = time
    }

    private func playback(at time: TimeInterval) -> Float {
        // The speaker emits 20 ms PCM windows. Never hold a vowel across an audio interruption.
        guard let outputTime else { return 0 }
        return output * exp(-32 * Float(max(0, time - outputTime - 0.055)))
    }

    func feedOutput(_ value: Double, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard time.isFinite, value.isFinite else { return }
        lock.lock()
        defer { lock.unlock() }
        let elapsed = outputTime.map { time - $0 } ?? 0.02
        guard elapsed > 0 else { return }
        output = Self.approach(playback(at: time), target: Float(min(1, max(0, value))),
                               step: Float(min(0.060, elapsed)), attack: 58, release: 26)
        outputTime = time
    }

    func clearOutput() {
        lock.lock()
        output = 0
        outputTime = nil
        lock.unlock()
    }

    func pulse(_ strength: Float = 0.55) {
        lock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        impulse = min(1.2, max(impulse(at: now), strength))
        impulseTime = now
        lock.unlock()
    }

    func reset() {
        lock.lock()
        input = 0
        inputBody = 0
        inputAccent = 0
        inputTime = nil
        output = 0
        outputTime = nil
        impulse = 0
        lock.unlock()
    }

    private func microphone(at time: TimeInterval) -> (input: Float, body: Float, accent: Float) {
        // Actual quiet frames release the envelope in feedInput. This decay is for missing callbacks.
        let missing = Float(max(0, time - (inputTime ?? time) - 0.085))
        return (input * exp(-28 * missing), inputBody * exp(-18 * missing), inputAccent * exp(-34 * missing))
    }

    private func impulse(at time: TimeInterval) -> Float {
        let value = impulse * exp(Float(-9 * max(0, time - impulseTime)))
        return value > 0.005 ? value : 0
    }

    private static func approach(_ value: Float, target: Float, step: Float,
                                 attack: Float, release: Float) -> Float {
        let rate = target > value ? attack : release
        return value + (target - value) * (1 - exp(-rate * step))
    }
}

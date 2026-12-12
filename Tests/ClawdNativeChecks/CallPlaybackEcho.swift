import AVFAudio
import Foundation
@testable import Plaude

/// Replays independent near- and far-end audio through the production filter
/// with duplex device rates and host timestamps. No microphone or output device.
@main struct CallPlaybackEchoChecks {
    private static let renderRate = 22_050.0
    private static let captureRate = 48_000.0
    private static let origin = 12_345.678
    private static let renderFrames = 441
    private static let captureFrames = 1_024
    private static let renderEnd = 0.66

    struct Result {
        var before: [Float] = []
        var after: [Float] = []
        var near: [Float] = []
        var echoSpeechAdmitted = false
        var loudFramesAfterRender = 0
        var resetRetiredReference = false
    }

    static func main() throws {
        let echo = run(delay: 0.10873, gain: 0.45)
        let reflected = run(delay: 0.10873, gain: 0.45, reflection: 0.11)
        let longRoute = run(delay: 0.41357, gain: -0.27)
        let largeBuffers = run(delay: 0.10873, gain: 0.45, reflection: 0.11, captureFrames: 4_800)
        let mixed = run(delay: 0.10873, gain: 0.45, nearGain: 0.072)
        let independent = run(delay: 0.10873, gain: 0, nearGain: 0.072)
        let silent = run(delay: 0.10873, gain: 0)

        print("Direct echo RMS ratio", rms(echo.after) / rms(echo.before))
        print("Reflected echo RMS ratio", rms(reflected.after) / rms(reflected.before))
        print("Delayed echo RMS ratio", rms(longRoute.after) / rms(longRoute.before))
        print("100 ms capture echo RMS ratio", rms(largeBuffers.after) / rms(largeBuffers.before))
        print("Mixed near-end recovery error while speaking", errorWhileSpeaking(mixed.after, mixed.near))
        print("Mixed near-end correlated gain", gain(mixed.after, mixed.near))
        print("Independent speech recovery error", errorWhileSpeaking(independent.after, independent.near))
        print("Residual reflected frames over VAD threshold after playback", reflected.loudFramesAfterRender)
        print("Echo would admit a turn", echo.echoSpeechAdmitted, reflected.echoSpeechAdmitted,
              longRoute.echoSpeechAdmitted, largeBuffers.echoSpeechAdmitted)

        try require(rms(echo.before) > 0.01 && rms(echo.after) < rms(echo.before) * 0.24, "Split-route echo leaked above target")
        try require(rms(longRoute.after) < rms(longRoute.before) * 0.24, "Long split-route echo leaked above target")
        try require(!echo.echoSpeechAdmitted && !reflected.echoSpeechAdmitted && !longRoute.echoSpeechAdmitted &&
                    !largeBuffers.echoSpeechAdmitted, "Echo-only capture could interrupt")
        try require(errorWhileSpeaking(mixed.after, mixed.near) < 0.35 && gain(mixed.after, mixed.near) > 0.85,
                    "Simultaneous near-end speech was lost or contaminated by echo")
        try require(errorWhileSpeaking(independent.after, independent.near) < 0.05, "Independent near-end speech was modified")
        try require(rms(silent.after) == 0 && echo.resetRetiredReference, "Silence or graph reset left an echo reference")
        print("PASS: timestamped split-route echo rejection, simultaneous near-end speech, quiet input and graph reset")
    }

    private static func run(delay: Double, gain: Float, reflection: Float = 0, nearGain: Float = 0,
                            captureFrames: Int = Self.captureFrames) -> Result {
        let echo = CallPlaybackEcho()
        let render = makeSignal(rate: renderRate, length: Int(renderRate * renderEnd), pitch: 119, seed: 401)
        let microphones = makeSignal(rate: captureRate, length: Int(captureRate * 1.25), pitch: 163, seed: 175)
        var processed = Result()
        var nextRender = 0
        var evidence = CallSpeechEvidence()
        let gate = SpeechActivityGate()
        var previouslyFiltered: (AVAudioPCMBuffer, AVAudioTime)?

        for frame in stride(from: 0, to: microphones.count - captureFrames, by: captureFrames) {
            let time = Double(frame) / captureRate
            while nextRender < render.count, Double(nextRender) / renderRate <= time {
                let slice = Array(render[nextRender..<min(render.count, nextRender + renderFrames)])
                echo.record(buffer(slice, rate: renderRate), at: timestamp(Double(nextRender) / renderRate))
                nextRender += slice.count
            }
            let near = microphones[frame..<frame + captureFrames].enumerated().map { index, value in
                let nearTime = time + Double(index) / captureRate
                return (0.20..<0.58).contains(nearTime) ? value * nearGain : 0
            }
            let capture = near.enumerated().map { index, value in
                let microphoneTime = time + Double(index) / captureRate
                let direct = interpolated(render, at: (microphoneTime - delay) * renderRate)
                let wall = interpolated(render, at: (microphoneTime - delay - 0.00825) * renderRate)
                return value + gain * direct + reflection * wall
            }
            let capturedBuffer = buffer(capture, rate: captureRate)
            let capturedTime = timestamp(time)
            let filtered = echo.filter(capturedBuffer, at: capturedTime)
            if filtered !== capturedBuffer { previouslyFiltered = (capturedBuffer, capturedTime) }
            let output = Array(UnsafeBufferPointer(start: filtered.floatChannelData![0], count: captureFrames))
            let level = rms(output)
            evidence.observe(voiced: level >= gate.threshold, seconds: Double(captureFrames) / captureRate)
            evidence.detect(true)
            if evidence.takeStart() { processed.echoSpeechAdmitted = true }
            if time > renderEnd && level >= gate.threshold { processed.loudFramesAfterRender += 1 }
            processed.near.append(contentsOf: near)
            processed.before.append(contentsOf: capture)
            processed.after.append(contentsOf: output)
        }
        if let (capture, time) = previouslyFiltered {
            echo.reset()
            processed.resetRetiredReference = echo.filter(capture, at: time) === capture
        }
        return processed
    }

    private static func timestamp(_ seconds: Double) -> AVAudioTime {
        AVAudioTime(hostTime: AVAudioTime.hostTime(forSeconds: origin + seconds))
    }

    private static func buffer(_ samples: [Float], rate: Double) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        output.frameLength = output.frameCapacity
        samples.withUnsafeBufferPointer { output.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
        return output
    }

    private static func makeSignal(rate: Double, length: Int, pitch: Double, seed: UInt32) -> [Float] {
        var phase = 0.0
        var state = seed
        var breath = 0.0
        return (0..<length).map { frame in
            let t = Double(frame) / rate
            state = 1_664_525 &* state &+ 1_013_904_223
            breath = breath * 0.92 + 0.08 * (Double(state >> 16) / 32_768 - 1)
            phase += 2 * .pi * (pitch + 19 * sin(39 * t) + 11 * sin(101 * t)) / rate
            let voice = sin(phase) + 0.51 * sin(2 * phase + 93 * t) + 0.24 * sin(3 * phase)
            let syllable = 0.28 + 0.12 * sin(31 * t) + 0.05 * sin(137 * t)
            return Float(syllable * voice + 0.18 * breath)
        }
    }

    private static func interpolated(_ input: [Float], at index: Double) -> Float {
        guard index >= 0, index < Double(input.count) else { return 0 }
        let left = Int(index), right = min(input.count - 1, left + 1)
        return input[left] + Float(index - Double(left)) * (input[right] - input[left])
    }

    private static func rms(_ samples: [Float]) -> Float {
        (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }

    private static func errorWhileSpeaking(_ output: [Float], _ near: [Float]) -> Float {
        let sounding = zip(output, near).filter { abs($0.1) > 0.000001 }
        return rms(sounding.map { $0 - $1 }) / rms(sounding.map(\.1))
    }

    private static func gain(_ output: [Float], _ near: [Float]) -> Float {
        let shared = zip(output, near).reduce(Float(0)) { $0 + $1.0 * $1.1 }
        let power = near.reduce(Float(0)) { $0 + $1 * $1 }
        return shared / power
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw NSError(domain: "CallPlaybackEcho", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
}

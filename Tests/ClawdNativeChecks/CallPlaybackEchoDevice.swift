import AppKit
import AVFoundation
import Foundation
@testable import Plaude

/// Opt-in local speaker-to-microphone replay. Records aggregate levels in
/// memory only, requires existing microphone authorization, and uses no ASR.
@main struct CallPlaybackEchoDeviceChecks {
    private struct Frame {
        let timestamp: Double
        let seconds: Double
        let level: Float
    }

    private final class Levels: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Frame] = []

        func add(_ level: Float, buffer: AVAudioPCMBuffer) {
            let seconds = Double(buffer.frameLength) / buffer.format.sampleRate
            lock.lock()
            samples.append(Frame(timestamp: ProcessInfo.processInfo.systemUptime, seconds: seconds, level: level))
            lock.unlock()
        }

        func read(from start: Double, to end: Double) -> [Frame] {
            lock.lock()
            defer { lock.unlock() }
            return samples.filter { $0.timestamp >= start && $0.timestamp < end }
        }
    }

    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let arguments = CommandLine.arguments
        guard (2...3).contains(arguments.count), arguments[1] == "--device-replay",
              let volume = Float(arguments.count == 3 ? arguments[2] : "0.20"), (0.05...0.45).contains(volume) else {
            throw error("Specify --device-replay [0.05...0.45] to test the existing microphone and speakers")
        }
        guard #available(macOS 26.0, *),
              AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw error("Existing microphone permission and macOS 26 or later are required")
        }
        let route = CallAudioRoute.current
        guard route.usesSplitDevices, !route.allowsVoiceProcessing else {
            throw error("The current input and output do not use the split-device fallback")
        }
        let clip = try samples()
        let raw = try await replay(clip, filtered: false, volume: volume)
        try await Task.sleep(for: .milliseconds(350))
        let filtered = try await replay(clip, filtered: true, volume: volume)
        let measurement = [
            "sameSplitRoute": route.input.id == CallAudioRoute.current.input.id && route.output.id == CallAudioRoute.current.output.id,
            "graphVolume": volume,
            "raw": raw,
            "filtered": filtered
        ] as [String: Any]
        let data = try JSONSerialization.data(withJSONObject: measurement, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    }

    @available(macOS 26.0, *)
    @MainActor private static func replay(_ samples: [Float], filtered: Bool, volume: Float) async throws -> [String: Any] {
        let captureEngine = AVAudioEngine()
        let graph = ClawdAudioGraph(makeEngine: { captureEngine })
        let token = UUID()
        let levels = Levels()
        let input = captureEngine.inputNode
        graph.reserveInput(token)
        try await graph.prepareInput(token)
        let format = input.outputFormat(forBus: 0)
        if filtered {
            try await graph.startInput(token, format: format) { buffer, level in levels.add(level, buffer: buffer) }
        } else {
            input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
                levels.add(SpeechListen.level(of: buffer), buffer: buffer)
            }
            captureEngine.prepare()
            try captureEngine.start()
        }
        defer {
            if !filtered { input.removeTap(onBus: 0) }
            graph.cancelInput(token, stopDevice: true)
        }
        let baselineStart = ProcessInfo.processInfo.systemUptime
        try await Task.sleep(for: .milliseconds(450))
        let start = ProcessInfo.processInfo.systemUptime + 0.12
        let end = start + Double(samples.count) / 22_050
        graph.play(samples, index: 0, at: start, voice: true, volume: volume)
        try await Task.sleep(for: .seconds(end - start + 0.55))
        let quiet = levels.read(from: baselineStart, to: start)
        let playback = levels.read(from: start + 0.04, to: end + 0.16)
        guard quiet.count >= 5, playback.count >= 5 else { throw error("Did not receive enough live PCM frames") }
        var gate = SpeechActivityGate()
        for frame in quiet { gate.observeQuiet(frame.level) }
        var evidence = CallSpeechEvidence()
        evidence.detect(true)
        var heard = false
        for frame in playback {
            let threshold = heard ? gate.continuationThreshold : gate.threshold
            heard = frame.level >= threshold
            evidence.observe(voiced: heard, seconds: frame.seconds)
        }
        return [
            "inputRate": format.sampleRate,
            "inputChannels": format.channelCount,
            "quietRmsP90": percentile90(quiet.map(\.level)),
            "playbackRmsP90": percentile90(playback.map(\.level)),
            "framesWithPlayback": playback.count,
            "minimumCallbackMilliseconds": (playback.map(\.seconds).min() ?? 0) * 1_000,
            "maximumCallbackMilliseconds": (playback.map(\.seconds).max() ?? 0) * 1_000,
            "longestVoicedMilliseconds": evidence.longestVoice * 1_000,
            "acousticEvidenceWouldAdmitGivenSpeechDetector": evidence.takeStart()
        ]
    }

    @available(macOS 26.0, *)
    @MainActor private static func samples() throws -> [Float] {
        let path = "Artifacts/companion-character-voices-20261120/yukino-medium.wav"
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let native = file.processingFormat
        guard file.length > 0, file.length < AVAudioFramePosition(native.sampleRate * 7),
              let input = AVAudioPCMBuffer(pcmFormat: native, frameCapacity: AVAudioFrameCount(file.length)),
              let outputFormat = AVAudioFormat(standardFormatWithSampleRate: 22_050, channels: 1),
              let converter = AVAudioConverter(from: native, to: outputFormat) else {
            throw error("Cannot open the existing Japanese synthesis fixture")
        }
        try file.read(into: input)
        return SpeechListen.convert(input, using: converter, to: outputFormat).flatMap { buffer in
            Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
        }
    }

    private static func percentile90(_ values: [Float]) -> Float {
        values.sorted()[Int(Double(values.count - 1) * 0.9)]
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "CallPlaybackEchoDevice", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

import AppKit
import CryptoKit
import PiKit
@testable import Plaude

@main struct BotSpeechOutputChecks {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); NSApp.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }
        NSApp.run()
    }
    @MainActor static func run() async throws {
        var frames = 0, peak: Float = 0, started = false, finished = false
        let suite = "plaude.bot-phoneme-check." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = InterfacePreferences(defaults: defaults)
        guard ClawdSpeechPlayback.stableText("Hello wor", language: "en", complete: false) == "Hello ",
              ClawdSpeechPlayback.stableText("今日", language: "ja", complete: false).isEmpty,
              !ClawdSpeechPlayback.stableText("现在开始本机语音测试", language: "zh", complete: false).isEmpty,
              ClawdSpeechPlayback.stableText("Hello wor", language: "en", complete: true) == "Hello wor" else {
            throw RPCError("Shared Small C lexical streaming boundaries changed")
        }
        var cursor = BotVoiceReplyCursor()
        guard !cursor.take(id: "no-punctuation", text: "现在开始本机语音测试", complete: false).isEmpty else {
            throw RPCError("Bot still waits for a full sentence before audio")
        }
        let text = "这是一次本机语音测试。"
        let units: [ClawdSpeechUnit] = await withCheckedContinuation { continuation in
            ClawdPhonemizer.shared.units(text, language: "zh") { continuation.resume(returning: $0) }
        }
        let original = ClawdAudio(preferences: preferences, dryRun: true)
        let expected = units.map { original.voiceSamples(for: $0) }.filter { !$0.isEmpty }
        var received: [[Float]] = [], scheduledTimes: [Double] = []
        let graph = ClawdAudioGraph()
        let output = BotVoiceSpeech(graph: graph, preferences: preferences, schedule: { samples, at, complete in
            frames += samples.count; peak = max(peak, samples.map(abs).max() ?? 0)
            received.append(samples); scheduledTimes.append(at)
            // Retain the production playback clock without opening a device.
            let delay = max(0, at - ProcessInfo.processInfo.systemUptime) + Double(samples.count) / 22050
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { complete() }
        })
        output.onSpeaking = { speaking, speaker in
            if speaking { started = speaker == "bot-voice-smoke" }
            else if started { finished = true }
        }
        output.onError = { error in fputs("Speech error: \(error)\n", stderr) }
        output.enqueue(text, speaker: "bot-voice-smoke")
        for _ in 0..<600 { if finished { break }; try await Task.sleep(for: .milliseconds(25)) }
        guard started, finished, frames > 2205, peak > 0.001, !graph.isRunning else { throw RPCError("Native speech did not produce playable PCM, finish its clock, or stay offline") }
        guard !expected.isEmpty, !received.isEmpty, received.allSatisfy({ expected.contains($0) }),
              zip(scheduledTimes, scheduledTimes.dropFirst()).allSatisfy({ $0 <= $1 }) else { throw RPCError("Bot voice differs from Small C's exact bank PCM or voice clock") }
        output.enqueue("这段声音应该被取消。", speaker: "cancelled")
        output.stop(); let stoppedFrames = frames
        try await Task.sleep(for: .milliseconds(250))
        guard frames == stoppedFrames else { throw RPCError("Cancelled synthesis scheduled late audio") }
        let report: [String: Any] = ["passed": true, "source": "Small C original ClawdPhonemizer + voice.caf/bank.json + ClawdAudio.voiceSamples + ClawdVoiceClock", "exactSmallCBankPCM": true, "phonemeBuffers": received.count, "framesAt22050Hz": frames, "peak": peak, "playedBy": "clocked PCM sink; no microphone or output device", "cancellationFence": true]
        let path = URL(fileURLWithPath: "Artifacts/dot-bot-voice-20261115/speech-verification.json")
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: path)
        print("PASS: Bot PCM matches Small C original bank exactly, drains shared voice clock and rejects cancelled phonemization; no audio hardware opened")
    }
}

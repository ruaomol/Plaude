import AppKit
@testable import Plaude

/// Exercise a stalled network tail while the caption clock continues to tick.
/// Uses the production dictionary and silent native scheduling, without a
/// model request, microphone capture or device playback.
@main struct CallSpeechPreparationChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let suite = "plaude.speech-preparation." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.clawdSounds = true; preferences.clawdVoice = true
        await withCheckedContinuation { continuation in
            ClawdPhonemizer.shared.units("你好 Hello こんにちは", language: "zh") { _ in continuation.resume() }
        }
        var rows = [[String: Any]]()
        for repetitions in [4, 24, 72] {
            let text = String(repeating: "今天我们认真检查实际操作，", count: repetitions) + "pending"
            let audio = ClawdAudio(preferences: preferences, dryRun: true); audio.setShown(true)
            let speech = ClawdSpeechPlayback(audio: audio, preferences: preferences)
            speech.begin("")
            let analysisBegan = ProcessInfo.processInfo.systemUptime
            speech.append(text)
            let initialAnalysisMS = (ProcessInfo.processInfo.systemUptime - analysisBegan) * 1000
            speech.reveal(0..<1)
            for _ in 0..<500 where audio.scheduledUnits == 0 { try await Task.sleep(for: .milliseconds(10)) }
            precondition(audio.scheduledUnits > 0, "The stable prefix did not become audible")
            let before = audio.scheduledUnits
            var samples = [Double]()
            for _ in 0..<9 {
                let began = ProcessInfo.processInfo.systemUptime
                for _ in 0..<120 { speech.reveal(0..<1) }
                samples.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
            }
            precondition(audio.scheduledUnits == before, "Repeated caption ticks replayed a spoken prefix")
            samples.sort()
            rows.append(["utf16": text.utf16.count, "ticksPerSample": 120, "samples": samples.count,
                         "initialAnalysisMS": initialAnalysisMS,
                         "medianMS": samples[samples.count / 2], "maxMS": samples.last!])
            speech.stop(); audio.stop()
        }
        try await checkBoundaries(preferences)
        let report: [String: Any] = ["passed": true, "modelCalls": 0, "microphoneCaptured": false,
                                   "audiblePlayback": false, "boundariesPassed": true, "captionTickCost": rows]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        if let index = CommandLine.arguments.firstIndex(of: "--report"), index + 1 < CommandLine.arguments.count {
            try data.write(to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        }
        print(String(decoding: data, as: UTF8.self))
    }

    @MainActor static func checkBoundaries(_ preferences: InterfacePreferences) async throws {
        func count(_ text: String) async -> Int {
            await withCheckedContinuation { continuation in
                ClawdPhonemizer.shared.units(text, language: "en") { continuation.resume(returning: $0.count) }
            }
        }
        let audio = ClawdAudio(preferences: preferences, dryRun: true); audio.setShown(true)
        let speech = ClawdSpeechPlayback(audio: audio, preferences: preferences)
        defer { speech.stop(); audio.stop() }
        func expect(_ value: Int) async throws {
            for _ in 0..<500 where audio.scheduledUnits < value { try await Task.sleep(for: .milliseconds(10)) }
            precondition(audio.scheduledUnits == value, "A lexical boundary lost or replayed pronunciation units: \(audio.scheduledUnits)/\(value)")
        }
        let hello = await count("Hello"), full = await count("Hello friend"), extended = await count("Hello friend again")
        speech.begin(""); speech.append("Hello"); speech.reveal(0..<5)
        for _ in 0..<30 { speech.reveal(0..<5) }
        precondition(audio.scheduledUnits == 0, "An incomplete English word was pronounced")
        speech.append("Hello friend"); speech.reveal(5..<12)
        try await expect(hello)
        speech.flush(); try await expect(full)
        speech.append("Hello friend again"); speech.reveal(12..<18)
        try await expect(full)
        speech.finish(); try await expect(extended)

        // begin is the replacement/turn boundary, including equal UTF-16 size.
        // The cancelled dictionary callback must not overwrite the new word.
        speech.stop()
        let before = audio.scheduledUnits, world = await count("world")
        speech.begin("Hello"); speech.reveal(0..<5)
        speech.begin("world"); speech.reveal(0..<5)
        try await expect(before + world)
        try await Task.sleep(for: .milliseconds(100))
        precondition(audio.scheduledUnits == before + world)

        speech.stop()
        let beforeCourtesy = audio.scheduledUnits
        precondition(speech.acknowledge("我来弄。", language: "zh"))
        let courtesy = ClawdToolAcknowledgement.prepared("我来弄。", language: "zh")!.count
        speech.append("Hello friend"); speech.reveal(0..<12); speech.finish()
        precondition(!speech.isAcknowledging, "Ready prose waited for the courtesy")
        try await expect(beforeCourtesy + courtesy + full)
        speech.stop()
        var late = 0; speech.onSpeak = { _ in late += 1 }
        speech.begin("Hello friend"); speech.reveal(0..<12); speech.stop()
        try await Task.sleep(for: .milliseconds(100))
        precondition(late == 0, "A stopped preparation advanced the next turn's speech offset")
    }
}

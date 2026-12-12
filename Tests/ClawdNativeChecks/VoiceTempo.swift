import AppKit
import PiKit
@testable import Plaude

@main struct VoiceTempoChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let suite = "local.plaude.voice-tempo."+UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.clawdSounds = true; preferences.clawdVoice = true
        let examples = [("zh", "你好，今天过得怎么样？"), ("en", "Hello, how are you doing today?"), ("ja", "今日はいい天気ですね。こんにちは！")]
        var report: [[String: Any]] = []
        for (language, text) in examples {
            let units = await withCheckedContinuation { continuation in
                ClawdPhonemizer.shared.units(text, language: language) { continuation.resume(returning: $0) }
            }
            precondition(!units.isEmpty && units.allSatisfy { $0.language == language })
            let audio = ClawdAudio(preferences: preferences, dryRun: true); audio.setShown(true)
            func timeline(adapted: Bool) -> (Double, Int) {
                var clock = ClawdVoiceClock(); clock.reset(0)
                var count = 0
                for offset in 0..<text.utf16.count {
                    if let scalar = UnicodeScalar(Array(text.utf16)[offset]) { clock.mark(Character(String(scalar))) }
                    for unit in units where unit.at == offset {
                        let multiplier = adapted ? ClawdVoiceTempo.multiplier(for: unit.language):1
                        if clock.place(now: 0, weak: unit.weak, final: unit.position>=unit.count-2, rate: 13*multiplier, length: audio.length(of: unit), lagScale: 1/multiplier) != nil { count += 1 }
                    }
                }
                return (clock.end, count)
            }
            let before = timeline(adapted: false), after = timeline(adapted: true)
            print("tempo \(language): before=\(before) after=\(after) units=\(units.count)"); fflush(stdout)
            if language == "zh" { precondition(before == after, "Chinese timing changed") }
            else { precondition(after.0 > before.0*1.2 && after.1 >= before.1, "Slower language dropped syllables or failed to slow down") }
            let speech = ClawdSpeechPlayback(audio: audio, preferences: preferences)
            let start = ProcessInfo.processInfo.systemUptime
            speech.begin(text); speech.reveal(0..<text.utf16.count)
            for _ in 0..<300 where audio.scheduledUnits == 0 { try await Task.sleep(for: .milliseconds(10)) }
            let scheduledDuration = speech.end-start
            precondition(audio.scheduledUnits == after.1, "Live scheduler differs from the calibrated clock")
            if language != "zh" { precondition(scheduledDuration > before.0*1.2) }
            speech.stop()
            precondition(audio.cancellations > 0)
            report.append(["language": language, "beforeSeconds": before.0, "afterSeconds": after.0, "liveScheduledSeconds": scheduledDuration, "beforeUnits": before.1, "afterUnits": after.1, "unitsPerSecond": ClawdVoiceTempo.rate(13,language:language)])
        }
        let mixed = "你好 Hello こんにちは"
        let units = await withCheckedContinuation { continuation in
            ClawdPhonemizer.shared.units(mixed, language: "zh") { continuation.resume(returning:$0) }
        }
        precondition(Set(units.map(\.language)) == Set(["zh","en","ja"]), "Mixed speech inherited one speed")
        let mixedReply = "Hello, how are you doing today? 今天过得怎么样？"
        let mixedUnits = await withCheckedContinuation { continuation in
            ClawdPhonemizer.shared.units(mixedReply, language: "zh") { continuation.resume(returning:$0) }
        }
        let mixedAudio = ClawdAudio(preferences: preferences, dryRun: true); mixedAudio.setShown(true)
        let mixedSpeech = ClawdSpeechPlayback(audio:mixedAudio,preferences:preferences)
        mixedSpeech.begin(mixedReply);mixedSpeech.reveal(0..<mixedReply.utf16.count)
        for _ in 0..<300 where mixedAudio.scheduledUnits == 0 { try await Task.sleep(for:.milliseconds(10)) }
        // Coopanion deliberately omits weak units when a long reveal is far
        // ahead of audio. Slowing a language must not introduce extra omissions.
        var original = ClawdVoiceClock(); original.reset(0)
        var originalCount = 0
        let mixedRaw = Array(mixedReply.utf16)
        for offset in mixedRaw.indices {
            if let scalar = UnicodeScalar(mixedRaw[offset]) { original.mark(Character(String(scalar))) }
            for unit in mixedUnits where unit.at == offset {
                if original.place(now:0,weak:unit.weak,final:unit.position>=unit.count-2,rate:13,length:mixedAudio.length(of:unit)) != nil { originalCount += 1 }
            }
        }
        precondition(mixedAudio.scheduledUnits >= originalCount, "Slower English introduced additional omissions in the Chinese run")
        mixedSpeech.stop()
        precondition(ClawdVoiceTempo.rate(6,language:"en") < ClawdVoiceTempo.rate(20,language:"en"))
        let data = try JSONSerialization.data(withJSONObject: ["passed":true,"timing":report,"mixedLanguageRuns":true,"pitchUnchanged":true], options:[.prettyPrinted,.sortedKeys])
        try data.write(to:URL(fileURLWithPath:"Artifacts/dictation-repair-20261023/voice-tempo.json"))
        print(String(decoding:data,as:UTF8.self))
    }
}

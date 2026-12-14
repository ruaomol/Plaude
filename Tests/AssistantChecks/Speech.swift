import AppKit
import AVFoundation
@testable import PiriAssistant

/// Run the production Cuet recognizer without opening the microphone.
@main struct SpeechCheck {
    @MainActor static func main() async throws {
        guard #available(macOS 26, *) else { print("SKIP native speech on this OS"); return }
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let file = try AVAudioFile(forReading: url)
        let length = Double(file.length) / file.processingFormat.sampleRate
        let speech = NativeCallSpeech(audioFileURL: url)
        let start = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Double { ProcessInfo.processInfo.systemUptime - start }
        let expected = max(1, Int(ProcessInfo.processInfo.environment["CUET_EXPECT_UTTERANCES"] ?? "1") ?? 1)
        var starts = [Double](), endpoints = [Double](), finals = [Double](), partials = [Double]()
        speech.onSpeechStart = { starts.append(elapsed()) }
        var first: Double?, end: Double?, final: Double?, failure: String?
        var revisions = Set<String>(), utterances = [String]()
        speech.onError = { failure = $0 }
        speech.onPartialSnapshot = { snapshot in
            precondition(snapshot.text.hasPrefix(snapshot.confirmedPrefix))
            guard !snapshot.text.isEmpty else { return }
            if first == nil { first = elapsed() }
            if partials.count == finals.count { partials.append(elapsed()) }
            revisions.insert(snapshot.text)
        }
        speech.onEndpoint = { end = elapsed(); endpoints.append(elapsed()) }
        speech.onUtterance = { utterances.append($0); final = elapsed(); finals.append(elapsed()) }
        speech.start()
        while failure == nil && finals.count < expected && elapsed() < length + 20 {
            try await Task.sleep(for: .milliseconds(50))
        }
        await speech.finish()
        speech.cancel()
        if let failure { throw NSError(domain: failure, code: 1) }
        print("Cuet speech: first=\(first ?? -1), endpoint=\(end ?? -1), final=\(final ?? -1), revisions=\(revisions.count), utterances=\(utterances)")
        print("starts=\(starts), partials=\(partials), endpoints=\(endpoints), finals=\(finals)")
        guard utterances.count == expected, utterances.allSatisfy({ !$0.isEmpty }),
              revisions.count > 1, let first, let final, first < final,
              !utterances.joined().isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        print("PASS on-device transcriptions preceded final utterance")
    }
}

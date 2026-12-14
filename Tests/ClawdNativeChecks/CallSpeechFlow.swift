import AppKit
import AVFoundation
@testable import Plaude

/// Real on-device detection/transcription of generated fixtures. No microphone,
/// model request, audible playback or user window is involved.
@main struct CallSpeechFlowChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        var noise = CallSpeechEvidence()
        for _ in 0..<100 { noise.observe(voiced: true, seconds: 0.02) }
        precondition(!noise.takeStart(), "RMS alone interrupted the assistant")
        var clicks = CallSpeechEvidence()
        clicks.recognize("嗯")
        for _ in 0..<8 {
            clicks.observe(voiced: true, seconds: 0.06)
            clicks.observe(voiced: false, seconds: 0.15)
        }
        precondition(!clicks.takeStart(), "Separated clicks accumulated into speech")
        var short = CallSpeechEvidence()
        short.observe(voiced: true, seconds: 0.16)
        precondition(!short.canFinalize)
        short.recognize("好")
        precondition(short.canFinalize && !short.takeStart())
        var speech = CallSpeechEvidence()
        speech.recognize("等一下")
        for _ in 0..<13 { speech.observe(voiced: true, seconds: 0.02) }
        precondition(speech.takeStart() && !speech.takeStart(), "A genuine utterance must be admitted once")
        var detector = CallSpeechEvidence()
        detector.detect(true); detector.observe(voiced: true, seconds: 0.26)
        precondition(detector.takeStart(), "Native speech evidence should not wait for final text")
        guard CommandLine.arguments.count > 1 else {
            print("PASS: acoustic/lexical/detector evidence, short impulses and single admission")
            return
        }
        guard #available(macOS 26.0, *) else { return }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let noiseOnly = CommandLine.arguments.dropFirst(2).contains("noise")
        let followUps = CommandLine.arguments.dropFirst(2).contains("follow-ups")
        let file = try AVAudioFile(forReading: url)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        let recognition = NativeCallSpeech(audioFileURL: url)
        if followUps { recognition.configureForDuet() }
        let began = ProcessInfo.processInfo.systemUptime
        var ready: Double?, firstPartial: Double?, starts = [Double](), endpoints = [Double](), utterances = [String](), diagnostics = [String](), failure: String?
        recognition.onStatus = { _ in ready = ProcessInfo.processInfo.systemUptime }
        recognition.onPartial = { text in if !text.isEmpty, firstPartial == nil { firstPartial = ProcessInfo.processInfo.systemUptime - began } }
        recognition.onSpeechStart = { starts.append(ProcessInfo.processInfo.systemUptime - began) }
        recognition.onEndpoint = { endpoints.append(ProcessInfo.processInfo.systemUptime - began) }
        recognition.onUtterance = { utterances.append($0) }
        recognition.onDiagnostic = { diagnostics.append($0) }
        recognition.onError = { failure = $0 }
        recognition.start()
        while failure == nil, ProcessInfo.processInfo.systemUptime - began < duration + 30 {
            try await Task.sleep(for: .milliseconds(50))
            if let ready, ProcessInfo.processInfo.systemUptime - ready > duration + 7 { break }
        }
        recognition.cancel()
        let text = utterances.joined()
        let passed = failure == nil && (noiseOnly ? starts.isEmpty && utterances.isEmpty :
            followUps ? starts.count == 3 && endpoints.count == 3 && utterances.count == 3 &&
                utterances[0].contains("上海") && utterances[1].contains("后天") && utterances[2].contains("北京") :
            starts.count == 1 && utterances.count == 1 && text.contains("今天工作有点累") && text.contains("我想和你聊两句"))
        let report: [String: Any] = ["passed": passed, "fixture": url.lastPathComponent, "duration": duration,
            "speechStarts": starts, "endpoints": endpoints, "utterances": utterances, "error": failure ?? "",
            "recognizerReadySeconds": ready.map { $0 - began } ?? -1, "firstPartialSeconds": firstPartial ?? -1,
            "diagnostics": diagnostics, "microphoneCaptured": false, "modelCalls": 0]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        let output = URL(fileURLWithPath: "Artifacts/call-flow-20261115/\(noiseOnly ? "noise" : followUps ? "follow-ups" : "speech")-native.json")
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: output)
        print(String(decoding: data, as: UTF8.self))
        precondition(passed, "Native speech flow regression")
    }
}

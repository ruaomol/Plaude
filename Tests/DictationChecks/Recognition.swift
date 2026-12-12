import AppKit
import AVFoundation
@testable import Plaude

@main struct RecognitionChecks {
    @MainActor static func main() async throws {
        guard #available(macOS 26.0, *) else { return }
        _ = NSApplication.shared
        let url = URL(fileURLWithPath: CommandLine.arguments[2])
        let mode = CommandLine.arguments[1]
        let session: any DictationSession
        var diagnostics: [String] = []
        if mode == "call" {
            let engine = NativeCallSpeech(audioFileURL: url)
            engine.onDiagnostic = { diagnostics.append($0) }
            session = engine
        } else {
            let engine = SpeechListen(audioFileURL: url)
            engine.onDiagnostic = { diagnostics.append($0) }
            session = engine
        }
        var partials: [String] = [], utterances: [String] = [], error: String?
        var ready: Double?, first: Double?, frames = 0
        var endpoints:[Double]=[],finals:[Double]=[]
        let start = ProcessInfo.processInfo.systemUptime
        session.onPartial = { text in
            if !text.isEmpty { partials.append(text); if first == nil { first = ProcessInfo.processInfo.systemUptime-start } }
        }
        session.onStatus = { status in if status == "正在听写…" { ready = ProcessInfo.processInfo.systemUptime-start } }
        session.onEndpoint = { endpoints.append(ProcessInfo.processInfo.systemUptime-start) }
        session.onUtterance = { utterances.append($0);finals.append(ProcessInfo.processInfo.systemUptime-start) }
        session.onError = { error = $0 }
        session.onLevel = { _ in frames += 1 }
        session.start()
        let file = try AVAudioFile(forReading: url)
        let duration = Double(file.length)/file.processingFormat.sampleRate
        while ProcessInfo.processInfo.systemUptime-start < duration+30, error == nil {
            try await Task.sleep(for: .milliseconds(100))
            if let ready, ProcessInfo.processInfo.systemUptime-start > ready+duration+6 { break }
        }
        let stop = ProcessInfo.processInfo.systemUptime
        let final = await session.finish()
        let report: [String: Any] = ["mode": mode,"engine":"SpeechTranscriber", "fixture": url.lastPathComponent, "readySeconds": ready ?? -1, "firstPartialSeconds": first ?? -1, "frames": frames, "duration": duration, "final": final, "partials": partials, "utterances": utterances,"endpointSeconds":endpoints,"finalSeconds":finals, "error": error ?? "", "diagnostics": diagnostics, "finishSeconds": ProcessInfo.processInfo.systemUptime-stop]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted,.sortedKeys])
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[3]))
        print(String(decoding: data, as: UTF8.self))
        if (partials.last ?? "").isEmpty || error != nil { exit(1) }
        let text = mode == "call" ? utterances.joined():final
        let expected:[String]
        if CommandLine.arguments.count>4 {
            expected=try JSONDecoder().decode([String].self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[4])))
        } else {
            expected = url.lastPathComponent.contains("japanese") ? ["こんにちは", "今日は仕事", "あなたと話したい"] : url.lastPathComponent.contains("english") ? ["Hello there", "weather is really nice today", "I would like to talk with you"] : ["今天工作有点累", "我想和你聊两句"]
        }
        for phrase in expected { precondition(text.contains(phrase), "Missing recognized phrase: \(phrase)") }
        precondition(ProcessInfo.processInfo.systemUptime-stop < 7, "Finishing dictation stalled")
    }
}

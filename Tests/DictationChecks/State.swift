import AppKit
import AVFoundation
@testable import Plaude

@MainActor private final class SessionProbe: DictationSession {
    var onPartial: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var cancelled = false
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "最终文字" }
    func cancel() { cancelled = true }
}
@main struct DictationStateChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let probe = SessionProbe()
        let input = VoiceInput(requestMicrophone: { true }, makeSession: { probe })
        var received: [String] = []
        input.start { received.append($0) }
        try await Task.sleep(for: .milliseconds(40))
        precondition(input.phase == .listening)
        probe.onPartial?("中途文字")
        let late = probe.onPartial
        await input.finish()
        precondition(received == ["中途文字", "最终文字"] && !input.active)
        late?("已结束会话的迟到文字")
        precondition(received.last == "最终文字")
        input.start { received.append($0) }; input.cancel()
        try await Task.sleep(for: .milliseconds(40))
        precondition(!input.active && !input.requestingPermission)
        input.start { received.append($0) }
        try await Task.sleep(for: .milliseconds(40))
        probe.onError?("听写打不开")
        precondition(!input.active && input.error != nil && probe.cancelled)
        input.start { received.append($0) }
        try await Task.sleep(for: .milliseconds(40))
        precondition(input.active && input.error == nil)
        input.cancel()
        guard #available(macOS 26.0, *) else { return }
        let stereo = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 2400)!
        buffer.frameLength = 2400
        for i in 0..<2400 { buffer.floatChannelData![0][i] = 0; buffer.floatChannelData![1][i] = 0.002 }
        precondition(SpeechListen.level(of: buffer) > 0.0019, "A silent first channel hid the microphone signal")
        var gate = SpeechActivityGate()
        for _ in 0..<20 { gate.observeQuiet(0.0001) }
        precondition(0.002 > gate.threshold && gate.continuationThreshold < gate.threshold)
        precondition(SpeechText.join("今天", "工作") == "今天工作")
        precondition(SpeechText.join("Hello", "there") == "Hello there")
        let segment = SpeechRecognitionSegment(locales: [Locale(identifier: "zh-CN")], format: AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!)
        let start = ProcessInfo.processInfo.systemUptime
        _ = await segment.finish(timeout: 0)
        precondition(ProcessInfo.processInfo.systemUptime-start < 0.3, "Analyzer shutdown held the editor")
        print("PASS: partial/final text, finish/cancel generations, permission cancellation, error retry, quiet/stereo PCM, script-aware spacing and bounded decoder shutdown; no microphone/network")
    }
}

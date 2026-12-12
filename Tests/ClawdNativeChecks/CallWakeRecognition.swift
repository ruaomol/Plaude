import AppKit
import AVFoundation
import Combine
import Speech
@testable import Plaude

/// Run with `python3 Scripts/check-clawd-probe.py CallWakeRecognition`.
/// Uses Apple speech assets and generated files. The probe opens no microphone.
@main struct CallWakeRecognitionChecks {
    private struct Fixture {
        let phrase: String
        let expected: Bool
        var customized = false
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?

        init(_ message: String) { errorDescription = message }
    }

    @MainActor static func main() async throws {
        guard #available(macOS 26.0, *) else {
            print("SKIP macOS 26 or later is required for native wake recognition")
            return
        }
        let speechLocales = Set(await SpeechTranscriber.installedLocales.map(\.identifier))
        let dictationLocales = await DictationTranscriber.installedLocales.map(\.identifier)
        guard ["zh_CN", "en_US", "ja_JP"].allSatisfy(speechLocales.contains), dictationLocales.contains("zh_CN") else {
            print("SKIP install the Chinese, English, and Japanese system speech models and Mandarin Dictation model")
            return
        }
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let fixtures = [
            Fixture(phrase: "彩羽彩羽", expected: false),
            Fixture(phrase: "雪乃雪乃", expected: false),
            Fixture(phrase: "结衣结衣", expected: false),
            Fixture(phrase: "小C小C", expected: true, customized: true),
            Fixture(phrase: "你好小C", expected: true),
            Fixture(phrase: "小羽小羽", expected: false, customized: true),
            Fixture(phrase: "小雪小雪", expected: false, customized: true),
            Fixture(phrase: "我今天吃饭", expected: false),
            Fixture(phrase: "旋来旋来", expected: false),
            Fixture(phrase: "彩羽", expected: false),
            Fixture(phrase: "彩羽 + 1s + 彩羽", expected: false),
        ]
        var audio: [String: URL] = [:]
        for fixture in fixtures where audio[fixture.phrase] == nil {
            let path = directory.appendingPathComponent("\(audio.count).aiff")
            if fixture.phrase == "彩羽 + 1s + 彩羽", let name = audio["彩羽"] {
                try concatenateWithSilence(name, output: path)
            } else {
                try synthesize(fixture.phrase, output: path)
            }
            audio[fixture.phrase] = path
        }
        for fixture in fixtures {
            guard let url = audio[fixture.phrase] else { throw Failure("Missing audio for \(fixture.phrase)") }
            try await check(fixture, audio: url)
        }
        print("PASS \(fixtures.count) native wake recognition cases")
    }

    private static func synthesize(_ phrase: String, output: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", "Tingting (中文（中国大陆）)", "-r", "190", "-o", output.path, phrase]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("Install the Tingting system voice to generate wake audio") }
    }

    private static func concatenateWithSilence(_ input: URL, output: URL) throws {
        let source = try AVAudioFile(forReading: input)
        let format = source.processingFormat
        let silenceFrames = AVAudioFrameCount(format.sampleRate)
        guard let phrase = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(source.length)),
              let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: silenceFrames),
              let silenceChannels = silence.floatChannelData else {
            throw Failure("Could not construct a separated wake phrase")
        }
        try source.read(into: phrase)
        silence.frameLength = silenceFrames
        for channel in 0..<Int(format.channelCount) {
            silenceChannels[channel].update(repeating: 0, count: Int(silenceFrames))
        }
        let destination = try AVAudioFile(forWriting: output, settings: source.fileFormat.settings)
        try destination.write(from: phrase)
        try destination.write(from: silence)
        try destination.write(from: phrase)
    }

    @available(macOS 26.0, *)
    @MainActor private static func check(_ fixture: Fixture, audio: URL) async throws {
        let suite = "local.plaude.wake-check.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw Failure("Could not isolate wake preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.companionWakeEnabled = true
        if fixture.customized {
            preferences.companionWakePhrase = "小 C 小C"
        }
        let file = try AVAudioFile(forReading: audio)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        let voice = VoiceInput(requestMicrophone: { true }, makeSession: { SpeechListen(audioFileURL: audio) })
        let listener = ClawdWakeListener(preferences: preferences, voice: voice)
        let started = ProcessInfo.processInfo.systemUptime
        var ready: Double?
        let status = voice.$status.sink { value in
            if value == "正在听写…", ready == nil { ready = ProcessInfo.processInfo.systemUptime }
        }
        defer { status.cancel(); listener.stop() }
        var woke = false
        listener.onWake = { woke = true }
        listener.configure(available: true)
        while !woke, preferences.companionWakeError == nil,
              ProcessInfo.processInfo.systemUptime < (ready.map { $0 + duration + 2.75 } ?? started + 10) {
            try await Task.sleep(for: .milliseconds(20))
        }
        let observed = woke ? "小 C" : "none"
        let expected = fixture.expected ? "小 C" : "none"
        let configuration = fixture.customized ? "customized" : "default"
        guard ready != nil, preferences.companionWakeError == nil, woke == fixture.expected else {
            throw Failure("\(fixture.phrase) (\(configuration)): expected \(expected), observed \(observed). \(preferences.companionWakeError ?? "")")
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        print("PASS \(fixture.phrase) (\(configuration)) → \(observed) in \(String(format: "%.2f", elapsed))s")
    }
}

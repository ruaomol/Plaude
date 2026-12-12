import AppKit
import Foundation
@testable import Plaude

@MainActor private final class WakeMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    private(set) var starts = 0
    private(set) var cancels = 0
    private(set) var phrasesAtStart: [[String]] = []
    private var configuredPhrases: [String] = []
    func configureForWake(phrases: [String]) { configuredPhrases = phrases }
    func start() {
        starts += 1
        phrasesAtStart.append(configuredPhrases)
        onStatus?("正在听写…")
    }
    func finish() async -> String { "" }
    func cancel() { cancels += 1 }
}

@main @MainActor struct CallWakeCharacters {
    static func main() async throws {
        _ = NSApplication.shared
        let suite = "plaude.call-wake." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["iroha": "彩羽请来", "yukino": "雪乃雪乃", "yui": "结衣结衣"],
                     forKey: "companionCharacterWakePhrases")
        defaults.set(0.5, forKey: "companionWakeCooldown")
        let preferences = InterfacePreferences(defaults: defaults)
        precondition(!preferences.companionWakeEnabled)
        precondition(ClawdWakePhrase.matches("你好，小 C！", configured: preferences.companionWakePhrase))
        precondition(ClawdWakePhrase.matches("小 C，小 C！", configured: preferences.companionWakePhrase))
        let retired = ["彩羽彩羽", "彩羽请来", "雪乃雪乃", "结衣结衣", "結衣，結衣", "明天去开会"]
        for phrase in retired {
            precondition(!ClawdWakePhrase.matches(phrase, configured: preferences.companionWakePhrase))
        }

        let microphone = WakeMicrophone()
        let voice = VoiceInput(requestMicrophone: { true }, makeSession: { microphone })
        let wake = ClawdWakeListener(preferences: preferences, voice: voice)
        defer { wake.stop() }
        var hits = 0
        wake.onWake = {
            precondition(!voice.active && microphone.cancels == microphone.starts)
            hits += 1
        }
        func waitForCapture(_ starts: Int) async throws {
            for _ in 0..<150 {
                wake.configure(available: true)
                if microphone.starts == starts && voice.phase == .listening { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            preconditionFailure("Wake capture did not start with the latest configuration")
        }
        wake.configure(available: true)
        precondition(microphone.starts == 0)
        preferences.companionWakeEnabled = true
        wake.configure(available: false)
        precondition(microphone.starts == 0)
        try await waitForCapture(1)
        precondition(microphone.phrasesAtStart[0] == ["你好小 C", "小 C 小 C"])
        for phrase in retired {
            microphone.onPartial?(phrase)
            try await Task.sleep(for: .milliseconds(185))
            precondition(hits == 0 && microphone.cancels == 0)
        }
        let oldPartial = microphone.onPartial
        oldPartial?("你好，小 C")
        preferences.companionWakePhrase = "小 C 来聊聊"
        wake.configure(available: true)
        try await Task.sleep(for: .milliseconds(210))
        precondition(hits == 0 && microphone.cancels == 1)
        try await waitForCapture(2)
        precondition(microphone.phrasesAtStart[1] == ["小 C 来聊聊"])
        precondition(InterfacePreferences(defaults: defaults).companionWakePhrase == "小 C 来聊聊")
        oldPartial?("小 C 来聊聊")
        microphone.onPartial?("你好，小 C")
        try await Task.sleep(for: .milliseconds(210))
        precondition(hits == 0)
        microphone.onPartial?("小 C，來聊聊。")
        try await Task.sleep(for: .milliseconds(210))
        precondition(hits == 1 && microphone.cancels == 2)
        wake.configure(available: true)
        precondition(microphone.starts == 2, "Reconfiguration bypassed cooldown")
        try await waitForCapture(3)
        preferences.companionWakePhrase = ""
        wake.configure(available: true)
        precondition(!voice.active && microphone.cancels == 3 && hits == 1)
        print("PASS: Little C only, legacy character phrases ignored, custom wake, cooldown and microphone handoff")
    }
}

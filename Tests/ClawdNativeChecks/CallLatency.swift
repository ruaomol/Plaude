import AppKit
import PiKit
@testable import Plaude

/// Measure local latency independently of model/network variability. Uses the
/// production caption state, phonemizer and silent native PCM scheduling path.
@main struct CallLatencyChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let fast = CommandLine.arguments.contains("--expect-fast")
        var captions: [[String: Any]] = []
        for input in ["我想聊聊", String(repeating:"这是一段比较长的口述",count:18)] {
            var stage = ClawdCallPresentation()
            stage.confirm(input,at:0);stage.beginReply()
            var shown = 0.0
            for step in 0...800 {
                let now = 0.15 + Double(step)/100
                stage.reveal("嗯",at:now)
                if case .reply = stage.content { shown=now;break }
            }
            captions.append(["inputCharacters":input.count,"modelFirstTextMS":150,"firstVisibleReplyMS":shown*1000,"addedHoldMS":(shown-0.15)*1000])
            if fast { precondition(shown<=0.16,"A ready reply was hidden behind the input reading timer") }
        }
        let suite="local.plaude.call-latency."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.clawdSounds=true;prefs.clawdVoice=true
        await withCheckedContinuation { continuation in
            ClawdPhonemizer.shared.units("你好 Hello こんにちは",language:"zh") { _ in continuation.resume() }
        }
        var speechRows: [[String:Any]] = []
        for (language,text) in [("zh","今天没什么特别的就是想和你随便聊聊"),("en","Hello friend"),("ja","今日はいい天気ですね")] {
            let audio=ClawdAudio(preferences:prefs,dryRun:true);audio.setShown(true)
            let speech=ClawdSpeechPlayback(audio:audio,preferences:prefs)
            var firstVoice:Double?
            let start=ProcessInfo.processInfo.systemUptime
            audio.onVoiceUnit = { if firstVoice == nil { firstVoice=ProcessInfo.processInfo.systemUptime-start } }
            speech.begin("")
            var streamed=""
            for character in text {
                let from=streamed.utf16.count
                streamed.append(character);speech.append(streamed);speech.reveal(from..<streamed.utf16.count)
                try await Task.sleep(for:.milliseconds(60))
            }
            let generationEnded=ProcessInfo.processInfo.systemUptime-start
            let spokeWhileStreaming=firstVoice != nil
            speech.finish()
            for _ in 0..<200 where firstVoice == nil { try await Task.sleep(for:.milliseconds(10)) }
            speechRows.append(["language":language,"firstVoiceMS":(firstVoice ?? -1)*1000,"generationEndedMS":generationEnded*1000,"spokeWhileStreaming":spokeWhileStreaming])
            precondition(firstVoice != nil,"Native voice did not produce PCM")
            if fast, language == "zh" { precondition(spokeWhileStreaming && firstVoice!<0.3,"Chinese waited for punctuation or completion") }
            speech.stop();audio.stop()
        }
        let result: [String:Any] = ["passed":true,"networkIncluded":false,"captions":captions,"speech":speechRows]
        let data=try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys])
        if let index=CommandLine.arguments.firstIndex(of:"--report"),index+1<CommandLine.arguments.count {
            try data.write(to:URL(fileURLWithPath:CommandLine.arguments[index+1]))
        }
        print(String(decoding:data,as:UTF8.self))
    }
}

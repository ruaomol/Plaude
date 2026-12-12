import AppKit
import AVFoundation
import PiKit
@testable import Plaude

@main struct CallVoiceCheck {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let suite="local.plaude.call-voice."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.clawdSounds=true;prefs.clawdVoice=true
        let outputDirectory:URL
        if let index=CommandLine.arguments.firstIndex(of:"--output"),index+1<CommandLine.arguments.count {
            outputDirectory=URL(fileURLWithPath:CommandLine.arguments[index+1],isDirectory:true)
        } else { outputDirectory=URL(fileURLWithPath:"Artifacts/eidolon-research",isDirectory:true) }
        let previews=outputDirectory.appendingPathComponent("previews",isDirectory:true)
        try FileManager.default.createDirectory(at:previews,withIntermediateDirectories:true)
        let phonemes=ClawdPhonemizer()
        var report:[[String:Any]]=[]
        for (text,language) in [("你好，今天过得怎么样？","zh"),("Hello, how are you doing today?","en"),("今日はいい天気ですね。こんにちは！","ja"),("你好 Clawd, let's talk. 今日は元気？","zh"),("Hello friend","en")] {
            let begin=ProcessInfo.processInfo.systemUptime
            let units:[ClawdSpeechUnit]=await withCheckedContinuation { continuation in phonemes.units(text,language:language) { continuation.resume(returning:$0) } }
            let audio=ClawdAudio(preferences:prefs,dryRun:true);audio.setShown(true)
            let samples=units.flatMap { audio.voiceSamples(for:$0)+Array(repeating:Float(0),count:441) }
            precondition(!samples.isEmpty && samples.allSatisfy(\.isFinite) && samples.contains { abs($0)>0.001 },"Silent voice bank for \(language)")
            let format=AVAudioFormat(standardFormatWithSampleRate:22050,channels:1)!
            let pcm=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(samples.count))!
            pcm.frameLength=pcm.frameCapacity;pcm.floatChannelData![0].update(from:samples,count:samples.count)
            let output=previews.appendingPathComponent("voice-\(report.count)-\(language).caf")
            let file=try AVAudioFile(forWriting:output,settings:format.settings);try file.write(from:pcm)
            let speech=ClawdSpeechPlayback(audio:audio,preferences:prefs)
            speech.begin("")
            var streamed=""
            for char in text {
                let from=streamed.utf16.count
                streamed.append(char);speech.append(streamed);speech.reveal(from..<streamed.utf16.count)
                try await Task.sleep(for:.milliseconds(30))
            }
            speech.finish()
            try await Task.sleep(for:.milliseconds(350))
            precondition(audio.scheduledUnits == units.count,"Streamed synthesis lost or duplicated \(language) syllables: \(audio.scheduledUnits)/\(units.count)")
            report.append(["language":language,"text":text,"dictionaryUnits":units.count,"streamedUnits":audio.scheduledUnits,"timeMS":(ProcessInfo.processInfo.systemUptime-begin)*1000])
            speech.stop();audio.stop()
        }
        let hello=await withCheckedContinuation { continuation in phonemes.units("Hello",language:"en") { continuation.resume(returning:$0) } }
        let full=await withCheckedContinuation { continuation in phonemes.units("Hello friend",language:"en") { continuation.resume(returning:$0) } }
        let flushedAudio=ClawdAudio(preferences:prefs,dryRun:true);flushedAudio.setShown(true)
        let streaming=ClawdSpeechPlayback(audio:flushedAudio,preferences:prefs)
        streaming.begin("");streaming.append("Hello");streaming.reveal(0..<5);streaming.flush()
        // The next segment races the pronunciation callback. Its incomplete
        // trailing word must neither swallow nor replay the flushed segment.
        streaming.append("Hello friend");streaming.reveal(5..<12)
        try await Task.sleep(for:.milliseconds(250))
        precondition(flushedAudio.scheduledUnits == hello.count)
        streaming.flush();try await Task.sleep(for:.milliseconds(250))
        precondition(flushedAudio.scheduledUnits == full.count)
        streaming.stop()
        var lateCues=0;streaming.onSpeak={ _ in lateCues += 1 }
        streaming.begin("Hello friend");streaming.reveal(0..<12);streaming.stop()
        try await Task.sleep(for:.milliseconds(250))
        precondition(lateCues == 0,"An interrupted reply changed the next turn's face")
        flushedAudio.stop()
        let data=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
        try data.write(to:outputDirectory.appendingPathComponent("voice-synthesis.json"))
        print(String(decoding:data,as:UTF8.self))
    }
}

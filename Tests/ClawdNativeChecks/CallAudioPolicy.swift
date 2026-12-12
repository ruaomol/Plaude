import AppKit
import AVFAudio
@testable import Plaude

@main struct CallAudioPolicyChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let engine=AVAudioEngine(),input=engine.inputNode
        // Configure/read the actual Apple node without starting capture or
        // rendering audio. A same-device or built-in route keeps echo cancellation.
        let builtIn = kAudioDeviceTransportTypeBuiltIn
        let speakers = CallAudioRoute(input:.init(transport:builtIn,uid:"BuiltInMicrophoneDevice"),output:.init(transport:builtIn,uid:"BuiltInSpeakerDevice"))
        try CallAudioPolicy.configure(input,route:speakers)
        precondition(input.isVoiceProcessingEnabled && !input.isVoiceProcessingBypassed)
        precondition(input.voiceProcessingOtherAudioDuckingConfiguration.enableAdvancedDucking.boolValue)
        precondition(input.voiceProcessingOtherAudioDuckingConfiguration.duckingLevel == .min)
        input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking:false,duckingLevel:.max)
        try CallAudioPolicy.configure(input,route:speakers)
        precondition(input.voiceProcessingOtherAudioDuckingConfiguration.enableAdvancedDucking.boolValue && input.voiceProcessingOtherAudioDuckingConfiguration.duckingLevel == .min)
        let split = CallAudioRoute(input:.init(transport:kAudioDeviceTransportTypeBluetooth,uid:"buds:input"),output:.init(transport:kAudioDeviceTransportTypeUSB,uid:"edifier"))
        try CallAudioPolicy.configure(input,route:split)
        precondition(!input.isVoiceProcessingEnabled,"Split input and output must not bind capture to the speaker")
        precondition(!engine.isRunning)
        try input.setVoiceProcessingEnabled(false)
        if #available(macOS 26.0, *) {
            let analyzerFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
            let converter = CallInputConverter(to: analyzerFormat)
            let sourceFormats: [(Double, AVAudioChannelCount)] = [(44_100, 1), (48_000, 2), (44_100, 1)]
            for (rate, channels) in sourceFormats {
                let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
                let frameCount = AVAudioFrameCount(rate / 10)
                let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!
                pcm.frameLength = frameCount
                for channel in 0..<Int(channels) {
                    for frame in 0..<Int(frameCount) { pcm.floatChannelData![channel][frame] = 0.1 }
                }
                let output = converter.convert(pcm)
                // The first block allows for the native resampler's filter priming.
                precondition(output.count == 1 && output[0].format.isEqual(analyzerFormat)
                    && (1_200...1_650).contains(output[0].frameLength) && SpeechListen.level(of: output[0]) > 0.05,
                    "The converter must follow each actual incoming sample rate and channel count")
            }
        }
        let suite="plaude.call-audio-policy."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.clawdSounds=true;prefs.clawdVoice=true;prefs.clawdSoundVolume=0.6
        let phonemes=ClawdPhonemizer()
        let units:[ClawdSpeechUnit]=await withCheckedContinuation { continuation in phonemes.units("你好，今天过得怎么样？",language:"zh") { continuation.resume(returning:$0) } }
        precondition(units.count>6)
        let audio=ClawdAudio(preferences:prefs,dryRun:true);audio.setShown(true)
        let now=ProcessInfo.processInfo.systemUptime,start=now+2
        for (index,unit) in units.enumerated() { audio.voice(unit,at:start+Double(index)*0.18) }
        precondition(!audio.hasAudibleVoice(at:now),"Future queued speech ducked media before playback")
        precondition(audio.hasAudibleVoice(at:start+0.01),"Reusing the six-node pool lost the first audible buffer")
        precondition(!audio.hasAudibleVoice(at:start+Double(units.count)*0.18+1),"Completed voice buffers kept media ducked")
        audio.stop();audio.setShown(true)
        audio.voice(units[0],at:now)
        prefs.clawdSoundVolume=0
        precondition(!audio.hasAudibleVoice(at:now),"Zero-volume output ducked media")
        prefs.clawdSoundVolume=0.6;audio.stopVoice()
        precondition(!audio.hasAudibleVoice(at:now),"Cancelled voice retained media gain")
        audio.cue(.select)
        precondition(!audio.hasAudibleVoice(at:now),"An interface click was treated as call speech")
        audio.cue(.babble)
        precondition(audio.hasAudibleVoice(at:ProcessInfo.processInfo.systemUptime),"Fallback speech was not tracked")
        audio.setVoiceEnabled(false)
        precondition(!audio.hasAudibleVoice(at:ProcessInfo.processInfo.systemUptime))
        audio.stop()
        print("PASS: VPIO settings, negotiated 44.1/48 kHz PCM conversion, and voice playback gating without microphone or audible output")
    }
}

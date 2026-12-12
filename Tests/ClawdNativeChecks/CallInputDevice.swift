import AppKit
import AVFoundation
import Speech
@testable import Plaude

/// Opt-in real-device regression: metadata/frame counts only. No recordings,
/// persisted text, model connection or microphone permission request.
@main struct CallInputDeviceChecks {
    @MainActor static func main() async throws {
        guard #available(macOS 26.0,*) else { return }
        _ = NSApplication.shared
        guard AVCaptureDevice.authorizationStatus(for:.audio) == .authorized else {
            throw NSError(domain:"CallInputDeviceCheckRequiresExistingMicrophonePermission",code:1)
        }
        if CommandLine.arguments.contains("--graph-only") {
            try await checkAudioGraphRecovery()
            return
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw NSError(domain:"CallInputDeviceCheckRequiresExistingSpeechPermission",code:1)
        }
        let suite="plaude.input-device."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=true;prefs.clawdSoundVolume=0
        let graph=ClawdAudioGraph(),audio=ClawdAudio(preferences:prefs,dryRun:false,graph:graph)
        var runs:[[String:Any]]=[]
        for pass in 0..<3 {
            var ready=false,error:String?,frames=0
            let speech=NativeCallSpeech(graph:graph)
            speech.onStatus = { _ in ready=true }
            speech.onError = { error=$0 }
            speech.onLevel = { _ in frames += 1 }
            // Text callbacks deliberately remain unset.
            audio.setShown(true)
            let began=ProcessInfo.processInfo.systemUptime
            speech.start()
            for _ in 0..<1000 {
                if ready || error != nil { break }
                try await Task.sleep(for:.milliseconds(10))
            }
            guard ready,error == nil else { speech.cancel();graph.finishCall();throw NSError(domain:error ?? "DeviceReadyTimeout",code:2) }
            if pass == 2 {
                // A delayed previous hangup must not stop this new capture.
                graph.finishCall(); await graph.drain()
            }
            let snapshot=await graph.inputSnapshot()!
            precondition(snapshot.running)
            precondition(snapshot.voiceProcessing == CallAudioRoute.current.allowsVoiceProcessing)
            if snapshot.voiceProcessing { precondition(snapshot.inputRate == snapshot.renderRate && snapshot.inputChannels == snapshot.renderChannels,"VPIO client format mismatch") }
            else { precondition(snapshot.renderRate == snapshot.hardwareRenderRate,"Headset playback was forced to the microphone rate") }
            let readyMS=(ProcessInfo.processInfo.systemUptime-began)*1000
            audio.cue(.callConnected)
            try await Task.sleep(for:.milliseconds(250))
            precondition(frames>0,"Live microphone produced no converted frames")
            let ended=ProcessInfo.processInfo.systemUptime
            speech.cancel()
            // First leave output running as microphone mute does. The next
            // iteration must reuse it without reconnecting a live mixer.
            if pass == 0 { audio.stopVoice() }
            else { audio.finish(with:.callEnded) { graph.finishCall() } }
            let cancelMS=(ProcessInfo.processInfo.systemUptime-ended)*1000
            await graph.drain()
            precondition(graph.isRunning == (pass == 0))
            var dictationFrames=0
            if pass > 0 {
                let retired = await graph.inputSnapshot()
                precondition(retired == nil,"Hangup retained the VPIO device graph")
                let dictation = SpeechListen()
                var dictationReady=false,dictationError:String?
                dictation.onStatus = { _ in dictationReady=true }
                dictation.onError = { dictationError=$0 }
                dictation.onLevel = { _ in dictationFrames += 1 }
                dictation.start()
                for _ in 0..<500 {
                    if dictationError != nil || (dictationReady && dictationFrames>4) { break }
                    try await Task.sleep(for:.milliseconds(10))
                }
                dictation.cancel()
                precondition(dictationError == nil && dictationFrames>4,"Call -> dictation lost microphone PCM: \(dictationError ?? "no frames")")
            }
            runs.append(["pass":pass+1,"readyMS":readyMS,"cancelDispatchMS":cancelMS,"frames":frames,"inputRate":snapshot.inputRate,"renderRate":snapshot.renderRate,"inputChannels":snapshot.inputChannels,"renderChannels":snapshot.renderChannels,"echoCancellation":snapshot.voiceProcessing,"retainedForMicrophoneUnmute":pass == 0,"dictationFramesAfterHangup":dictationFrames])
        }
        let result:[String:Any]=["passed":true,"runs":runs,"recordingSaved":false,"recognizedTextSaved":false,"modelRequests":0]
        let data=try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys])
        try data.write(to:URL(fileURLWithPath:"Artifacts/clawd-call-input-device.json"))
        print(String(decoding:data,as:UTF8.self))
    }

    @available(macOS 26.0, *)
    @MainActor private static func checkAudioGraphRecovery() async throws {
        let engine = AVAudioEngine()
        let graph = ClawdAudioGraph(makeEngine: { engine })
        let token = UUID()
        let (frames, input) = AsyncStream<AVAudioFrameCount>.makeStream(bufferingPolicy: .bufferingNewest(1))
        var delivered = 0
        let counter = Task { @MainActor in
            for await count in frames { delivered += Int(count) }
        }
        defer {
            input.finish(); counter.cancel()
            graph.cancelInput(token, stopDevice: true)
        }
        graph.reserveInput(token)
        try await graph.prepareInput(token)
        let speechFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        try await graph.startInput(token, format: speechFormat) { buffer, _ in input.yield(buffer.frameLength) }
        for _ in 0..<300 where delivered == 0 { try await Task.sleep(for: .milliseconds(10)) }
        guard let original = await graph.inputSnapshot(), original.running, delivered > 0 else {
            throw NSError(domain: "CallInputDeviceGraphDidNotDeliverPCM", code: 1)
        }
        // Simulate Core Audio stopping this actual engine without a device
        // identifier change. Only the engine notification requests recovery.
        engine.stop()
        let before = delivered
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        for _ in 0..<400 {
            if engine.isRunning && delivered > before { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard let recovered = await graph.inputSnapshot(), recovered.running, delivered > before else {
            throw NSError(domain: "CallInputDeviceGraphDidNotRecover", code: 2)
        }
        graph.cancelInput(token, stopDevice: true)
        await graph.drain()
        precondition(!graph.isRunning && !engine.isRunning)
        print("PASS: live negotiated microphone PCM (\(original.inputRate) Hz), unchanged-device engine recovery (\(recovered.inputRate) Hz), and cancellation; no recognition or audio saved")
    }
}

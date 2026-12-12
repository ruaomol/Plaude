import AppKit
import AVFAudio
@testable import Plaude

@main struct CallResponsivenessChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let suite="plaude.call-responsive."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=true;prefs.clawdSoundVolume=0
        // A deliberately slow device factory stands in for a slow Core Audio
        // driver. The actual output engine still renders only silent buffers.
        let graph=ClawdAudioGraph {
            precondition(!Thread.isMainThread,"Device initialization blocked AppKit")
            Thread.sleep(forTimeInterval:0.25)
            return AVAudioEngine()
        }
        let audio=ClawdAudio(preferences:prefs,dryRun:false,graph:graph)
        audio.setShown(true)
        let begin=ProcessInfo.processInfo.systemUptime
        audio.cue(.callConnected)
        let connectMS=(ProcessInfo.processInfo.systemUptime-begin)*1000
        precondition(connectMS<100,"Connecting waited for the slow device: \(connectMS)ms")
        var beats=0,maxGap=0.0,last=ProcessInfo.processInfo.systemUptime
        for _ in 0..<60 {
            try await Task.sleep(for:.milliseconds(10))
            let now=ProcessInfo.processInfo.systemUptime;maxGap=max(maxGap,now-last);last=now;beats += 1
        }
        precondition(beats==60 && maxGap<0.15,"Audio setup stalled UI heartbeats: \(maxGap)")
        await graph.drain();precondition(graph.isRunning)
        // Exercise the real dataPlayedBack path at zero mixer volume. There is
        // no input node/tap, permission request, recording or audible playback.
        var played=false
        graph.play(ClawdSoundEffects.samples(.callEnded),index:6,at:ProcessInfo.processInfo.systemUptime,voice:false,volume:0) {
            Task { @MainActor in played=true }
        }
        for _ in 0..<300 { if played { break };try await Task.sleep(for:.milliseconds(10)) }
        precondition(played,"Device playback never released the closing buffer")
        let stop=ProcessInfo.processInfo.systemUptime
        audio.stop();graph.finishCall()
        let hangupMS=(ProcessInfo.processInfo.systemUptime-stop)*1000
        precondition(hangupMS<30,"Hangup waited for hardware teardown: \(hangupMS)ms")
        await graph.drain();precondition(!graph.isRunning)
        // Cancellation before/while preparation must never start the microphone
        // or construct a late graph, even with two immediately adjacent calls.
        let cancelled=ClawdAudioGraph { preconditionFailure("Cancelled capture created a device") }
        let old=UUID(),new=UUID();cancelled.reserveInput(old);cancelled.reserveInput(new)
        cancelled.cancelInput(old,stopDevice:true)
        do { try await cancelled.prepareInput(old);preconditionFailure("Stale input survived replacement") } catch is CancellationError {} 
        cancelled.cancelInput(new,stopDevice:true)
        do { try await cancelled.prepareInput(new);preconditionFailure("Hung-up input prepared late") } catch is CancellationError {}
        await cancelled.drain()
        let result:[String:Any] = ["passed":true,"connectDispatchMS":connectMS,"hangupDispatchMS":hangupMS,"maximumMainActorGapMS":maxGap*1000,"slowDeviceMS":250,"silentDevicePlaybackCallback":played,"microphoneCaptured":false]
        let data=try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys])
        try data.write(to:URL(fileURLWithPath:"Artifacts/clawd-call-responsiveness.json"))
        print(String(decoding:data,as:UTF8.self))
    }
}

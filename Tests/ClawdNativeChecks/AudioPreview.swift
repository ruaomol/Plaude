import AppKit
import PiKit
@testable import Plaude

/// Audition the production preview entry point without a pet window or a model.
/// --output additionally checks the real output engine; it opens no microphone.
@main struct AudioPreviewChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.audio-preview."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let prefs=InterfacePreferences(defaults:defaults)
            let store=AppStore(starting:false,defaults:defaults)
            let director=ClawdPerformanceDirector(store:store,preferences:prefs,dryRun:true)
            prefs.desktopClawdEnabled=false;prefs.clawdMovementSounds=false
            prefs.clawdSounds=true;prefs.clawdVoice=false;prefs.clawdSoundVolume=0.35
            director.preview()
            let effects=director.previewAudio!
            precondition(effects.cueRequests[.happy] == 1 && effects.scheduledUnits == 0,"Effects-only audition produced no original sound effect")
            director.preview()
            let repeated=director.previewAudio!
            precondition(repeated !== effects && effects.cancellations>0 && repeated.cueRequests[.happy] == 1,"Repeat audition overlapped or was rate-limited")
            prefs.clawdVoice=true;director.refreshSoundPreview()
            precondition(director.previewAudio == nil && repeated.cancellations>0,"Changing sound mode did not stop the previous sample")
            director.preview()
            let voiced=director.previewAudio!
            precondition(voiced.cueRequests[.pop] == 1)
            let deadline=ProcessInfo.processInfo.systemUptime+2
            while voiced.scheduledUnits == 0,ProcessInfo.processInfo.systemUptime<deadline { try! await Task.sleep(for:.milliseconds(20)) }
            precondition(voiced.scheduledUnits>0,"Combined audition did not include the original voice bank")
            prefs.clawdSounds=false;director.refreshSoundPreview()
            precondition(director.previewAudio == nil && voiced.cancellations>0)
            director.preview();precondition(director.previewAudio == nil,"Mute unexpectedly auditioned a sample")
            prefs.clawdSounds=true;director.preview();let stale=director.previewAudio!
            director.stop();try! await Task.sleep(for:.milliseconds(120))
            precondition(director.previewAudio == nil && stale.cancellations>0,"A late phonemizer callback revived a stopped preview")
            prefs.clawdVoice=false;director.preview();let finishing=director.previewAudio!
            try! await Task.sleep(for:.milliseconds(1650))
            precondition(director.previewAudio == nil && finishing.cancellations>0,"Finished preview retained its output engine")
            if CommandLine.arguments.contains("--output") {
                let live=ClawdPerformanceDirector(store:store,preferences:prefs,dryRun:false)
                live.preview()
                precondition(live.previewAudio?.engineRunning == true,"Native audio output engine did not start")
                try! await Task.sleep(for:.milliseconds(900));live.stop()
                print("PASS: real native output engine started and played the original effect; no microphone opened")
            }
            director.stop();defaults.removePersistentDomain(forName:suite)
            print("PASS: effects-only and combined sound/voice auditions, hidden-pet independence, repeat/mode/mute cancellation, stale-result guard and automatic cleanup")
            app.terminate(nil)
        };app.run()
    }
}

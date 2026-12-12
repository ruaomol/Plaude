import AppKit
import PiKit
@testable import Plaude

@main struct SoundContinuityChecks {
    @MainActor static func main() {
        let suite="local.plaude.sound-continuity."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!,prefs=InterfacePreferences(defaults:UserDefaults(suiteName:suite)!)
        prefs.clawdSounds=true;prefs.clawdMovementSounds=true;prefs.clawdVoice=true
        defer { defaults.removePersistentDomain(forName:suite) }
        for cue in ClawdSoundCue.allCases {
            let samples=ClawdSoundEffects.samples(cue)
            precondition(!samples.isEmpty && samples.allSatisfy(\.isFinite) && samples.map(abs).max()!>0 && samples.map(abs).max()!<=0.85,"Missing/invalid original recipe: "+cue.rawValue)
        }
        precondition(ClawdSoundEffects.samples(.squeak) != ClawdSoundEffects.samples(.squeak),"Randomized squeaks were frozen in the PCM cache")
        precondition(ClawdSoundEffects.samples(.land,value:0) != ClawdSoundEffects.samples(.land,value:1),"Hard landing lost its original sound")
        let audio=ClawdAudio(preferences:prefs,dryRun:true);audio.setShown(true)
        // Long ambience plus a burst of real interactions used to exhaust the
        // two SFX players and swallow microphone/confirmation feedback.
        let burst:[ClawdSoundCue]=[.snore,.yawn,.purr,.grab,.listenStart,.select,.pop,.tick,.land,.jump]
        for cue in burst { audio.cue(cue) }
        for cue in burst { precondition(audio.scheduledCues[cue]==1,"Interaction swallowed by another sound: "+cue.rawValue) }
        audio.stop()
        audio.setVoiceEnabled(false);audio.cue(.listenEnd)
        precondition(audio.scheduledCues[.listenEnd]==1,"Typing muted microphone/UI feedback")
        audio.cue(.babble);precondition(audio.scheduledCues[.babble]==nil,"Typing did not silence speech")
        prefs.clawdMovementSounds=false;audio.cue(.step);precondition(audio.scheduledCues[.step]==nil)
        audio.setShown(false);audio.cue(.happy);precondition(audio.scheduledCues[.happy]==nil,"Hidden pet emitted sound")
        audio.setShown(true);prefs.clawdSounds=false;audio.cue(.sad);precondition(audio.scheduledCues[.sad]==nil,"Master mute ignored")
        var pose=ClawdPoseSoundClock();pose.begin("clawd-react-double-jump.svg",at:10)
        precondition(pose.advance(10).isEmpty && pose.advance(10.1).map(\.cue)==[.jump])
        pose.begin("clawd-wake.svg",at:10.2)
        precondition(pose.advance(10.4).map(\.cue)==[.chirps] && pose.advance(11.2).map(\.cue)==[.shake],"Stale landing leaked into wake sequence")
        pose.begin("clawd-sleeping.svg",at:20)
        precondition(pose.advance(20).map(\.cue)==[.snore] && pose.advance(21).isEmpty && pose.advance(23.3).map(\.cue)==[.snore])
        pose.clear();precondition(pose.advance(40).isEmpty,"Hidden/changed pose retained queued sound")
        if CommandLine.arguments.contains("--output") {
            prefs.clawdSounds=true;prefs.clawdMovementSounds=true;prefs.clawdSoundVolume=0.12
            let live=ClawdAudio(preferences:prefs,dryRun:false);live.setShown(true)
            live.cue(.purr);live.cue(.listenStart);live.cue(.land);live.cue(.pop)
            for _ in 0..<300 { if live.engineRunning { break };Thread.sleep(forTimeInterval:0.01) }
            precondition(live.engineRunning && live.scheduledCues.values.reduce(0,+)==4)
            Thread.sleep(forTimeInterval:1);live.stop()
        }
        print("PASS: 34 original recipes + aliases, unfrozen randomized effects, hard/soft landing, simultaneous ambience/touch/UI/motion, typing/hidden/mute policy, pose timing and stale-event cancellation")
    }
}

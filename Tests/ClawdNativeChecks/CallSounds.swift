import AppKit
import PiKit
@testable import Plaude

@MainActor private final class SoundMicrophone:DictationSession {
    var onPartial:((String)->Void)?,onError:((String)->Void)?,onStatus:((String)->Void)?
    var onLevel:((Float)->Void)?,onUtterance:((String)->Void)?,onSpeechStart:(()->Void)?,onEndpoint:(()->Void)?
    var started=false,cancelled=false
    func configureForCall() {}
    func start() { started=true;cancelled=false }
    func finish() async->String { "" }
    func cancel() { started=false;cancelled=true }
}

@main struct CallSoundChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let suite="local.plaude.call-sounds."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
                defer { defaults.removePersistentDomain(forName:suite) }
                let prefs=InterfacePreferences(defaults:defaults)
                prefs.clawdSounds=true;prefs.clawdSoundVolume=0.35;prefs.clawdCallTopics=false
                @MainActor func wait(_ name:String,_ condition:()->Bool) async throws {
                    for _ in 0..<300 { if condition() { return };try await Task.sleep(for:.milliseconds(10)) }
                    throw RPCError("Timed out: "+name)
                }
                let up=ClawdSoundEffects.samples(.callConnected),down=ClawdSoundEffects.samples(.callEnded)
                precondition(up == ClawdSoundEffects.samples(.listenStart) && down == ClawdSoundEffects.samples(.listenEnd))
                precondition(up != down && up.allSatisfy(\.isFinite) && down.allSatisfy(\.isFinite))
                precondition((0.24...0.28).contains(Double(up.count)/22050) && (0.24...0.28).contains(Double(down.count)/22050))
                // Confirm that shutdown waits for the final PCM buffer, including
                // when a long ambience was queued and the window is already gone.
                var audio:ClawdAudio?=ClawdAudio(preferences:prefs,dryRun:true)
                audio!.setShown(true);audio!.cue(.purr)
                var completed=false
                audio!.finish(with:.callEnded) { completed=true }
                precondition(audio!.finishing && !completed && audio!.scheduledCues[.callEnded] == 1)
                audio!.cue(.select);precondition(audio!.scheduledCues[.select] == nil)
                audio=nil
                try await Task.sleep(for:.milliseconds(100));precondition(!completed,"Hangup output was cut off before playback")
                try await wait("retained closing output",{completed})
                let redial=ClawdAudio(preferences:prefs,dryRun:true)
                redial.setShown(true);var staleCompletion=false
                redial.finish(with:.callEnded) { staleCompletion=true }
                redial.setShown(true);redial.cue(.callConnected)
                try await Task.sleep(for:.milliseconds(350))
                precondition(!staleCompletion && !redial.finishing && redial.scheduledCues[.callConnected] == 1,"Old hangup stopped a redial")
                prefs.clawdSoundVolume=0
                var silentCompletion=false;redial.finish(with:.callEnded) { silentCompletion=true }
                precondition(silentCompletion && !redial.finishing && redial.scheduledCues[.callEnded] == 1,"Zero volume unnecessarily held output open")
                prefs.clawdSoundVolume=0.35
                var serial=0
                let transport=ClawdSessionTransport(request:{method,params,_ in
                    if method == "session/new" { serial += 1;return .object(["sessionId":.string("sound-call-\(serial)")]) }
                    if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) }
                    return .object(["stopReason":.string("end_turn")])
                },notify:{_,_ in},bridge:{method,_,_ in method == "call_tasks" ? .array([]):.object(["ok":.bool(true),"playing":.bool(false)]) })
                let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
                defer { try? FileManager.default.removeItem(at:index) }
                let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
                store.isConnected=true
                let mic=SoundMicrophone(),output=ClawdAudio(preferences:prefs,dryRun:true)
                let voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
                let call=ClawdCallController(store:store,preferences:prefs,voice:voice,soundOutput:output)
                call.start();try await wait("dialing",{mic.started})
                precondition(call.phase == .dialing && output.scheduledCues[.callConnected] == nil,"Dialing was announced as connected")
                mic.onStatus?("正在听写…");mic.onStatus?("正在听写…")
                try await wait("connected tone",{output.scheduledCues[.callConnected] == 1})
                call.toggleSpeaker();call.end();call.end();call.stop()
                precondition(call.phase == .ended && !voice.active && mic.cancelled && output.finishing)
                precondition(output.scheduledCues[.callEnded] == 1,"Repeated close duplicated or speaker mute swallowed hangup")
                try await wait("manual hangup tail",{!output.finishing})
                call.start();try await wait("redial microphone",{mic.started})
                mic.onStatus?("正在听写…");try await wait("redial connected",{output.scheduledCues[.callConnected] == 2})
                call.end(byAssistant:true)
                precondition(call.endedByAssistant && !voice.active && output.scheduledCues[.callEnded] == 2)
                call.start();try await wait("immediate redial",{mic.started})
                mic.onStatus?("正在听写…");try await wait("third connected",{output.scheduledCues[.callConnected] == 3})
                try await Task.sleep(for:.milliseconds(350))
                precondition(call.active && !output.finishing,"AI hangup tail stopped the next call")
                call.end(error:"连接中断");try await wait("error hangup tail",{!output.finishing})
                precondition(output.scheduledCues[.callEnded] == 3)
                call.start();try await wait("failed dial starts",{mic.started})
                mic.onError?("无法接通");try await wait("failed dial ends",{call.phase == .ended})
                precondition(output.scheduledCues[.callConnected] == 3 && output.scheduledCues[.callEnded] == 3 && !output.finishing)
                prefs.clawdSounds=false
                call.start();try await wait("muted dial",{mic.started});mic.onStatus?("正在听写…")
                try await wait("muted connected",{call.phase == .connected});call.end()
                precondition(output.scheduledCues[.callConnected] == 3 && output.scheduledCues[.callEnded] == 3 && !output.finishing,"Master mute ignored")
                call.stop()
                print("PASS: distinct original rising/falling PCM; closing buffer survives window/audio-owner release; microphone stops immediately; exactly one cue on actual connect and manual/AI/error hangup; repeat close, quick redial, failed dial, speaker/master/zero-volume policy; silent playback clock, no microphone capture")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
}

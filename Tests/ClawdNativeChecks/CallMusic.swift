import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@MainActor private final class MusicMic:DictationSession {
    var onPartial:((String)->Void)?,onError:((String)->Void)?,onStatus:((String)->Void)?
    var onLevel:((Float)->Void)?,onUtterance:((String)->Void)?,onSpeechStart:(()->Void)?,onEndpoint:(()->Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async->String { "" }
    func cancel() {}
}

@main struct CallMusicChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do {
                let suite="plaude.call-music-check."+UUID().uuidString
                let folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let defaults=UserDefaults(suiteName:suite)!
                defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder) }
                let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=false;prefs.motion="system"
                var pending:CheckedContinuation<JSON,Error>?
                var track="第一首",paused=false,playing=true,volume=42.0,actions:[String]=[],ducks:[Bool]=[]
                var delayVolume=false,delayedVolume:CheckedContinuation<JSON,Error>?,stopAttempts=0
                @MainActor func state()->JSON { .object(["ok":.bool(true),"track":.object(["id":.string(track),"name":.string(track),"artist":.string("原播放器")]),"playing":.bool(playing),"paused":.bool(paused),"volume":.number(volume)]) }
                let transport=ClawdSessionTransport(request:{ method,params,_ in
                    if method == "session/new" { return .object(["sessionId":.string("music-voice")]) }
                    if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) }
                    if method == "session/load" { return .null }
                    return try await withCheckedThrowingContinuation { pending=$0 }
                },notify:{ _,_ in pending?.resume(returning:.object(["stopReason":.string("cancelled")]));pending=nil },bridge:{ method,_,fields in
                    if method == "call_music" {
                        let action=fields["action"]!.string
                        if action == "duck" { ducks.append(fields["ducked"] == .bool(true));return .object(["ok":.bool(true)]) }
                        if action != "status" { actions.append(action) }
                        if action == "next" { track="第二首" }
                        if action == "toggle" { paused.toggle() }
                        if action == "volume",case .number(let next)=fields["volume"] {
                            volume=next
                            if delayVolume { return try await withCheckedThrowingContinuation { delayedVolume=$0 } }
                        }
                        if action == "stop" {
                            stopAttempts += 1
                            if stopAttempts == 1 { throw RPCError("Transient stop transport error") }
                            playing=false
                        }
                        return state()
                    }
                    if method == "call_tasks" { return .array([]) }
                    return .null
                })
                let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index"),companionTransport:transport)
                store.isConnected=true;store.sessionID="main";store.mode = .code;store.draft="主窗口草稿"
                let mic=MusicMic(),call=ClawdCallController(store:store,preferences:prefs,voice:VoiceInput(requestMicrophone:{true},makeSession:{mic}))
                let window=ClawdCallWindow(controller:call);call.start();window.show()
                @MainActor func wait(_ name:String,_ condition:()->Bool) async throws {
                    for _ in 0..<300 { if condition() { return };try await Task.sleep(for:.milliseconds(20)) }
                    throw RPCError("Timed out: "+name+" phase=\(call.phase) error=\(String(describing:call.error)) failure=\(String(describing:call.replyFailure))")
                }
                @MainActor func nodes(_ object:Any)->[NSObject] {
                    guard let node=object as? NSObject else { return [] }
                    let children=(node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren"):node.accessibilityAttributeValue(.children)) as? [Any]
                    return [node]+(children ?? []).flatMap(nodes)
                }
                @MainActor func node(_ id:String)->NSObject? { nodes(window.window!).first { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == id } }
                @MainActor func hasMusic(_ view:NSView)->Bool {
                    if let surface=view as? ClawdSVGSurface,surface.loaded.contains("/clawd-music-") { return true }
                    return view.subviews.contains(where:hasMusic)
                }
                @MainActor func musicPortrait()->Bool { hasMusic(window.window!.contentView!) }
                @MainActor func press(_ id:String) { precondition((node(id) as AnyObject?)?.accessibilityPerformPress?() == true,"Missing or inactive button: "+id) }
                @MainActor func capture(_ name:String) async throws {
                    try await Task.sleep(for:.milliseconds(350))
                    let view=window.window!.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                    let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    let output=URL(fileURLWithPath:"Artifacts/clawd-call-music")
                    try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
                    try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
                }
                try await wait("greeting",{pending != nil})
                store.client.onUpdate?("music-voice",.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string("一起听一会儿。")])]))
                pending!.resume(returning:.object(["stopReason":.string("end_turn")]));pending=nil
                try await wait("connected",{!call.replying && call.phase == .connected && call.music.hasTrack && node("clawd.call.menu") != nil})
                try await capture("call-with-music-playing")
                precondition(!musicPortrait(),"Music portrait replaced the conversation's telephone portrait")
                press("clawd.call.menu")
                try await wait("music shortcut", {node("clawd.call.music") != nil})
                press("clawd.call.music")
                try await wait("music shelf",{node("clawd.music.toggle") != nil})
                try await wait("music-only portrait",{musicPortrait()})
                precondition(call.music.animation(at:Date.now.addingTimeInterval(3)) == .listening)
                precondition(node("clawd.call.hangup") != nil && node("clawd.call.tasks") != nil,"Music lost the call dock")
                try await capture("player-playing")
                press("clawd.music.toggle")
                try await wait("pause",{call.music.paused && !call.music.busy})
                precondition(call.music.animation(at:.now) == .paused)
                try await capture("player-paused")
                press("clawd.music.toggle")
                try await wait("resume pose",{!call.music.paused && !call.music.busy})
                precondition(call.music.animation(at:.now) == .starting)
                try await capture("player-starting")
                press("clawd.music.next")
                try await wait("next",{call.music.title == "第二首" && !call.music.busy})
                precondition(call.music.animation(at:.now) == .switching)
                try await capture("player-switching")
                call.music.perform("volume",volume:23)
                try await wait("volume",{call.music.volume == 23 && !call.music.busy})
                precondition(call.music.animation(at:.now) == .volume)
                try await capture("player-volume")
                let slider=node("clawd.music.volume")!
                precondition((slider as AnyObject).accessibilityPerformIncrement?() == true)
                try await wait("keyboard/AX volume",{call.music.volume>23 && !call.music.busy})
                for size in [NSSize(width:320,height:360),NSSize(width:520,height:500)] {
                    window.window!.setContentSize(size);try await capture("player-\(Int(size.width))x\(Int(size.height))")
                    precondition(node("clawd.call.hangup") != nil && node("clawd.call.tasks") != nil,"Resizing hid the call dock")
                    for id in ["clawd.music.volume","clawd.music.toggle","clawd.music.next"] {
                        let rect=(node(id)!.value(forKey:"accessibilityFrame") as! NSValue).rectValue
                        precondition(window.window!.frame.contains(rect),"Music control left the resized window: \(id) \(rect)")
                    }
                }
                press("clawd.call.conversation")
                try await wait("return to call",{node("clawd.music.toggle") == nil && node("clawd.call.hangup") != nil})
                try await wait("phone portrait restored",{!musicPortrait()})
                precondition(node("clawd.call.hangup") != nil,"Returning did not restore the call controls")
                precondition(call.active && store.sessionID == "main" && store.draft == "主窗口草稿")
                press("clawd.call.tasks");try await wait("task shelf",{node("clawd.music.toggle") == nil})
                press("clawd.call.menu")
                try await wait("music shortcut from tasks", {node("clawd.call.music") != nil})
                press("clawd.call.music");try await wait("tasks replaced by music",{node("clawd.music.toggle") != nil})
                mic.onSpeechStart?();mic.onLevel?(0.04);try await wait("audible input ducks music",{ducks.last == true})
                mic.onLevel?(0);try await wait("quiet input restores music while still receiving",{ducks.last == false})
                mic.onLevel?(0.04);try await wait("input resumes temporary gain",{ducks.last == true})
                mic.onEndpoint?();try await wait("transcribing restores music",{ducks.last == false})
                mic.onUtterance?("能听见吗")
                try await wait("thinking keeps media volume",{pending != nil && ducks.last == false})
                call.typingInput=true
                try await Task.sleep(for:.milliseconds(150));precondition(ducks.last == false)
                delayVolume=true;call.music.perform("volume",volume:31)
                try await wait("in-flight native action",{delayedVolume != nil})
                let oldReply=state()
                let share=store.callScreenShare,screenToken=store.callScreenShare.generation
                precondition(share.callActive)
                let screen=ClawdScreenFrames.Frame(generation:screenToken,block:.object(["type":.string("image")]),capturedAt:Date.now.timeIntervalSince1970,bytes:1,digest:"owned-test-screen")
                share.frames.put(screen,at:ProcessInfo.processInfo.systemUptime)
                call.end();try await wait("hangup stops music even while busy, with retry",{stopAttempts==2 && !call.music.busy && !call.music.playing && !call.music.callActive})
                precondition(!share.callActive && !share.sharing && !share.choosing && share.source == nil && share.generation != screenToken)
                precondition(share.frames.latest(screenToken) == nil,"Hangup kept a screen frame")
                share.frames.put(screen,at:ProcessInfo.processInfo.systemUptime)
                precondition(share.frames.latest(share.generation) == nil,"Late capture resurrected after hangup")
                share.beginCall();call.end()
                precondition(!share.callActive,"An already-ended call left a sharing lease open")
                delayedVolume!.resume(returning:oldReply);delayedVolume=nil
                try await Task.sleep(for:.milliseconds(100))
                precondition(!call.music.playing && ducks.last == false,"Late action resurrected playback after hangup")
                precondition(actions.prefix(4).elementsEqual(["toggle","toggle","next","volume"]))
                window.close();call.stop();store.isConnected=false
                print("PASS: native call/music controls and poses; hangup stops music and screen lease, clears pixels, rejects late playback/capture and cleans already-ended calls; main draft isolation")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
}

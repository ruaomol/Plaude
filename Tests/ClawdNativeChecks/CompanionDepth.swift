import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct CompanionDepthChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run();app.terminate(nil) } catch { fputs("FAIL: \(error)\n",stderr);exit(1) } };app.run()
    }
    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/orb-depth-integration")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite="plaude.companion-depth."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        var config:[String:JSON] = ["revision":.number(0),"workspace":.string(folder.path),"defaultWorkspace":.string(folder.path),"foregroundModel":.string(""),"callModel":.string(""),"backgroundModel":.string(""),"foregroundEffort":.string("none"),"backgroundEffort":.string(""),"access":.string("full"),"screenContext":.bool(true),"observationFrame":.bool(true),"retentionDays":.number(0)]
        var prompts:[[String:JSON]]=[],begins:[[String:JSON]]=[],efforts:[[String:JSON]]=[]
        var store:AppStore!
        let transport=ClawdSessionTransport(request:{ method,params,_ in
            if method == "session/new" { return .object(["sessionId":.string("depth-conversation")]) }
            if method == "_plaude/companion" {
                efforts.append(params)
                let voice = params["medium"]?.string == "voice"
                return .object(["effort": .string(voice ? "none" : "high"), "modelId": config[voice ? "callModel" : "foregroundModel"] ?? .null])
            }
            if method == "session/prompt" {
                prompts.append(params)
                store.client.onUpdate?("depth-conversation",.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string("[EMO happy]接好了。")])]))
                return .object(["stopReason":.string("end_turn"),"usage":.object(["inputTokens":.number(50),"outputTokens":.number(4)])])
            }
            if method == "session/load" { return .object([:]) }
            return .object([:])
        },notify:{_,_ in},bridge:{ method,_,fields in
            if method == "begin" { begins.append(fields);return .object([:]) }
            if method == "companion" {
                switch fields["action"]?.string {
                case "get":return .object(config)
                case "history":return .object(["hiddenIDs":.array([]),"bundles":.array([])])
                case "save":
                    guard fields["revision"]?.integer == config["revision"]?.integer,case .object(let patch)=fields["patch"] else { throw RPCError("Stale preference revision") }
                    config.merge(patch,uniquingKeysWith:{$1});config["revision"] = .number(Double((config["revision"]?.integer ?? 0)+1));return .object(config)
                default:return .object([:])
                }
            }
            return method == "call_tasks" ? .array([]):.null
        })
        store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent(suite+".json"),companionTransport:transport)
        defer { try? FileManager.default.removeItem(at:folder.appendingPathComponent(suite+".json")) }
        store.isConnected=true;store.draft="主窗口草稿";store.models=[.init(id:"fixture-fast",name:"Fast",description:""),.init(id:"fixture-call",name:"Call",description:""),.init(id:"fixture-work",name:"Work",description:"")]
        await store.refreshCompanionConfiguration()
        await store.saveCompanionConfiguration(["callModel":.string("fixture-call"),"backgroundModel":.string("fixture-work"),"foregroundEffort":.string("high")])
        try await store.selectCompanionTextModel("fixture-fast", session: nil)
        await store.refreshCompanionConfiguration()
        precondition(store.companionConfiguration["foregroundModel"].string == "fixture-fast")
        precondition(store.companionConfiguration["callModel"].string == "fixture-call")
        precondition(store.companionConfiguration["backgroundModel"].string == "fixture-work" && store.companionSettingsError == nil)
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=false;prefs.clawdVoice=false;prefs.clawdCallTopics=false;prefs.companionWakeEnabled=false
        let mic=DepthMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let call=ClawdCallController(store:store,preferences:prefs,voice:voice)
        let window=ClawdCallWindow(controller:call,frameAutosaveName:suite,observeGlobalClicks:{_ in nil})
        defer { window.close();call.stop() }
        let imageURL=folder.appendingPathComponent("synthetic-context.png")
        try Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG0sAAAAASUVORK5CYII=")!.write(to:imageURL)
        let metadata=JSON.object(["pid":.number(17),"windowID":.number(42),"width":.number(1),"height":.number(1),"scale":.number(1),"capturedAt":.number(Date.now.timeIntervalSince1970)])
        var captures=0
        call.captureContext={captures+=1;return .init(file:try ClawdAttachmentReader.read(imageURL),metadata:metadata)}
        @MainActor func wait(_ message:String,_ condition:()->Bool) async throws {
            for _ in 0..<700 { if condition(){return};try await Task.sleep(for:.milliseconds(10)) };throw RPCError("Timed out: "+message)
        }
        call.startText();try await wait("text ready"){call.phase == .connected}
        call.typed="看看当前窗口";call.submitCompanionInput()
        try await wait("one-frame first turn"){prompts.count == 1 && call.session != nil && !call.busy}
        precondition(captures == 1 && mic.starts == 0)
        precondition(prompts[0]["prompt"]!.array.filter{$0["type"].string == "image"}.count == 1)
        precondition(begins.first?["companionObservation"] == metadata && begins.first?["companionControlToken"]?.string == store.companionControlToken)
        precondition(efforts.first?["medium"]?.string == "text" && store.draft == "主窗口草稿")
        let session=call.session,lifetime=call.lifetime
        call.captureContext={throw RPCError("Synthetic capture denied")}
        store.companionInput.selection="保留这段引用";call.typed="保留这份草稿";call.submitCompanionInput()
        try await wait("capture failure retained input"){call.typed == "保留这份草稿" && !call.busy}
        precondition(call.active && call.session == session && call.lifetime == lifetime && prompts.count == 1)
        precondition(store.companionInput.selection == "保留这段引用" && !call.typed.contains("<reference"),"A failed capture lost its quote or leaked the internal prompt")
        var dismissed=false;call.onDismissVoice={dismissed=true}
        call.enableVoice();try await wait("voice ready"){mic.starts>0}
        mic.onUtterance?("退下吧")
        precondition(dismissed && call.medium == .text && call.session == session && call.lifetime == lifetime)
        precondition(prompts.count == 1,"A local dismissal was sent to the model")
        precondition(ClawdVoiceCommands.matches("小西",phrases:"小 C，小西"))
        precondition(ClawdVoiceCommands.matches("推下吧",phrases:"退下吧"))
        precondition(!ClawdVoiceCommands.matches("别说退下吧",phrases:"退下吧"))
        let presentation=ClawdCompanionPresentation();presentation.show(pin:true);presentation.retained=true
        try await Task.sleep(for:.milliseconds(40));presentation.advanceIdle(seconds:0.02);precondition(presentation.pinned)
        presentation.retained=false;presentation.advanceIdle(seconds:0.02);precondition(!presentation.pinned)
        let owner=NSPanel(contentRect:CGRect(x:420,y:210,width:120,height:120),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        let actor=ClawdDesktopHitView(frame:CGRect(x:0,y:0,width:120,height:120));owner.contentView=actor
        actor.artwork.display("clawd-idle-follow.svg",reduced:false)
        owner.isOpaque=false;owner.backgroundColor = .clear;owner.orderFrontRegardless()
        defer { actor.artwork.stop();owner.orderOut(nil) }
        window.anchorCompanion(to:CGRect(x:440,y:220,width:40,height:31),owner:owner,bodyWidth:40)
        window.showCompanion();window.companion.show(pin:true)
        let settings=NSWindow(contentRect:CGRect(x:580,y:180,width:960,height:700),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        settings.isReleasedWhenClosed=false;settings.contentView=NSHostingView(rootView:SettingsView().environmentObject(store).environmentObject(prefs))
        store.openSettings("clawd");settings.orderFrontRegardless()
        defer { settings.close() }
        for theme in ["light","dark"] {
            owner.appearance=NSAppearance(named:theme == "dark" ? .darkAqua:.aqua);window.window?.appearance=owner.appearance;settings.appearance=owner.appearance
            try await Task.sleep(for:.milliseconds(800))
            guard let view=settings.contentView,let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw RPCError("Settings bitmap missing") }
            view.cacheDisplay(in:view.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(theme+"-settings.png"))
            precondition(window.window!.frame.width<=236,"Configuration expanded the pet bubble")
        }
        let token=UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
        let channel=ClawdDesktopObservation.channelPath(token:token),ack=channel.deletingPathExtension().appendingPathExtension("ack")
        try FileManager.default.createDirectory(at:channel.deletingLastPathComponent(),withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:channel.deletingLastPathComponent()) }
        var revision=9
        let observer=ClawdDesktopObservation(token:token);observer.windows={ [owner] };observer.showFrame={false};observer.accepts={$0["inputRevision"].integer == revision}
        var event:[String:JSON] = ["token":.string(token),"nonce":.string("live"),"lifetime":.string(lifetime),"active":.bool(true),"inputRevision":.number(9),"at":.number(Date.now.timeIntervalSince1970),"target":.object([:])]
        try JSONEncoder().encode(JSON.object(event)).write(to:channel,options:.atomic)
        try await wait("native cloak acknowledgement"){FileManager.default.fileExists(atPath:ack.path)}
        precondition(owner.ignoresMouseEvents && owner.sharingType == .none && owner.isVisible)
        event["active"] = .bool(false);try JSONEncoder().encode(JSON.object(event)).write(to:channel,options:.atomic)
        try await wait("cloak restored"){!owner.ignoresMouseEvents}
        event["active"] = .bool(true);event["nonce"] = .string("next")
        try JSONEncoder().encode(JSON.object(event)).write(to:channel,options:.atomic)
        try await wait("next native cloak"){owner.ignoresMouseEvents}
        revision=10
        try await wait("cloak watchdog restored after revision changed"){!owner.ignoresMouseEvents}
        event["active"] = .bool(true);event["inputRevision"] = .number(8);event["nonce"] = .string("stale")
        try JSONEncoder().encode(JSON.object(event)).write(to:channel,options:.atomic)
        try await Task.sleep(for:.milliseconds(100));precondition(!owner.ignoresMouseEvents)
        observer.restore()
        try JSONSerialization.data(withJSONObject:["passed":true,"automaticFrames":captures,"sameSessionAndLifetime":true,"localSpeechCommands":true,"nativeCloakRestored":true,"staleRevisionRejected":true,"microphoneHardware":false],options:[.prettyPrinted]).write(to:folder.appendingPathComponent("native-results.json"))
        print("PASS: companion settings, first-frame identity, local voice commands, idle retention and native overlay handshake")
    }
}

@MainActor private final class DepthMicrophone: DictationSession {
    var onPartial:((String)->Void)?,onError:((String)->Void)?,onStatus:((String)->Void)?,onLevel:((Float)->Void)?,onUtterance:((String)->Void)?,onSpeechStart:(()->Void)?,onEndpoint:(()->Void)?
    var starts=0
    func start(){starts+=1};func cancel(){};func finish() async -> String { "" }
}

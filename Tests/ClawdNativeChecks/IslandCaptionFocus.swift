import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@MainActor private final class FocusMicrophone:DictationSession {
    var onPartial:((String)->Void)?,onError:((String)->Void)?,onStatus:((String)->Void)?
    var onLevel:((Float)->Void)?,onUtterance:((String)->Void)?,onSpeechStart:(()->Void)?,onEndpoint:(()->Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async->String { "" }
    func cancel() {}
}

/// Diagnostic only: sampled window identities are restricted to this fixture.
@main struct IslandCaptionFocusChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        NSApp.activate(ignoringOtherApps:true)
        let suite="plaude.caption-focus."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=false;prefs.clawdCallTopics=false;prefs.motion="system"
        var pending:CheckedContinuation<JSON,Error>?
        let transport=ClawdSessionTransport(request:{method,_,_ in
            if method == "session/new" { return .object(["sessionId":.string(suite)]) }
            if method == "_plaude/companion" { return .null }
            guard method == "session/prompt" else { throw RPCError("Unexpected "+method) }
            return try await withCheckedThrowingContinuation { pending=$0 }
        },notify:{_,_ in pending?.resume(returning:.object(["stopReason":.string("cancelled")]));pending=nil },bridge:{_,_,_ in .null })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="work"
        let mic=FocusMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let call=ClawdCallController(store:store,preferences:prefs,voice:voice),presentation=ClawdCallIslandPresentation()
        let shell=ClawdCallWindow(controller:call,presentation:presentation,frameAutosaveName:suite,observeGlobalClicks:{_ in nil})
        defer { shell.close() }
        func pause(_ ms:Int=20) async throws { try await Task.sleep(for:.milliseconds(ms)) }
        func wait(_ label:String,_ condition:()->Bool) async throws {
            for _ in 0..<500 { if condition() { return };try await pause() }
            throw RPCError("Timeout: "+label)
        }
        call.start();shell.show();try await wait("greeting",{pending != nil})
        store.client.onUpdate?(suite,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string("我在。")])]))
        pending?.resume(returning:.object(["stopReason":.string("end_turn")]));pending=nil
        try await wait("idle",{voice.active && !call.replying && presentation.caption == nil})
        presentation.showIsland();try await pause(850)
        let editor=NSWindow(contentRect:CGRect(x:120,y:100,width:200,height:100),styleMask:[.titled],backing:.buffered,defer:false)
        editor.identifier=NSUserInterfaceItemIdentifier("OwnedCaptionFocusEditor");editor.title="Owned caption focus fixture"
        editor.isReleasedWhenClosed=false;editor.contentView=NSHostingView(rootView:Text("Owned focus fixture"))
        editor.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        defer { editor.orderOut(nil) }
        var samples=[[String:Any]]()
        func record(_ stage:String) {
            let owned=[editor]+(shell.window.map{[$0]+($0.childWindows ?? [])} ?? [])
            let key=NSApp.keyWindow
            let keyID=key.flatMap { window in owned.contains(where:{$0 === window}) ? (window.identifier?.rawValue ?? "owned-unidentified"):nil } ?? (key == nil ? "none":"not-owned")
            let keyTitle=key.flatMap { window in owned.contains(where:{$0 === window}) ? window.title:nil } ?? ""
            samples.append(["stage":stage,"appActive":NSApp.isActive,"keyID":keyID,"keyTitle":keyTitle,
                "editorCanBecomeKey":editor.canBecomeKey,"editorVisible":editor.isVisible,"editorOccluded":!editor.occlusionState.contains(.visible),
                "editorKey":editor.isKeyWindow,"shellKey":shell.window?.isKeyWindow ?? false,
                "captionKey":shell.window?.childWindows?.first{$0.identifier?.rawValue == "PlaudeClawdSideFlyout"}?.isKeyWindow ?? false,
                "captionPassive":shell.window?.childWindows?.first{$0.identifier?.rawValue == "PlaudeClawdSideFlyout"}?.ignoresMouseEvents ?? false])
        }
        for i in 0..<60 { record("editor-\(i)");try await pause() }
        mic.onSpeechStart?();mic.onLevel?(0.04)
        for i in 0..<60 { record("caption-\(i)");try await pause() }
        let output=URL(fileURLWithPath:"Artifacts/point-taken-integration-20261118/caption-focus-diagnostic.json")
        try JSONSerialization.data(withJSONObject:["diagnosticOnly":true,"samples":samples],options:[.prettyPrinted,.sortedKeys]).write(to:output)
        print("DIAGNOSTIC: \(samples.count) owned-window focus samples written; no user window names/audio/display read")
    }
}

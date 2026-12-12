import AppKit
import ScreenCaptureKit
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class DockIdentityMicrophone:DictationSession {
    var onPartial:((String)->Void)?;var onError:((String)->Void)?;var onStatus:((String)->Void)?;var onLevel:((Float)->Void)?
    var onUtterance:((String)->Void)?;var onSpeechStart:(()->Void)?;var onEndpoint:(()->Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}

/// The selection callback, real owned-window SCStream and call window all use
/// production code; no user app, model, system picker or microphone is used.
@main struct ScreenShareDockIdentityChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:"Artifacts/shared-screen-rootcause-20261118")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite="plaude.share-dock."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.desktopClawdEnabled=false;prefs.clawdCallTopics=false;prefs.clawdSounds=false;prefs.motion="reduced"
        var serial=0,pending:[String:CheckedContinuation<JSON,Error>]=[:]
        let transport=ClawdSessionTransport(request:{method,params,_ in
            if method == "session/new" { serial+=1;return .object(["sessionId":.string("dock-identity-\(serial)")]) }
            if method == "_plaude/companion" { return .null }
            guard method == "session/prompt" else { throw RPCError("Unexpected method "+method) }
            return try await withCheckedThrowingContinuation { pending[params["sessionId"]!.string]=$0 }
        },notify:{_,params in
            pending.removeValue(forKey:params["sessionId"]!.string)?.resume(returning:.object(["stopReason":.string("cancelled")]))
        },bridge:{_,_,_ in .null })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="main-work";store.mode = .code;store.isRunning=true;store.draft="保留工作草稿"
        let mic=DockIdentityMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let desktop=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,callVoice:voice,pointerLocation:{.zero})
        let call=desktop.callController,presentation=ClawdCallIslandPresentation(),share=store.callScreenShare
        let surface=ClawdCallWindow(controller:call,presentation:presentation,frameAutosaveName:suite,observeGlobalClicks:{_ in nil})
        let first=NSWindow(contentRect:NSRect(x:120,y:140,width:620,height:350),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        first.title="Owned shared window";first.isReleasedWhenClosed=false;first.contentView=NSTextField(labelWithString:"Owned source — 617239");first.orderFront(nil)
        let second=NSWindow(contentRect:NSRect(x:300,y:180,width:620,height:350),styleMask:[.titled],backing:.buffered,defer:false)
        second.title="Different owned window";second.isReleasedWhenClosed=false;second.contentView=NSTextField(labelWithString:"Different source — 902147");second.orderFront(nil)
        defer { surface.close();desktop.stop();first.orderOut(nil);second.orderOut(nil) }
        @MainActor func wait(_ name:String,_ condition:()->Bool) async throws {
            for _ in 0..<500 { if condition() { return };try await Task.sleep(for:.milliseconds(20)) }
            throw RPCError("Timeout: "+name)
        }
        @MainActor func filter(_ window:NSWindow) async throws -> SCContentFilter {
            guard #available(macOS 14.4,*) else { throw RPCError("Current-process capture requires macOS 14.4") }
            let content=try await SCShareableContent.currentProcess
            guard let owned=content.windows.first(where:{$0.windowID == UInt32(window.windowNumber)}) else { throw RPCError("Owned window missing") }
            return SCContentFilter(desktopIndependentWindow:owned)
        }
        @MainActor func select(_ window:NSWindow) async throws {
            share.choose();share.contentSharingPicker(.shared,didUpdateWith:try await filter(window),for:share.stream)
            try await wait("stream for selected owned window",{share.phase == .sharing && share.source?.windowID == window.windowNumber && share.observation != nil})
            surface.synchronizePresentation()
        }
        @MainActor func artwork(_ viewport:String) -> ClawdSVGSurface? {
            func find(_ view:NSView) -> ClawdSVGSurface? {
                if let svg=view as? ClawdSVGSurface,svg.loaded.contains(viewport) { return svg }
                return view.subviews.lazy.compactMap(find).first
            }
            return surface.window?.contentView.flatMap(find)
        }
        @MainActor func artworkReady(_ svg:ClawdSVGSurface?) -> Bool {
            let views=svg?.subviews.compactMap { $0 as? WKWebView } ?? []
            return views.count == 1 && views[0].alphaValue == 1 && !views[0].isLoading
        }
        @MainActor func dock(_ edge:ClawdCallIslandPlacement.Edge) async throws -> CGRect {
            guard let window=surface.window,let screen=ClawdCallIslandScreen.current.first(where:{$0.frame.contains(CGPoint(x:window.frame.midX,y:window.frame.midY))}) ?? ClawdCallIslandScreen.current.first else { throw RPCError("No screen") }
            // Two adjacent displays share the exact boundary coordinate.
            // Drop inside this display so nearest-screen ties cannot choose
            // the neighbouring display's opposite edge.
            let point=CGPoint(x:edge == .left ? screen.visibleFrame.minX+2:screen.visibleFrame.maxX-2,y:screen.visibleFrame.minY+screen.visibleFrame.height*0.37)
            presentation.beginDrag?(CGPoint(x:window.frame.midX,y:window.frame.midY))
            presentation.updateDrag?(point);presentation.endDrag?(point)
            do { try await wait("side dock",{presentation.edge == edge && window.frame.width == 64}) }
            catch { throw RPCError("Side dock \(edge.rawValue) failed: mode=\(presentation.mode) edge=\(presentation.edge) frame=\(window.frame) sharing=\(presentation.sharing) call=\(call.phase)") }
            return window.frame
        }
        call.start();surface.show()
        try await wait("call connected",{call.phase == .connected && pending[call.session ?? ""] != nil})
        share.presentPicker={_ in};try await select(first)
        try await wait("initial shared island",{presentation.sharing && presentation.mode == .island && presentation.edge == .top})
        let lifetime=call.lifetime
        var preserved:[String]=[]
        for edge in [ClawdCallIslandPlacement.Edge.left,.right] {
            let anchor=try await dock(edge)
            first.title="Updated title \(edge.rawValue)"
            first.setFrameOrigin(NSPoint(x:first.frame.minX+25,y:first.frame.minY+15));first.setContentSize(NSSize(width:first.frame.width+30,height:350))
            // A same-source callback carries changed title and geometry. It
            // must refresh metadata without replaying initial top placement.
            share.contentSharingPicker(.shared,didUpdateWith:try await filter(first),for:share.stream)
            try await wait("same-source title update",{share.source?.title == first.title && share.phase == .sharing && share.observation != nil})
            surface.synchronizePresentation()
            precondition(presentation.edge == edge && surface.window!.frame.width == 64,"Same-source metadata reset the vertical dock")
            precondition(abs(surface.window!.frame.midY-anchor.midY)<1,"Metadata refresh moved the manual vertical anchor")
            share.stop();surface.synchronizePresentation();try await select(first)
            precondition(presentation.edge == edge && surface.window!.frame.width == 64,"Same-source recovery reset the dock")
            preserved.append(edge.rawValue)
        }
        try await select(second)
        precondition(presentation.edge == .top,"A different source did not select its initial top dock")
        _ = try await dock(.right)
        call.end();try await wait("call ended",{call.phase == .ended})
        call.start();surface.show();try await wait("new call connected",{call.phase == .connected && call.lifetime != lifetime && pending[call.session ?? ""] != nil})
        try await select(second)
        precondition(presentation.edge == .top,"A new call inherited the old call's source dock")
        // User reproduction: ordinary phone -> compact vertical island ->
        // open its sharing flyout -> select a source. This is the FIRST
        // source of that call, so same-source recovery checks cannot cover it.
        var voiceToShare:[String]=[]
        for edge in [ClawdCallIslandPlacement.Edge.right,.left] {
            call.end();try await wait("end before voice island",{call.phase == .ended})
            let previousLifetime=call.lifetime
            call.start();surface.show()
            try await wait("ordinary voice call",{call.phase == .connected && call.lifetime != previousLifetime && pending[call.session ?? ""] != nil})
            presentation.showIsland();surface.synchronizePresentation()
            precondition(presentation.edge == .right,"New ordinary call inherited a previous call's dock")
            let anchor=try await dock(edge)
            prefs.motion="system"
            presentation.toggle(.sharing);surface.synchronizePresentation()
            try await wait("ordinary side artwork ready",{artworkReady(artwork("-2 1 21 18"))})
            let voiceArtwork=artwork("-2 1 21 18")!
            share.choose();share.selected(try await filter(first),for:nil)
            let generation=share.generation
            surface.synchronizePresentation()
            precondition(presentation.edge == edge,"First sharing selection reset the ordinary voice island to horizontal")
            precondition(presentation.tray == .sharing && presentation.expanded,"Capture reset the existing island's interaction")
            for _ in 0..<55 {
                try await Task.sleep(for:.milliseconds(20))
                precondition(presentation.mode == .island && presentation.edge == edge,"Voice-to-share transition replayed the horizontal island")
                precondition(abs(surface.window!.frame.width-64)<1,"Voice-to-share transition stretched the vertical window")
                precondition(abs(surface.window!.frame.midY-anchor.midY)<1,"Voice-to-share transition moved the vertical anchor")
            }
            try await wait("actual frame after voice-to-share",{share.phase == .sharing && share.observation != nil})
            try await wait("shared side artwork settled",{artworkReady(artwork("-3 1 21 18"))})
            precondition(artwork("-3 1 21 18") === voiceArtwork,"Sharing replaced the vertical artwork container")
            precondition(surface.window!.alphaValue == 1,"Sharing left the island translucent")
            precondition(share.generation == generation && share.source?.windowID == first.windowNumber,"Island handoff restarted capture or changed source")
            precondition(call.medium == .voice && call.phase == .connected,"Island handoff changed the call medium")
            share.stop();surface.synchronizePresentation()
            precondition(presentation.edge == edge && !presentation.sharing,"Stop sharing lost the ordinary phone dock")
            prefs.motion="reduced"
            voiceToShare.append(edge.rawValue)
        }
        precondition(store.isRunning && store.draft == "保留工作草稿")
        let result:[String:Any]=["passed":true,"sameSourceMetadataKeptSideDocks":preserved,"sameSourceRestartKeptDock":true,"differentSourceSelectedTop":true,"newCallSelectedTop":true,"voiceIslandToFirstShareKeptDock":voiceToShare,"animatedHandoffKeptVerticalFrame":true,"sameArtworkContainer":true,"artworkCrossfadeSettled":true,"newVoiceCallStartsAtDefaultDock":true,"actualOwnedWindowFrames":true,"systemPickerExercised":false,"modelCalled":false,"microphoneCaptured":false,"mainWorkPreserved":true]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("dock-identity.json"))
        print("PASS: source identity preserves side dock across metadata/recovery; different source/new call select top")
    }
}

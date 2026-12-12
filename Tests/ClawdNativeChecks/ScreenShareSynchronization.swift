import AppKit
import ScreenCaptureKit
import PiKit
@testable import Plaude

@MainActor private final class SynchronizationMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?;var onError: ((String) -> Void)?;var onStatus: ((String) -> Void)?;var onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?;var onSpeechStart: (() -> Void)?;var onEndpoint: (() -> Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}

/// Exercise AppStore's real sharing callbacks, rather than projecting `sharing`
/// into an island manually. Only this process's fixture window is captured.
@main struct ScreenShareSynchronizationChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "Artifacts/shared-screen-startup-20261118")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite="plaude.screen-sync."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.desktopClawdEnabled=false;prefs.clawdCallTopics=false;prefs.clawdSounds=false;prefs.motion="reduced"

        var pending:[String:CheckedContinuation<JSON,Error>]=[:]
        var firstSync:CheckedContinuation<JSON,Error>?
        var requests:[JSON]=[],newerAcknowledged=false,oldFailureReturned=false,failLatest=false
        let transport=ClawdSessionTransport(request:{method,params,_ in
            if method == "session/new" { return .object(["sessionId":.string("screen-sync-owned")]) }
            if method == "_plaude/companion" { return .object([:]) }
            guard method == "session/prompt" else { throw RPCError("Unexpected request "+method) }
            return try await withCheckedThrowingContinuation { pending[params["sessionId"]!.string]=$0 }
        },notify:{_,params in
            pending.removeValue(forKey:params["sessionId"]!.string)?.resume(returning:.object(["stopReason":.string("cancelled")]))
        },bridge:{operation,_,fields in
            guard operation == "screen_share" else { return .null }
            requests.append(.object(fields))
            guard fields["screenSharing"]?.isNull == false else { return .null }
            if failLatest { throw RPCError("Synthetic current screen_share failure") }
            if firstSync == nil && !oldFailureReturned && !newerAcknowledged {
                do { return try await withCheckedThrowingContinuation { firstSync=$0 } }
                catch { oldFailureReturned=true;throw error }
            }
            newerAcknowledged=true
            return .null
        })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="main-work";store.mode = .code
        store.isRunning=true;store.draft="保留主工作草稿"
        let microphone=SynchronizationMicrophone()
        let voice=VoiceInput(requestMicrophone:{true},makeSession:{microphone})
        let desktop=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,callVoice:voice,pointerLocation:{.zero})
        let call=desktop.callController,presentation=ClawdCallIslandPresentation()
        let surface=ClawdCallWindow(controller:call,presentation:presentation,frameAutosaveName:suite,observeGlobalClicks:{_ in nil})
        let target=NSWindow(contentRect:NSRect(x:100,y:120,width:620,height:350),styleMask:[.titled],backing:.buffered,defer:false)
        target.isReleasedWhenClosed=false;target.title="Plaude owned sharing synchronization"
        target.contentView=NSTextField(labelWithString:"Only this fixture is captured — 639217")
        target.orderFront(nil)
        defer {
            firstSync?.resume(returning:.null);firstSync=nil
            surface.close();desktop.stop();target.orderOut(nil)
        }
        @MainActor func wait(_ name:String,_ condition:()->Bool) async throws {
            for _ in 0..<500 {
                if condition() { return }
                try await Task.sleep(for:.milliseconds(20))
            }
            throw RPCError("Timeout: "+name)
        }
        call.start();surface.show()
        try await wait("call native begin",{call.phase == .connected && pending[call.session ?? ""] != nil})
        let session=call.session!
        let share=store.callScreenShare
        var pickerStreams:[SCStream?]=[]
        // The service still configures its real picker lease. Suppress only
        // its system UI so the test can deliver the exact owned filter below.
        share.presentPicker={pickerStreams.append($0)}
        func action(_ id:String) -> NSObject? {
            guard let w=surface.window else { return nil }
            return ([w]+(w.childWindows ?? []).filter(\.isVisible)).flatMap {
                nodes($0)+($0.contentView.map(nodes) ?? [])
            }.first {
                $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == id
            }
        }
        func perform(_ id:String) throws {
            guard let item=action(id),(item as AnyObject).accessibilityPerformPress?() == true else {
                throw RPCError("Inactive native control "+id)
            }
        }
        try await wait("native share entry",{action("clawd.call.screen-share") != nil})
        guard let initial=surface.window else { throw RPCError("Phone missing before sharing") }
        initial.setFrame(CGRect(x:180,y:150,width:390,height:465),display:true)
        let phoneFrame=initial.frame, lifetime=call.lifetime
        call.typed="返回通话后保留测试草稿"
        try perform("clawd.call.screen-share")
        guard #available(macOS 14.4,*) else { throw RPCError("This fixture requires current-process SCK enumeration") }
        let content=try await SCShareableContent.currentProcess
        guard let own=content.windows.first(where:{$0.windowID == UInt32(target.windowNumber)}) else { throw RPCError("Owned source missing") }
        let filter=SCContentFilter(desktopIndependentWindow:own)
        share.contentSharingPicker(.shared,didUpdateWith:filter,for:nil)
        try await wait("actual stream and newer sync",{share.phase == .sharing && share.observation != nil && newerAcknowledged && firstSync != nil})
        try await wait("shared island",{presentation.sharing && presentation.mode == .island && surface.window?.isVisible == true})
        let token=share.generation,first=share.observation!
        func nodes(_ object:Any) -> [NSObject] {
            guard let node=object as? NSObject else { return [] }
            let children=(node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren"):node.accessibilityAttributeValue(.children)) as? [Any]
            return [node]+(children ?? []).flatMap(nodes)
        }
        func controls(in panel:NSWindow?=nil) -> [NSObject] {
            if let panel { return nodes(panel)+(panel.contentView.map(nodes) ?? []) }
            guard let window=surface.window else { return [] }
            return ([window]+(window.childWindows ?? []).filter(\.isVisible)).flatMap { controls(in:$0) }
        }
        func controls(_ id:String,in panel:NSWindow?=nil) -> [NSObject] {
            controls(in:panel).filter {
                $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == "clawd.share."+id
            }
        }
        func control(_ id:String) -> NSObject? { controls(id).first }
        func press(_ id:String) throws {
            guard let item=control(id),(item as AnyObject).accessibilityPerformPress?() == true else { throw RPCError("Inactive sharing action "+id) }
        }
        func text(_ attribute:String,of item:NSObject) -> String? {
            let key="accessibility"+attribute
            guard item.responds(to:NSSelectorFromString(key)) else { return nil }
            return item.value(forKey:key) as? String
        }
        func frame(of item:NSObject) -> CGRect? {
            guard item.responds(to:NSSelectorFromString("accessibilityFrame")) else { return nil }
            return (item.value(forKey:"accessibilityFrame") as? NSValue)?.rectValue
        }
        var captureRequests=0
        call.startScreenAnnotation={ captureRequests += 1 }
        NSApp.activate(ignoringOtherApps:true)
        presentation.open(.sharing,requestingKey:true);surface.synchronizePresentation()
        func savePanel(_ name:String,including child:NSWindow?=nil) throws {
            guard let window=surface.window else { return }
            let panels=child.map { [window,$0] } ?? [window]
            let bounds=panels.reduce(CGRect.null) { $0.union($1.frame) }
            let canvas=NSImage(size:bounds.size)
            canvas.lockFocus()
            NSColor.clear.setFill()
            CGRect(origin:.zero,size:bounds.size).fill()
            for panel in panels {
                guard let view=panel.contentView else { continue }
                view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                guard let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else { continue }
                view.cacheDisplay(in:view.bounds,to:bitmap)
                guard let image=bitmap.cgImage else { continue }
                let frame=panel.frame.offsetBy(dx:-bounds.minX,dy:-bounds.minY)
                NSImage(cgImage:image,size:view.bounds.size).draw(in:frame,from:.zero,operation:.sourceOver,fraction:panel.alphaValue)
            }
            canvas.unlockFocus()
            guard let data=canvas.tiffRepresentation,let bitmap=NSBitmapImageRep(data:data),let png=bitmap.representation(using:.png,properties:[:]) else {
                throw RPCError("Unable to render test panels for \(name)")
            }
            try png.write(to:folder.appendingPathComponent(name+".png"))
        }
        let sourceRowIDs=["source","choose","stop"]
        let optionsRowIDs=["comments","interval.5","interval.10","interval.20","annotate"]
        let rowIDs=sourceRowIDs+optionsRowIDs
        func checkCompactRows(in panel:NSWindow,expectedWidth:ClosedRange<CGFloat>) throws {
            var frames:[String:CGRect]=[:]
            for id in rowIDs {
                let visible=controls(id,in:panel).compactMap(frame).filter { !$0.isEmpty && panel.frame.insetBy(dx:-1,dy:-1).contains($0) }
                guard Set(visible.map { NSStringFromRect($0) }).count == 1,let only=visible.first else {
                    throw RPCError("Active action \(id) must appear once within \(panel.frame); frames \(visible)")
                }
                frames[id]=only
            }
            let sourceY=frames["source"]!.midY,optionsY=frames["comments"]!.midY,annotation=frames["annotate"]!
            let upper=sourceRowIDs.compactMap { frames[$0] }
            let lower=optionsRowIDs.compactMap { frames[$0] }
            func disjoint(_ row:[CGRect]) -> Bool {
                zip(row,row.dropFirst()).allSatisfy { $0.0.maxX <= $0.1.minX+1 }
            }
            guard expectedWidth.contains(panel.frame.width),sourceY-optionsY>=21,annotation.height<=34,
                  upper.allSatisfy({abs($0.midY-sourceY)<7}),lower.allSatisfy({abs($0.midY-optionsY)<7}),
                  disjoint(upper),disjoint(lower) else {
                throw RPCError("Expected two compact active sharing rows. Panel \(panel.frame), controls \(frames)")
            }
        }
        do {
            try await wait("shared source controls",{rowIDs.allSatisfy { control($0) != nil }})
        }
        catch {
            try savePanel("active-share-panel-failed")
            let ids=controls().compactMap { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) ? $0.value(forKey:"accessibilityIdentifier") as? String:nil }
            throw RPCError("Missing active source controls at \(presentation.edge)/\(String(describing:presentation.tray)); accessible IDs \(ids)")
        }
        try savePanel("active-share-panel")
        guard let nativeSource=share.source,let source=control("source"),nativeSource.windowID == target.windowNumber else {
            throw RPCError("The source control has no matching live window")
        }
        let attributes=["Label","Value","Title","Help"].compactMap { key in text(key,of:source).map { "\(key)=\($0)" } }
        let accessibleSource=attributes.joined(separator:"; ")
        guard accessibleSource.contains(nativeSource.title),accessibleSource.contains(InterfaceLanguage.text("正在共享")) else {
            throw RPCError("Source accessibility differs from live status for \(nativeSource.title): \(accessibleSource)")
        }
        guard let window=surface.window else { throw RPCError("Missing window for active share") }
        guard presentation.edge == .top else { throw RPCError("The fixture must start with the active top island") }
        let activeWidth=window.frame.width
        try checkCompactRows(in:window,expectedWidth:286...304)
        try press("interval.20")
        try await wait("interval updates the live share service",{share.reviewInterval == 20})
        try press("annotate")
        try await wait("compact annotate action starts an annotation",{captureRequests == 1 && call.screenAnnotationRecording})
        guard share.phase == .sharing,share.generation == token,pickerStreams.count == 1 else {
            throw RPCError("Annotation abandoned the existing screen lease or presented another picker")
        }
        call.cancelScreenAnnotation()
        try await wait("annotation cancel returns to active share actions",{!call.screenAnnotationRecording && control("annotate") != nil})
        try press("choose")
        try await wait("change source uses the active picker lease",{pickerStreams.count == 2 && pickerStreams[0] == nil && pickerStreams[1] === share.stream && share.choosing})
        share.contentSharingPicker(.shared,didCancelFor:share.stream)
        try await wait("change source cancellation",{!share.choosing})
        guard share.generation == token,share.phase == .sharing,share.source?.windowID == target.windowNumber else {
            throw RPCError("Cancelling change source did not preserve the active window lease")
        }
        @MainActor func verifyReturn(_ name:String, injectStaleWindowState:Bool=false) async throws {
            let currentStream=share.stream
            presentation.open(.actions,requestingKey:true)
            surface.synchronizePresentation()
            try await wait("native return action on "+name,{action("clawd.island.return") != nil})
            let returnAction=action("clawd.island.return")!
            if injectStaleWindowState {
                // Model a reused parent left in a transparent, click-through
                // state. Invoke the real UI callback to isolate the handoff.
                window.alphaValue=0;window.ignoresMouseEvents=true
            }
            guard (returnAction as AnyObject).accessibilityPerformPress?() == true else { throw RPCError("Return action inactive") }
            try await wait("phone and mute control after "+name,{presentation.mode == .conversation && action("clawd.call.Microphone") != nil})
            guard surface.window === window,window.isVisible,window.alphaValue == 1,!window.ignoresMouseEvents,
                  window.isMovable,window.styleMask.contains(.resizable),window.frame == phoneFrame,
                  window.childWindows?.contains(where: { $0.isVisible && $0.identifier?.rawValue == "PlaudeClawdSideFlyout" }) != true else {
                throw RPCError("Restored phone cannot be seen or moved (\(name)): alpha \(window.alphaValue), ignores \(window.ignoresMouseEvents), frame \(window.frame), expected \(phoneFrame)")
            }
            guard share.stream === currentStream,share.generation == token,share.sharing,call.session == session,
                  call.lifetime == lifetime,call.typed == "返回通话后保留测试草稿" else {
                throw RPCError("Restoring phone replaced the capture, call or draft")
            }
            try perform("clawd.call.Microphone")
            try await wait("mute on restored window",{call.microphoneMuted && action("clawd.call.MicrophoneSlash") != nil})
            try perform("clawd.call.MicrophoneSlash")
            try await wait("unmute on restored window",{!call.microphoneMuted})
            guard let root=window.contentView else { throw RPCError("Restored phone has no content") }
            root.layoutSubtreeIfNeeded()
            func dragView(_ view:NSView) -> WindowDragArea.DragView? {
                (view as? WindowDragArea.DragView) ?? view.subviews.compactMap(dragView).first
            }
            guard let drag=dragView(root),drag.manual,!drag.bounds.isEmpty else {
                throw RPCError("The restored phone has no draggable header")
            }
            let start=drag.convert(CGPoint(x:drag.bounds.midX,y:drag.bounds.midY),to:nil)
            func dragEvent(_ kind:NSEvent.EventType,_ point:CGPoint) -> NSEvent {
                NSEvent.mouseEvent(with:kind,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                                   windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            }
            let moved=CGPoint(x:start.x+22,y:start.y+16)
            drag.mouseDown(with:dragEvent(.leftMouseDown,start))
            drag.mouseDragged(with:dragEvent(.leftMouseDragged,moved))
            drag.mouseUp(with:dragEvent(.leftMouseUp,start))
            guard window.frame.origin == CGPoint(x:phoneFrame.minX+22,y:phoneFrame.minY+16) else {
                throw RPCError("A native header drag did not move the restored phone")
            }
            window.setFrame(phoneFrame,display:true)
            let screenshot="return-to-call-"+name
            try savePanel(screenshot)
            let pixels=NSBitmapImageRep(data:try Data(contentsOf:folder.appendingPathComponent(screenshot+".png")))
            guard let pixels, [0.2,0.5,0.8].allSatisfy({ y in
                let sample=pixels.colorAt(x:pixels.pixelsWide/2,y:Int(Double(pixels.pixelsHigh)*y))
                return (sample?.alphaComponent ?? 0)>0.95
            }) else { throw RPCError("Restored phone pixels are transparent") }
            try perform("clawd.call.island")
            try await wait("re-minimizing preserves the share",{presentation.mode == .island && share.stream === currentStream})
        }
        try await verifyReturn("top")
        guard let screen=window.screen?.visibleFrame else { throw RPCError("The active island has no display for right docking") }
        let edge=CGPoint(x:screen.maxX,y:screen.midY)
        presentation.beginDrag?(CGPoint(x:window.frame.midX,y:window.frame.midY))
        presentation.updateDrag?(edge)
        presentation.endDrag?(edge)
        try await wait("active call docked to right edge",{presentation.edge == .right && window.frame.width == 64})
        presentation.setHovered(true)
        try await wait("right rail expanded without resizing horizontally",{window.frame.height>80 && window.frame.width == 64})
        let rail=window.frame
        presentation.open(.sharing,requestingKey:false);surface.synchronizePresentation()
        func sidePanel() -> NSWindow? {
            window.childWindows?.first { $0.isVisible && $0.identifier?.rawValue == "PlaudeClawdSideFlyout" }
        }
        try await wait("active compact side-panel actions",{
            guard let panel=sidePanel() else { return false }
            return rowIDs.allSatisfy { !controls($0,in:panel).isEmpty }
        })
        guard let side=sidePanel(),side.parent === window,window.frame == rail,side.frame.maxX <= rail.minX+1 else {
            throw RPCError("Active sharing detached from its fixed right rail")
        }
        try savePanel("active-share-panel-right",including:side)
        try checkCompactRows(in:side,expectedWidth:250...254)
        let sideWidth=side.frame.width
        try press("interval.5")
        try await wait("right dock uses the same live interval",{share.reviewInterval == 5 && share.generation == token})
        try await verifyReturn("right",injectStaleWindowState:true)
        presentation.open(.sharing,requestingKey:false);surface.synchronizePresentation()
        try await wait("active sharing controls after returning and re-minimizing",{control("source") != nil})
        precondition(requests.count>=2,"The test did not overlap starting/sharing synchronization")
        let revisions=requests.compactMap { row -> Double? in
            if case .number(let value)=row["screenRevision"] { return value }
            return nil
        }
        precondition(revisions.count>=2 && revisions[0]<revisions[1],"Synchronization revisions were not ordered")
        try Data(base64Encoded:first.block["data"].string)!.write(to:folder.appendingPathComponent("sync-owned-window.jpg"))
        // Late failure belongs to the older snapshot, even though its source
        // generation matches the already acknowledged and visible new state.
        firstSync!.resume(throwing:RPCError("Synthetic delayed older screen_share failure"));firstSync=nil
        try await wait("old sync completion",{oldFailureReturned})
        for _ in 0..<20 { await Task.yield() }
        surface.synchronizePresentation()
        let survived=share.generation == token && share.sharing && share.observation != nil && share.error == nil
        let islandSurvived=presentation.sharing && presentation.mode == .island && surface.window?.isVisible == true
        precondition(survived,"An older screen_share failure revoked the current successful shared source")
        precondition(islandSurvived,"An older screen_share failure removed the shared island")
        // Superseded failures are ignored; the current transaction must still
        // fail closed and expose a retryable error. Do not mask all failures.
        failLatest=true;share.onChange?()
        try await wait("current sync failure revokes source",{!share.sharing && share.error != nil})
        try await wait("sharing error exposes retry",{control("error") != nil && control("choose") != nil && control("stop") == nil})
        let revoked=share.source == nil && share.observation == nil
        try press("choose")
        try await wait("retry presents a fresh picker from the failed state",{pickerStreams.count == 3 && pickerStreams.last! == nil && share.choosing && share.error == nil})
        share.contentSharingPicker(.shared,didCancelFor:nil)
        try await wait("cancel the retried picker",{!share.choosing && share.phase == .off})
        share.endCall()
        share.contentSharingPicker(.shared,didUpdateWith:filter,for:nil)
        for _ in 0..<20 { await Task.yield() }
        let endedStayedOff = !share.sharing && share.source == nil && share.observation == nil
        let report:[String:Any]=["passed":survived && islandSurvived && revoked && endedStayedOff,"lateFailureKeptSource":survived,"lateFailureKeptIsland":islandSurvived,
            "currentFailureRevokedSource":revoked,"endedCallRejectedLateSelection":endedStayedOff,
            "actualOwnWindowCaptured":true,"nativePickerObserverEntry":true,"systemPickerExercised":false,"modelCalled":false,"microphoneCaptured":false,
            "activeSourceControls":true,"returnToPhoneRestoresOpacityAndInteraction":true,"activeTopWidth":activeWidth,"activeSideWidth":sideWidth,"activeControlRows":2,"compactAnnotationKeepsSource":true,
            "changePickerRetainsSourceAfterCancel":true,"intervalUpdatesShare":true,"failureRetryPresentsFreshPicker":true,
            "sameSession":call.session == session,"callRemainedConnected":call.phase == .connected,"mainWorkPreserved":store.isRunning && store.draft == "保留主工作草稿",
            "requests":requests.map(\.pretty),"revisionCount":revisions.count,"interfaceLanguage":InterfaceLanguage.current]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("screen-synchronization.json"))
        precondition(revoked && endedStayedOff)
        precondition(call.session == session && call.phase == .connected && store.isRunning && store.draft == "保留主工作草稿")
        print("PASS: actual shared source/status/controls, interval, associated picker cancellation and retry; delayed old failure preserves pixels, island and current call")
    }
}

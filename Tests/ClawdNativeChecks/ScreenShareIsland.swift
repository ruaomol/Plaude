import AppKit
import SwiftUI
import PiKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
@testable import Plaude

@MainActor private final class IslandMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?;var onError: ((String) -> Void)?;var onStatus: ((String) -> Void)?;var onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?;var onSpeechStart: (() -> Void)?;var onEndpoint: (() -> Void)?
    func configureForCall() {}
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}

@main struct ScreenShareIslandChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run();app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        NSApp.activate(ignoringOtherApps:true)
        let folder=URL(fileURLWithPath:CommandLine.arguments.dropFirst().first ?? "Artifacts/screen-share-island-placement")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let screen=CGRect(x:0,y:0,width:1440,height:900)
        let small=ClawdCallIslandLayout.frame(screen:screen,expanded:false,tray:nil)
        let large=ClawdCallIslandLayout.frame(screen:screen,expanded:true,tray:nil)
        let spring=ClawdCallIslandSpring(frame:small,target:large,at:0)
        var widths: [Double]=[]
        for index in 0...90 {
            let sample=spring.sample(at:Double(index)/120)
            precondition(abs(sample.frame.midX-small.midX)<0.001 && abs(sample.frame.maxY-small.maxY)<0.001,"Spring drifted from top centre")
            precondition(sample.frame.height == small.height && sample.frame.width>0)
            widths.append(sample.frame.width)
        }
        precondition(widths.max()!>large.width && widths.max()!<large.width+6,"Spring lacks the small bounded settling response")
        precondition(spring.settled(at:0.75))
        for bounds in [CGRect(x:0,y:0,width:1440,height:900),CGRect(x:-1080,y:-200,width:1080,height:1920),CGRect(x:0,y:0,width:640,height:360)] {
            for edge in [ClawdCallIslandPlacement.Edge.left,.right] {
                for vertical in [CGFloat(0),0.5,1] {
                    let rail=ClawdCallSideIslandLayout.frame(screen:bounds,edge:edge,vertical:vertical,expanded:true,tray:.sharing)
                    for tray in ClawdCallIslandPresentation.Tray.allCases {
                        let anchor=CGPoint(x:rail.midX,y:rail.midY+ClawdCallSideIslandLayout.offset(tray))
                        let strip=ClawdCallSideIslandLayout.flyout(screen:bounds,rail:rail,edge:edge,anchor:anchor,size:CGSize(width:356,height:248))
                        precondition(bounds.contains(rail) && bounds.contains(strip) && rail.width == 64,"A side flyout stranded its owner at a screen boundary")
                        precondition(edge == .left ? strip.minX>=rail.maxX:strip.maxX<=rail.minX,"A constrained flyout opened out of the screen")
                    }
                }
            }
        }
        let interruption=spring.sample(at:0.075)
        let reversed=ClawdCallIslandSpring(frame:interruption.frame,target:small,velocity:interruption.velocity,at:0.075)
        let startReversed=reversed.sample(at:0.075)
        precondition((0..<4).allSatisfy { abs(startReversed.position[$0]-interruption.position[$0])<0.00001 && abs(startReversed.velocity[$0]-interruption.velocity[$0])<0.00001 },"Retarget dropped position or velocity")
        let suite="local.plaude.island."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
        defer {
            defaults.removePersistentDomain(forName:suite)
            UserDefaults.standard.removeObject(forKey:"NSWindow Frame "+suite)
            try? FileManager.default.removeItem(at:index)
        }
        let prefs=InterfacePreferences(defaults:defaults)
        prefs.desktopClawdEnabled=true;prefs.desktopClawdDetached=true;prefs.clawdSounds=false;prefs.clawdCallTopics=false;prefs.motion="reduced"
        var serial=0,pending: [String: CheckedContinuation<JSON,Error>]=[:],endRequests:[JSON]=[],callLifetimes:[String]=[]
        var musicPaused=false,musicActions=[String](),sideJobs=[JSON]()
        let transport=ClawdSessionTransport(request:{ method,params,_ in
            if method == "session/new" { serial += 1;return .object(["sessionId":.string("island-\(serial)")]) }
            if method == "_plaude/companion" { precondition(params["medium"]?.string == "voice");return .object(["effort":.string("none")]) }
            guard method == "session/prompt" else { throw RPCError("Unexpected method "+method) }
            return try await withCheckedThrowingContinuation { pending[params["sessionId"]!.string]=$0 }
        },notify:{ _,params in
            pending.removeValue(forKey:params["sessionId"]!.string)?.resume(returning:.object(["stopReason":.string("cancelled")]))
        },bridge:{ operation,_,fields in
            if operation == "begin",let lifetime=fields["callLifetime"]?.string,!lifetime.isEmpty { callLifetimes.append(lifetime) }
            if operation == "call_tasks",fields["action"]?.string == "end_call" { endRequests.append(.object(fields)) }
            if operation == "call_tasks" { return .array(sideJobs) }
            if operation == "call_music" {
                let action=fields["action"]?.string ?? ""
                if action == "toggle" { musicPaused.toggle();musicActions.append(action) }
                return .object(["ok":.bool(true),"track":.object(["id":.string("portrait-track"),"name":.string("足够长的曲名：在傍晚的窗边继续听这首歌"),"artist":.string("本地受控播放器")]),"playing":.bool(true),"paused":.bool(musicPaused),"volume":.number(42)])
            }
            return .null
        })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport)
        store.isConnected=true;store.sessionID="main";store.isRunning=true;store.draft="正在工作的草稿";store.mode = .code
        let mic=IslandMicrophone(),voice=VoiceInput(requestMicrophone:{true},makeSession:{mic})
        let desktop=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,callVoice:voice,pointerLocation:{ .zero })
        defer { desktop.stop() }
        let call=desktop.callController
        @MainActor func settle(_ ms: Int = 360) async throws { try await Task.sleep(for:.milliseconds(ms)) }
        @MainActor func wait(_ message: String,_ condition: () -> Bool) async throws {
            for _ in 0..<350 { if condition() { return };try await settle(20) }
            throw RPCError("Timeout: "+message)
        }
        let petPanel=NSApp.windows.first { $0.identifier?.rawValue == "PlaudeDesktopClawd" }!
        let pet=petPanel.contentView as! ClawdDesktopHitView
        let bubble=NSApp.windows.first { $0.identifier?.rawValue == "PlaudeClawdBubble" } as! ClawdBubbleWindow
        var outsideEvents: [String]=[]
        let clickTrace=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { event in
            outsideEvents.append("local:\(event.type.rawValue):\(event.window?.identifier?.rawValue ?? "unknown")")
            return event
        }
        let globalTrace=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { event in outsideEvents.append("global:\(event.type.rawValue)") }
        let keyTrace=NotificationCenter.default.addObserver(forName:NSWindow.didBecomeKeyNotification,object:nil,queue:.main) { note in
            MainActor.assumeIsolated { outsideEvents.append("key:"+((note.object as? NSWindow)?.identifier?.rawValue ?? "unknown")) }
        }
        defer {
            if let clickTrace { NSEvent.removeMonitor(clickTrace) }
            if let globalTrace { NSEvent.removeMonitor(globalTrace) }
            NotificationCenter.default.removeObserver(keyTrace)
        }
        func rightClick() {
            let event=NSEvent.mouseEvent(with:.rightMouseDown,location:CGPoint(x:60,y:40),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:petPanel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
            pet.rightMouseDown(with:event)
        }
        desktop.showQuickChat();desktop.quickDraft="保留桌宠的快捷草稿"
        let petFrame=petPanel.frame
        rightClick();precondition(bubble.isMenuPresented)
        precondition(bubble.model.actions.map(\.id) == ["companion","history","tasks","music","settings","hide"],"Pet context menu diverged from the compact six-action contract")
        // Voice remains an explicit hover/status-menu entry. The compact
        // context menu no longer duplicates it; use that same native route.
        desktop.showCall()
        try await wait("call connecting",{ call.active && desktop.inCall })
        for _ in 0..<24 { call.onActivity?() }
        precondition(!petPanel.isVisible && !bubble.isVisible && !pet.desktopActionsEnabled,"Call left a second companion visible")
        rightClick();desktop.showQuickChat();prefs.clawdSounds=false;try await settle()
        precondition(!petPanel.isVisible && !bubble.hasInteraction && call.active,"Call shortcut or refresh revived the pet: visible=\(petPanel.isVisible) interaction=\(bubble.model.interaction) active=\(call.active) phase=\(call.phase) error=\(String(describing:call.error))")
        precondition(desktop.quickDraft == "保留桌宠的快捷草稿" && prefs.desktopClawdEnabled,"Call destroyed the draft or changed the visibility preference")
        try await wait("connected",{ call.phase == .connected && pending[call.session ?? ""] != nil })
        let session=call.session!
        store.client.onUpdate?(session,.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string("我陪你看。你先忙你的，想说话随时叫我。")])]))
        pending.removeValue(forKey:session)!.resume(returning:.object(["stopReason":.string("end_turn")]))

        let presentation=ClawdCallIslandPresentation()
        // OS-wide clicks belong to the human using the desktop while QA runs.
        // The native local monitor still tests explicit outside-window clicks.
        var availableScreens=ClawdCallIslandScreen.current
        let surface=ClawdCallWindow(controller:call,presentation:presentation,frameAutosaveName:suite,screens:{availableScreens},observeGlobalClicks:{ _ in nil })
        defer { surface.close() }
        surface.show()
        let window=surface.window!
        window.setFrame(CGRect(x:200,y:180,width:390,height:450),display:true)
        let conversation=window.frame,token=call.screenShare.generation
        try await settle()
        @MainActor func nodes(_ object: Any) -> [NSObject] {
            guard let node=object as? NSObject else { return [] }
            let children=(node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren"):node.accessibilityAttributeValue(.children)) as? [Any]
            return [node]+(children ?? []).flatMap(nodes)
        }
        @MainActor func node(_ id: String) -> NSObject? {
            ([window]+(window.childWindows ?? [])).flatMap(nodes).first { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == id }
        }
        @MainActor func press(_ id: String) throws {
            guard let button=node(id) else {
                let ids=nodes(window).compactMap { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) ? $0.value(forKey:"accessibilityIdentifier") as? String:nil }
                throw RPCError("Missing native action "+id+"; found "+ids.joined(separator:","))
            }
            guard (button as AnyObject).accessibilityPerformPress?() == true else { throw RPCError("Inactive native action "+id) }
        }
        var sharingTileDimensions: [String: [[String: Double]]] = [:]
        @MainActor func checkSharingTiles(in panel:NSWindow, stage:String) throws {
            let roles=nodes(panel)
            let actions=try ["clawd.share.choose","clawd.share.annotate"].map { id -> (CGRect, String) in
                guard let item=roles.first(where:{ $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == id }),
                      item.responds(to:NSSelectorFromString("accessibilityFrame")),let frame=item.value(forKey:"accessibilityFrame") as? NSValue,
                      item.responds(to:NSSelectorFromString("accessibilityLabel")),let label=item.value(forKey:"accessibilityLabel") as? String,!label.isEmpty else {
                    throw RPCError("Missing accessible sharing action \(id) in \(stage)")
                }
                return (frame.rectValue,label)
            }
            let choose=actions[0].0, annotate=actions[1].0
            precondition(choose.width>=84 && annotate.width>=84 && choose.height>=49 && annotate.height>=49,
                         "Shared actions lost their full tile hit areas in \(stage): \(choose), \(annotate)")
            precondition(choose.maxX<=annotate.minX && abs(choose.midY-annotate.midY)<2 && abs(choose.width-annotate.width)<3,
                         "Shared actions no longer form two balanced tiles in \(stage): \(choose), \(annotate)")
            precondition(panel.frame.insetBy(dx:-1,dy:-1).contains(choose.union(annotate)) && actions[0].1 != actions[1].1,
                         "Shared actions clipped or ambiguous in \(stage): \(panel.frame), \(actions)")
            sharingTileDimensions[stage]=actions.map { ["width":Double($0.0.width),"height":Double($0.0.height)] }
        }
        @MainActor func renderPanels(stage:CGRect?=nil) throws->NSBitmapImageRep {
            let panels=([window]+(window.childWindows ?? [])).filter{$0.isVisible}
            let bounds=stage ?? panels.reduce(CGRect.null){$0.union($1.frame)}
            let canvas=NSImage(size:bounds.size);canvas.lockFocus()
            NSColor.clear.setFill();CGRect(origin:.zero,size:bounds.size).fill()
            for panel in panels {
                let view=panel.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                guard let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw RPCError("No bitmap") }
                view.cacheDisplay(in:view.bounds,to:bitmap)
                NSImage(cgImage:bitmap.cgImage!,size:view.bounds.size).draw(in:CGRect(x:panel.frame.minX-bounds.minX,y:panel.frame.minY-bounds.minY,width:panel.frame.width,height:panel.frame.height),from:.zero,operation:.sourceOver,fraction:panel.alphaValue)
            }
            canvas.unlockFocus()
            return NSBitmapImageRep(data:canvas.tiffRepresentation!)!
        }
        @MainActor func capture(_ name:String) throws {
            try renderPanels().representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
        }
        // Ordinary voice can shrink without capture or a second companion.
        let lifetime=call.lifetime
        let micActive=voice.active
        try capture("call-restored-light")
        call.typed="尚未发送的通话草稿"
        precondition(node("clawd.call.Microphone") != nil && node("clawd.call.hangup") != nil)
        precondition(node("clawd.call.Keyboard") != nil && node("clawd.call.tasks") != nil && node("clawd.call.make") != nil,"The original call controls were not restored")
        try press("clawd.call.account");try await settle(500)
        precondition(node("clawd.call.Speaker") != nil || node("clawd.call.SpeakerSlash") != nil)
        try press("clawd.call.overlay.dismiss");try await settle(500)
        try press("clawd.call.menu");try await settle(500)
        precondition(node("clawd.call.to-companion") != nil && node("clawd.call.music") != nil)
        try press("clawd.call.overlay.dismiss");try await settle(500)
        let textFrame=(node("clawd.call.menu")!.value(forKey:"accessibilityFrame") as! NSValue).rectValue
        let compactFrame=(node("clawd.call.island")!.value(forKey:"accessibilityFrame") as! NSValue).rectValue
        let hangupFrame=(node("clawd.call.hangup")!.value(forKey:"accessibilityFrame") as! NSValue).rectValue
        precondition(textFrame.midX<window.frame.midX && compactFrame.midX>window.frame.midX && hangupFrame.midX>window.frame.midX && compactFrame.maxX<=hangupFrame.minX,"Call header or composer hangup are misplaced")
        try press("clawd.call.island");try await settle(700)
        presentation.setHovered(false);try await settle()
        precondition(presentation.mode == .island && presentation.edge == .right && window.frame.size == CGSize(width:64,height:80),"Unshared voice did not become the compact vertical phone")
        func artwork(_ view:NSView)->[ClawdSVGSurface] { (view as? ClawdSVGSurface).map{[$0]} ?? view.subviews.flatMap(artwork) }
        precondition(artwork(window.contentView!).contains{$0.loaded.contains("/clawd-call-")},"Ordinary compact voice did not retain the telephone artwork")
        precondition(call.lifetime == lifetime && call.session == session && call.typed == "尚未发送的通话草稿" && voice.active == micActive && call.screenShare.generation == token && !call.screenShare.sharing,"Minimizing changed call, microphone, draft or capture ownership")
        try capture("phone-compact-light")
        presentation.setHovered(true);try await settle();try capture("phone-hover-light")
        try press("clawd.island.return");try await settle(700)
        precondition(window.frame == conversation && call.lifetime == lifetime,"Restoring the full call lost its frame or lifetime")
        try press("clawd.call.Keyboard");try await settle()
        precondition(call.typed == "尚未发送的通话草稿","Opening the keyboard sent or destroyed its draft")
        try press("clawd.call.Keyboard");try await settle()
        window.appearance=NSAppearance(named:.darkAqua);try await settle();try capture("call-restored-dark")
        window.appearance=NSAppearance(named:.aqua)
        // Feed the presentation the same transition as SCContentSharingPicker.
        // This fixture deliberately never chooses/captures the user's screen.
        presentation.sharingChanged(true);surface.sharingSourceChanged(nil);try await settle()
        try await wait("greeting caption finishes its reading hold",{ presentation.caption == nil })
        // Caption expiry changes the target; the native shell still has its
        // interruptible spring to finish before its final size is asserted.
        try await wait("collapsed shell settles after caption expiry",{ window.frame.width == 168 && window.frame.height == 60 })
        precondition(presentation.mode == .island && window.frame.width == 168 && window.frame.height == 60,"Call minimum size leaked into the compact island: \(window.frame)")
        precondition(!window.styleMask.contains(.resizable) && !window.isMovable)
        let top=window.frame.maxY,center=window.frame.midX
        precondition(node("clawd.island.hangup") == nil,"Hangup was exposed before clicking Clawd")
        window.makeKeyAndOrderFront(nil)
        try await wait("foreground focus baseline",{NSApp.isActive && window.isKeyWindow})
        let wasKey=window.isKeyWindow
        presentation.setHovered(true);try await settle()
        precondition(window.isKeyWindow == wasKey,"Hover stole keyboard focus")
        presentation.setHovered(false);try await settle()
        for (theme,appearance) in [("light",NSAppearance.Name.aqua),("dark",.darkAqua)] {
            window.appearance=NSAppearance(named:appearance)
            presentation.setHovered(false);try await settle();try capture(theme+"-collapsed")
            presentation.setHovered(true);try await settle()
            precondition(window.frame.width == 356 && window.frame.height == 60 && window.frame.maxY == top && window.frame.midX == center,"Hover moved Clawd or made the bar taller")
            try capture(theme+"-expanded")
            outsideEvents=[]
            try press("clawd.island.character");try await wait("character opens controls",{ presentation.tray == .actions });try await settle()
            presentation.setHovered(false);try await settle(400)
            precondition(presentation.tray == .actions && presentation.expanded,"Moving into the tray collapsed the controls: mode=\(presentation.mode), tray=\(String(describing:presentation.tray)), expanded=\(presentation.expanded), phone=\(call.phase), error=\(String(describing:call.error)), clicks=\(outsideEvents)")
            try capture(theme+"-actions")
            for tray in [ClawdCallIslandPresentation.Tray.sharing,.music,.tasks] {
                presentation.toggle(tray);try await settle()
                if tray == .sharing { try checkSharingTiles(in:window,stage:"top-"+theme) }
                try capture(theme+"-"+String(describing:tray))
            }
            window.cancelOperation(nil);try await settle()
            precondition(presentation.tray == nil && call.active,"Escape ended the phone call")
        }
        presentation.setHovered(true);try await settle()
        let beforeMute=call.microphoneMuted
        try press("clawd.island.microphone");try await settle(80)
        precondition(call.microphoneMuted != beforeMute,"Island microphone did not use the call controller")
        try press("clawd.island.microphone");try await settle(80)
        presentation.toggle(.actions);try await settle()
        try press("clawd.island.return");try await settle()
        precondition(window.frame == conversation && presentation.mode == .conversation,"Full call frame was not restored: \(window.frame) vs \(conversation)")
        precondition(call.session == session && call.typed == "尚未发送的通话草稿" && call.screenShare.generation == token && call.active,"Presentation changed live call/draft/capture ownership")
        presentation.showIsland();try await settle()
        precondition(presentation.mode == .island,"Could not collapse back to the sharing bar")
        presentation.setHovered(true);presentation.setHovered(false)
        try await settle(100);presentation.showConversation();try await settle()
        precondition(presentation.mode == .conversation && !presentation.expanded,"Stale hover completion changed the full call")
        var animatedWidths: [CGFloat]=[]
        let resizeObserver=NotificationCenter.default.addObserver(forName:NSWindow.didResizeNotification,object:window,queue:.main) { _ in
            MainActor.assumeIsolated { animatedWidths.append(window.frame.width) }
        }
        prefs.motion="system";presentation.showIsland();try await settle(350)
        try await wait("native island frame settles",{
            let target=ClawdCallIslandLayout.frame(screen:window.screen!.visibleFrame,expanded:presentation.expanded,tray:presentation.tray,measuredHeight:presentation.measuredTrayHeight)
            return window.frame == target
        })
        NotificationCenter.default.removeObserver(resizeObserver)
        let expectedWidth=ClawdCallIslandLayout.frame(screen:window.screen!.visibleFrame,expanded:presentation.expanded,tray:nil).width
        precondition(window.frame.width == expectedWidth && (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || Set(animatedWidths).count>2),"Native frame transition did not animate: \(animatedWidths), final=\(window.frame), expanded=\(presentation.expanded)")
        // Record only this application's native view on a fixed transparent
        // stage. No screen-capture API or other application's pixels are read.
        let movie=CGImageDestinationCreateWithURL(folder.appendingPathComponent("island-motion.gif") as CFURL,UTType.gif.identifier as CFString,60,nil)!
        CGImageDestinationSetProperties(movie,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        var nativeMotion: [[String:Double]]=[]
        presentation.dismiss();presentation.setHovered(false);try await settle(700)
        for frame in 0..<60 {
            switch frame {
            case 0: presentation.setHovered(true)
            case 12: presentation.toggle(.actions)
            case 29: presentation.dismiss();presentation.setHovered(false)
            case 39: presentation.setHovered(true)
            case 41: presentation.dismiss();presentation.setHovered(false)
            default: break
            }
            try await settle(30)
            let view=window.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
            let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:bitmap)
            let context=CGContext(data:nil,width:736,height:520,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            let image=bitmap.cgImage!,w=window.frame.width*2,h=window.frame.height*2
            context.draw(image,in:CGRect(x:(736-w)/2,y:520-h,width:w,height:h))
            CGImageDestinationAddImage(movie,context.makeImage()!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.033]] as CFDictionary)
            nativeMotion.append(["frame":Double(frame),"width":window.frame.width,"height":window.frame.height,"top":window.frame.maxY,"center":window.frame.midX])
            if [5,16,31,43].contains(frame) { try capture("motion-\(frame)") }
        }
        precondition(CGImageDestinationFinalize(movie))
        try await wait("last hover transition settles",{
            window.frame == ClawdCallIslandLayout.frame(screen:window.screen!.visibleFrame,expanded:presentation.expanded,tray:presentation.tray,measuredHeight:presentation.measuredTrayHeight)
        })
        precondition(nativeMotion.allSatisfy { abs($0["center"]!-center)<=1 && abs($0["top"]!-top)<=1 },"Morph moved the anchored character")
        try JSONSerialization.data(withJSONObject:nativeMotion,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("native-motion.json"))
        prefs.motion="reduced";presentation.setHovered(true);try await settle()
        let realScreens=availableScreens,base=realScreens[0].frame,globalTop=realScreens[0].frame.maxY
        func display(_ id: Int,_ frame: CGRect) -> ClawdCallIslandScreen {
            ClawdCallIslandScreen(id:id,frame:frame,visibleFrame:frame.insetBy(dx:0,dy:24),captureFrame:CGRect(x:frame.minX,y:globalTop-frame.maxY,width:frame.width,height:frame.height))
        }
        let first=display(101,base)
        let portrait=display(102,CGRect(x:base.minX-1080,y:base.minY-200,width:1080,height:1920))
        let wide=display(103,CGRect(x:base.maxX+80,y:base.maxY+100,width:3440,height:1440))
        availableScreens=[first,portrait,wide]
        let shared=ClawdScreenShare.Source(kind:"display",title:"Selected wide display",displayID:103)
        surface.sharingSourceChanged(shared);try await settle()
        precondition(window.frame.midX == wide.visibleFrame.midX && window.frame.maxY == wide.visibleFrame.maxY-4,"Island followed call window instead of selected display")
        precondition(window.collectionBehavior.contains(.canJoinAllSpaces),"Island disappeared across Spaces")
        func tracking(_ view: NSView) -> ClawdCallIslandDragHandle.TrackingView? {
            (view as? ClawdCallIslandDragHandle.TrackingView) ?? view.subviews.compactMap(tracking).first
        }
        func dragEvent(_ type: NSEvent.EventType,_ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:window.convertPoint(fromScreen:point),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:3,clickCount:1,pressure:1)!
        }
        for target in [portrait,first,wide] {
            let handle=tracking(window.contentView!)!
            precondition(handle.bounds.width >= 70 && handle.bounds.height >= 40,"Drag handle lost its real pointer target")
            let root=window.contentView!,hit=root.hitTest(handle.convert(CGPoint(x:handle.bounds.midX,y:handle.bounds.midY),to:root))
            precondition(hit === handle,"Character pointer events do not reach the native drag handle")
            let start=CGPoint(x:window.frame.midX,y:window.frame.maxY-30)
            let point=CGPoint(x:target.visibleFrame.minX+target.visibleFrame.width*0.3,y:target.visibleFrame.midY)
            handle.mouseDown(with:dragEvent(.leftMouseDown,start))
            handle.mouseDragged(with:dragEvent(.leftMouseDragged,point))
            precondition(presentation.tray == nil && window.frame.height == 60,"Dragging retained the action tray")
            handle.mouseUp(with:dragEvent(.leftMouseUp,point));try await settle()
            precondition(target.visibleFrame.contains(window.frame) && window.frame.maxY == target.visibleFrame.maxY-4 && presentation.tray == nil,"Drag did not snap to target display or fired a click: id=\(target.id) frame=\(window.frame) bounds=\(target.visibleFrame) tray=\(String(describing:presentation.tray))")
            let draggedCenter=window.frame.midX
            presentation.setHovered(true);try await settle()
            precondition(window.frame.midX == draggedCenter && target.visibleFrame.contains(window.frame),"Hover shifted the drag anchor")
            presentation.showConversation();try await settle();presentation.showIsland();try await settle()
            precondition(window.frame.midX == draggedCenter && window.frame.maxY == target.visibleFrame.maxY-4,"Full-call round trip lost manual placement")
        }
        let rotated=display(103,CGRect(x:wide.frame.minX,y:wide.frame.minY,width:1440,height:3440))
        availableScreens=[first,portrait,rotated]
        NotificationCenter.default.post(name:NSApplication.didChangeScreenParametersNotification,object:nil);try await settle()
        precondition(rotated.visibleFrame.contains(window.frame) && abs(window.frame.midX-(rotated.visibleFrame.minX+rotated.visibleFrame.width*0.3))<1.1,"Rotation lost the relative horizontal anchor")
        availableScreens=[first,portrait]
        NotificationCenter.default.post(name:NSApplication.didChangeScreenParametersNotification,object:nil);try await settle()
        precondition(availableScreens.contains { $0.visibleFrame.contains(window.frame) },"Display removal stranded the panel")
        var placement=ClawdCallIslandPlacement()
        for target in [first,portrait,wide] {
            let source=ClawdScreenShare.Source(kind:"window",title:"Own fixture",captureBounds:target.captureFrame.insetBy(dx:100,dy:100))
            placement.select(source,screens:[first,portrait,wide],fallback:CGPoint(x:first.frame.midX,y:first.frame.midY))
            precondition(placement.resolve(in:[first,portrait,wide],fallback:.zero)?.id == target.id,"Shared-window screen mapping mixed coordinate systems")
        }
        availableScreens=realScreens;surface.sharingSourceChanged(nil);try await settle()
        sideJobs=[.object(["id":.string("side-task"),"parentID":.string(session),"callLifetime":.string(call.lifetime),"sessionID":.string("side-worker"),"inputID":.string("fixture-input"),"admissionID":.string("fixture-admission"),"title":.string("检查当前页面中的长标题、滚动内容和原始控件"),"status":.string("waiting"),"workspace":.string(PiRuntime.workspace.path),"result":.string(String(repeating:"这段受控任务结果用于核对竖向阅读区，保持原任务身份。\n",count:12))])]
        await call.tasks.refresh()
        let dockScreen=realScreens[0]
        func checkSettledSideArtwork(_ edge: ClawdCallIslandPlacement.Edge, at expectedY: CGFloat) async throws {
            let frame = window.frame
            guard let localY = presentation.sideCharacterY, let handle = tracking(window.contentView!) else {
                throw RPCError("Missing settled side artwork on \(edge.rawValue)")
            }
            precondition(frame.midY == expectedY, "AppKit did not reach the aligned side anchor")
            func screenCenter() -> CGPoint {
                window.convertPoint(toScreen: handle.convert(CGPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil))
            }
            let artworkCenter = screenCenter()
            for _ in 0..<24 {
                surface.synchronizePresentation()
                try await settle(17)
                precondition(window.frame == frame && presentation.sideCharacterY == localY &&
                             tracking(window.contentView!) === handle && screenCenter() == artworkCenter,
                             "A settled \(edge.rawValue) rail moved during repeated call projections")
            }
        }
        for edge in [ClawdCallIslandPlacement.Edge.left,.right] {
            let dropY = floor(dockScreen.visibleFrame.midY) + 0.625
            let destination=CGPoint(x:edge == .left ? dockScreen.visibleFrame.minX:dockScreen.visibleFrame.maxX,y:dropY)
            prefs.motion="system"
            presentation.beginDrag?(CGPoint(x:window.frame.midX,y:window.frame.maxY-30))
            presentation.updateDrag?(destination);presentation.endDrag?(destination)
            try await settle(800)
            precondition(presentation.edge == edge && window.frame.width == ClawdCallSideIslandLayout.railWidth && window.frame.height == ClawdCallSideIslandLayout.compactHeight,"Side docking did not collapse vertically")
            try await checkSettledSideArtwork(edge, at: dropY.rounded())
            let fixedEdge=edge == .left ? window.frame.minX:window.frame.maxX,characterAnchor=window.frame.midY
            try capture("side-\(edge.rawValue)-collapsed")
            let keyBeforeHover=NSApp.keyWindow
            presentation.setHovered(true);try await settle(800)
            try await checkSettledSideArtwork(edge, at: dropY.rounded())
            precondition(window.frame.width == ClawdCallSideIslandLayout.railWidth && window.frame.height>window.frame.width && abs((window.frame.midY)-characterAnchor)<1,"Side hover moved its vertical anchor")
            precondition((edge == .left ? window.frame.minX:window.frame.maxX) == fixedEdge,"Side hover drifted from the screen edge")
            precondition(NSApp.keyWindow === keyBeforeHover,"Side hover requested keyboard focus")
            try capture("side-\(edge.rawValue)-hover")
            let handle=tracking(window.contentView!)!,anchor=window.convertPoint(toScreen:handle.convert(CGPoint(x:handle.bounds.midX,y:handle.bounds.midY),to:nil))
            precondition(abs(anchor.y-characterAnchor)<1.1 && abs(anchor.x-window.frame.midX)<0.6,"Vertical role is not on the surface centre line")
            let iconPositions=try ["sharing","microphone","speaker","music","return"].map { id -> CGPoint in
                guard let item=node("clawd.island."+id) else {
                    let ids=nodes(window).compactMap{$0.responds(to:NSSelectorFromString("accessibilityIdentifier")) ? $0.value(forKey:"accessibilityIdentifier") as? String:nil}
                    throw RPCError("Missing vertical button: "+id+" ids="+ids.joined(separator:","))
                }
                if item.responds(to:NSSelectorFromString("accessibilityFrame")),let frame=item.value(forKey:"accessibilityFrame") as? NSValue { return frame.rectValue.origin }
                if let point=item.accessibilityAttributeValue(.position) as? NSValue { return point.pointValue }
                throw RPCError("Missing modern vertical AX frame: "+id+" "+String(describing:type(of:item)))
            }
            precondition(iconPositions.map(\.x).max()!-iconPositions.map(\.x).min()!<5 && Set(iconPositions.map{$0.y.rounded()}).count == 5,"Side hover exposed a horizontal button row")
            let muted=call.microphoneMuted
            try press("clawd.island.microphone");try await settle(80);precondition(call.microphoneMuted != muted)
            try press("clawd.island.microphone");try await settle(80)
            let railFrame=window.frame,originalHandle=tracking(window.contentView!)!
            var selectedStrip:NSWindow?
            for (tray,button) in [(ClawdCallIslandPresentation.Tray.sharing,"clawd.island.sharing"),(.music,"clawd.island.music"),(.tasks,"clawd.call.tasks"),(.actions,"clawd.island.character")] {
                guard let control=node(button) else { throw RPCError("Missing strip source "+button) }
                let source=(control.value(forKey:"accessibilityFrame") as! NSValue).rectValue
                try press(button);try await settle(800)
                guard let strip=window.childWindows?.first(where:{$0.identifier?.rawValue == "PlaudeClawdSideFlyout" && $0.isVisible}) else { throw RPCError("Missing owned horizontal flyout for \(tray)") }
                if let selectedStrip { precondition(strip === selectedStrip,"Switching functions created another flyout window") }
                selectedStrip=strip
                precondition(window.frame == railFrame && tracking(window.contentView!) === originalHandle,"Opening a function replaced or expanded the vertical rail")
                precondition(strip.frame.width>strip.frame.height && dockScreen.visibleFrame.contains(strip.frame),"A function returned to a large portrait panel or left the screen: \(strip.frame)")
                precondition(abs(strip.frame.midY-source.midY)<1.1,"Flyout did not expand from its own icon: \(tray) source=\(source) strip=\(strip.frame)")
                precondition(edge == .left ? strip.frame.minX>=window.frame.maxX-1:strip.frame.maxX<=window.frame.minX+1,"Flyout opened toward the display edge")
                if tray == .sharing {
                    precondition(strip.frame.height<88,"Unshared source chooser is still an oversized page")
                    try checkSharingTiles(in:strip,stage:"side-"+edge.rawValue)
                }
                if tray == .music {
                    try press("clawd.music.toggle");try await settle(100);precondition(!musicActions.isEmpty,"Strip player did not use the existing controller")
                }
                if tray == .tasks,call.tasks.selectedID == nil { try press("clawd.task.side-task");try await settle(400) }
                presentation.setHovered(false);presentation.setHovered(true,flyout:true);try await settle(280)
                precondition(presentation.tray == tray && window.frame == railFrame,"Crossing into the child flyout collapsed the rail")
                try capture("side-\(edge.rawValue)-"+String(describing:tray))
                if tray == .sharing || tray == .music {
                    window.appearance=NSAppearance(named:.aqua);surface.synchronizePresentation();try await settle(180)
                    try capture("side-\(edge.rawValue)-"+String(describing:tray)+"-light")
                    window.appearance=NSAppearance(named:.darkAqua);surface.synchronizePresentation();try await settle(180)
                }
            }
            // Escape from the child is local: stop interaction immediately,
            // reverse the same panel in place, and retain the call/rail owner.
            let strip=selectedStrip!
            strip.cancelOperation(nil);surface.synchronizePresentation()
            precondition(strip.isVisible && strip.ignoresMouseEvents && presentation.tray == nil && call.active,
                         "Closing a strip left its controls active, skipped the exit, or ended the call")
            // The loop above exercises the actual AX controls. Drive the same
            // tray action here before AppKit can finish the closing animation.
            presentation.setHovered(true);presentation.open(.music,requestingKey:true);surface.synchronizePresentation()
            precondition(window.childWindows?.contains(where:{$0 === strip && $0.isVisible}) == true && !strip.ignoresMouseEvents,
                         "Reopening during exit failed to reuse the native flyout")
            try await settle(800)
            precondition(strip.parent === window && strip.isVisible && !strip.ignoresMouseEvents,
                         "The interrupted exit hid the reopened flyout")
            presentation.dismiss();presentation.setHovered(false,flyout:true);try await settle(850)
            precondition(window.childWindows?.contains(where:{$0.identifier?.rawValue == "PlaudeClawdSideFlyout" && $0.isVisible}) != true,"Dismissed strip stayed on screen")
            let stage=CGRect(x:edge == .left ? railFrame.minX:railFrame.maxX-420,y:railFrame.minY-20,width:420,height:railFrame.height+40)
            let stripMovie=CGImageDestinationCreateWithURL(folder.appendingPathComponent("side-\(edge.rawValue)-flyout-motion.gif") as CFURL,UTType.gif.identifier as CFString,52,nil)!
            CGImageDestinationSetProperties(stripMovie,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
            var strips=[[String:Double]]()
            presentation.setHovered(true)
            for frame in 0..<52 {
                switch frame {
                case 0:presentation.toggle(.sharing)
                case 10:presentation.toggle(.music)
                case 20:presentation.toggle(.tasks)
                case 30,45:presentation.dismiss()
                case 32:presentation.toggle(.actions)
                default:break
                }
                try await settle(30)
                precondition(window.frame == railFrame,"The rail moved during a flyout interruption")
                let bitmap=try renderPanels(stage:stage)
                CGImageDestinationAddImage(stripMovie,bitmap.cgImage!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.05]] as CFDictionary)
                strips.append(["frame":Double(frame),"railWidth":window.frame.width,"railY":window.frame.midY,"flyoutX":strip.frame.minX,"flyoutY":strip.frame.minY,"flyoutWidth":strip.frame.width,"flyoutHeight":strip.frame.height,"alpha":strip.alphaValue])
            }
            precondition(CGImageDestinationFinalize(stripMovie))
            try JSONSerialization.data(withJSONObject:strips,options:.prettyPrinted).write(to:folder.appendingPathComponent("side-\(edge.rawValue)-flyout-motion.json"))
            presentation.dismiss();presentation.setHovered(false,flyout:true);presentation.setHovered(false);try await settle(850)
            precondition(dockScreen.visibleFrame.contains(window.frame),"Side tray left the usable screen")
            presentation.dismiss();presentation.setHovered(false);try await settle(700)
            var sideFrames=[[String:Double]]()
            for index in 0..<48 {
                switch index { case 0,19:presentation.setHovered(true);case 10,23:presentation.setHovered(false);default:break }
                try await settle(20)
                guard let grip=tracking(window.contentView!) else { throw RPCError("Character disappeared during interrupted hover") }
                let visible=window.convertPoint(toScreen:grip.convert(CGPoint(x:grip.bounds.midX,y:grip.bounds.midY),to:nil))
                sideFrames.append(["frame":Double(index),"width":window.frame.width,"height":window.frame.height,"anchor":visible.y,"windowCenter":window.frame.midY])
            }
            try JSONSerialization.data(withJSONObject:sideFrames,options:.prettyPrinted).write(to:folder.appendingPathComponent("side-\(edge.rawValue)-motion.json"))
            guard sideFrames.allSatisfy({abs($0["width"]!-ClawdCallSideIslandLayout.railWidth)<1 && abs($0["anchor"]!-characterAnchor)<1.1}) else {
                throw RPCError("Interrupted side hover: "+String(describing:sideFrames.filter{abs($0["width"]!-ClawdCallSideIslandLayout.railWidth)>=1 || abs($0["anchor"]!-characterAnchor)>=1.1}))
            }
            prefs.motion="reduced"
            presentation.dismiss();presentation.setHovered(false);try await settle()
            presentation.showConversation();try await settle();presentation.showIsland();try await settle()
            precondition(presentation.edge == edge && window.frame.width == ClawdCallSideIslandLayout.railWidth,"Full-call round trip lost side docking")
        }
        presentation.sharingChanged(false);try await settle()
        precondition(presentation.mode == .island && presentation.edge == .right,"Stopping capture discarded the chosen compact call surface")
        precondition(artwork(window.contentView!).contains{$0.loaded.contains("/clawd-call-")},"Stopping capture failed to restore the telephone rig")
        precondition(call.session == session && call.screenShare.generation == token && call.typed == "尚未发送的通话草稿","Dragging changed capture/call ownership")
        let share=call.screenShare
        var captures=0,pickerRequests=0
        let startCapture=call.startScreenAnnotation
        call.startScreenAnnotation={ captures += 1 }
        share.presentPicker={ stream in precondition(stream == nil);pickerRequests += 1 }
        presentation.setHovered(true);try await settle()
        try press("clawd.island.sharing");try await settle()
        let sharingRail=window.frame
        guard let sharingStrip=window.childWindows?.first(where:{$0.identifier?.rawValue == "PlaudeClawdSideFlyout" && $0.isVisible}) else {
            throw RPCError("Sharing tiles did not open from the native rail")
        }
        try press("clawd.share.annotate")
        try await wait("annotation tile uses current call",{captures == 1 && call.screenAnnotationRecording})
        precondition(pickerRequests == 0 && share.phase == .off && share.generation == token && window.frame == sharingRail,
                     "Annotation opened the sharing picker, or replaced the call rail")
        call.cancelScreenAnnotation(); call.startScreenAnnotation=startCapture
        try await wait("cancelled annotation returns to share choices",{!call.screenAnnotationRecording && node("clawd.share.choose") != nil})
        precondition(window.childWindows?.contains(where:{$0 === sharingStrip && $0.isVisible}) == true && window.frame == sharingRail,
                     "Returning from annotation replaced the sharing strip or moved its rail")
        try press("clawd.share.choose")
        try await wait("sharing tile presents one picker",{pickerRequests == 1 && share.choosing && share.phase == .choosing})
        presentation.open(.sharing,requestingKey:false)
        func pickerDetail()->String? {
            guard let item=node("clawd.share.choose"),item.responds(to:NSSelectorFromString("accessibilityValue")) else { return nil }
            return item.value(forKey:"accessibilityValue") as? String
        }
        try await wait("waiting tile follows system picker state",{pickerDetail() == InterfaceLanguage.text("等待选择来源…")})
        share.contentSharingPicker(.shared,didCancelFor:nil)
        try await wait("native picker cancellation restores the original tile",{!share.choosing && share.phase == .off && pickerDetail() == InterfaceLanguage.text("窗口或桌面")})
        share.presentPicker=nil
        precondition(pickerRequests == 1 && captures == 1 && share.source == nil && call.session == session && call.lifetime == lifetime && call.typed == "尚未发送的通话草稿" && presentation.edge == .right,
                     "Picker cancel or annotation changed the call, draft or dock")
        presentation.dismiss()
        presentation.toggle(.actions);try await settle()
        try press("clawd.island.hangup");try await settle()
        precondition(!call.active && presentation.mode == .conversation && !voice.active,"Hangup did not end the real call and restore the surface")
        precondition(endRequests.count == 1 && endRequests[0]["taskID"].string == callLifetimes.first,"Hangup did not send the frozen call lifetime to the task owner")
        precondition(store.isRunning && store.draft == "正在工作的草稿" && store.sessionID == "main","Island changed the user's work")
        precondition(petPanel.isVisible && petPanel.frame == petFrame && desktop.quickDraft == "保留桌宠的快捷草稿","Hangup did not restore pet position/draft")
        rightClick();precondition(bubble.isMenuPresented)
        bubble.cancelOperation(nil);precondition(!bubble.isMenuPresented)
        rightClick();try await settle(250)
        let outside=NSWindow(contentRect: CGRect(x:80,y:80,width:80,height:80),styleMask:[.borderless],backing:.buffered,defer:false)
        outside.isReleasedWhenClosed=false;outside.orderFront(nil)
        NSApp.postEvent(NSEvent.mouseEvent(with:.leftMouseDown,location:CGPoint(x:30,y:30),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:outside.windowNumber,context:nil,eventNumber:2,clickCount:1,pressure:1)!,atStart:false)
        try await settle(120);outside.orderOut(nil)
        precondition(!bubble.isMenuPresented,"Outside click failed after pet restoration")
        // A hidden pet preference must neither end a call nor be overwritten
        // when it ends. Fast redial must keep suppression tied to the new call.
        prefs.desktopClawdEnabled=false;try await settle(200)
        call.start();try await wait("call with hidden pet",{call.active && desktop.inCall})
        try await settle(1200)
        precondition(call.active && !petPanel.isVisible && !bubble.hasInteraction,"Hidden-pet preference ended the independent call")
        call.end();call.start();try await settle(350)
        precondition(call.active && desktop.inCall && !petPanel.isVisible,"Old hangup revived the pet during redial")
        call.end();try await settle(200)
        precondition(!petPanel.isVisible && !prefs.desktopClawdEnabled,"Hangup enabled a previously hidden pet")
        // Keep the native anchor mounted while hidden, update it during the
        // call, and restore the same child without forcing a SwiftUI remount.
        prefs.desktopClawdEnabled=true;prefs.desktopClawdDetached=false
        let parent=NSWindow(contentRect:CGRect(x:120,y:120,width:400,height:300),styleMask:[.titled],backing:.buffered,defer:false)
        parent.isReleasedWhenClosed=false
        let anchor=NSView(frame:CGRect(x:30,y:25,width:96,height:76));parent.contentView=anchor;parent.orderFront(nil)
        prefs.clawdDockAnchorChanged?(anchor,.assistant,false,false,nil);try await settle()
        call.start();try await settle(300)
        prefs.clawdDockAnchorChanged?(anchor,.assistant,false,false,nil)
        precondition(!petPanel.isVisible && petPanel.parent == nil)
        call.end();try await settle(300)
        precondition(petPanel.isVisible && petPanel.parent === parent,"Dock anchor was lost during call suppression")
        parent.orderOut(nil);prefs.desktopClawdEnabled=false;try await settle()
        for screen in [CGRect(x:-1800,y:100,width:1728,height:1000),CGRect(x:0,y:0,width:360,height:600)] {
            for tray in [nil]+ClawdCallIslandPresentation.Tray.allCases.map(Optional.some) {
                let frame=ClawdCallIslandLayout.frame(screen:screen,expanded:true,tray:tray)
                precondition(screen.contains(frame) && abs(frame.midX-screen.midX)<0.01,"Island escaped a secondary/narrow screen")
            }
        }
        let report: [String:Any] = ["passed":true,"nativeProductionViews":true,"selectedDisplayPlacement":true,"threeDisplayDrag":true,"rotationAndDisplayRemoval":true,"frozenHangupLifetime":true,"sameCallAndDraft":true,"restoredWindowFrame":true,"hoverAndTrayPersistence":true,"nativeMicrophoneAndHangupActions":true,"petHiddenDuringCall":true,"petPositionAndDraftRestored":true,"hiddenPetPreferencePreserved":true,"rapidRedial":true,"dockAnchorRestored":true,"nativeFrameAnimation":true,"springVelocityContinuous":true,"smallSpringOvershoot":widths.max()!-large.width,"nativeMotionFrames":nativeMotion.count,"chromeHeight":ClawdCallIslandLayout.barHeight,"collapsedWindowWidth":small.width,"expandedWindowWidth":large.width,"lightAndDark":true,"sharingTileDimensions":sharingTileDimensions,"annotationActionPreservesRail":true,"nativePickerRequestAndCancellation":true,"systemPickerPresented":false,"screenCaptured":false,"realModelCalled":false,"microphoneOpened":false]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("checks.json"))
        print("PASS: native island layout/actions/animation, stable fractional side docking, accessible sharing tiles on top and both side docks, independent annotation/picker actions and cancellation, call and work draft survival, light/dark, secondary-screen geometry, pet restoration and rapid redial; injected picker, no capture/model/microphone")
    }
}

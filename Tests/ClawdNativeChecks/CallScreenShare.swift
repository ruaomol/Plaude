import AppKit
import SwiftUI
import ScreenCaptureKit
import CoreMedia
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import PiKit
@testable import Plaude

@main struct CallScreenShareChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do {
                if CommandLine.arguments.contains("--picker") || Bundle.main.bundleIdentifier == "local.plaude.screen-qa" { try await picker() }
                else { try await run() }
                app.terminate(nil)
            }
            catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func picker() async throws {
        let folder=URL(fileURLWithPath:"Artifacts/clawd-screen-share")
        let share=ClawdScreenShare()
        var windows:[NSWindow]=[]
        defer { share.endCall();windows.forEach { $0.orderOut(nil) } }
        for (index,number) in ["417","902"].enumerated() {
            let window=NSWindow(contentRect:NSRect(x:80+index*650,y:180,width:620,height:350),styleMask:[.titled],backing:.buffered,defer:false)
            window.title="Plaude · Screen fixture "+number;window.isReleasedWhenClosed=false
            window.contentView=NSHostingView(rootView:VStack(spacing:20) {
                HStack { ClawdScreenShareButton(share:share);Spacer() }.padding(.horizontal,20)
                Text("Plaude screen-sharing verification").font(.system(size:20))
                Text(number).font(.system(size:72,weight:.semibold,design:.monospaced)).padding(20).background(Color.white)
                Text("Synthetic content only").font(.system(size:14))
            }.frame(width:620,height:350).background(Color(red:0.87,green:0.53,blue:0.43)))
            window.orderFront(nil);windows.append(window)
        }
        NSApp.activate(ignoringOtherApps:true)
        func wait(_ name:String,_ condition:()->Bool) async throws {
            for _ in 0..<600 {
                if condition() { return }
                if let error=share.error { throw RPCError(error) }
                try await Task.sleep(for:.milliseconds(150))
            }
            throw RPCError("Picker QA timed out: "+name)
        }
        func stage(_ value:String) { try? value.write(to:folder.appendingPathComponent("picker-stage.txt"),atomically:true,encoding:.utf8);print(value);fflush(stdout) }
        share.beginCall()
        stage("PICKER_STAGE_SELECT_417")
        try await wait("select first window",{ share.observation != nil })
        guard share.source?.windowID == windows[0].windowNumber else { throw RPCError("Wrong fixture selected; no image saved") }
        let first=share.generation,frame=share.observation!
        try Data(base64Encoded:frame.block["data"].string)!.write(to:folder.appendingPathComponent("picker-window-417.jpg"))
        stage("PICKER_STAGE_CANCEL_CHANGE")
        try await wait("open change picker",{ share.choosing })
        try await wait("cancel change",{ !share.choosing })
        precondition(share.generation == first && share.sharing && share.observation != nil,"Cancel changed the selected source")
        stage("PICKER_STAGE_SELECT_902")
        try await wait("replace window",{ share.generation != first && share.observation != nil })
        guard share.source?.windowID == windows[1].windowNumber else { throw RPCError("Wrong replacement selected; no image saved") }
        try Data(base64Encoded:share.observation!.block["data"].string)!.write(to:folder.appendingPathComponent("picker-window-902.jpg"))
        stage("PICKER_STAGE_STOP")
        try await wait("stop from native component",{ !share.sharing })
        precondition(share.source == nil && share.observation == nil && !share.sharing)
        let result:[String:Any]=["passed":true,"systemPickerExercised":true,"selectedWindowCaptured":true,"cancelChangePreservedSource":true,"replacementCaptured":true,"stopRevokedPixels":true,"onlySyntheticWindows":true,"systemAudioCaptured":false]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("picker-check.json"))
        stage("PICKER_QA_PASSED")
    }
    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:"Artifacts/clawd-screen-share")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let cache=ClawdScreenFrames(),token=UUID();cache.reset(token)
        var buffer:CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,1280,720,kCVPixelFormatType_32BGRA,[kCVPixelBufferCGImageCompatibilityKey:true,kCVPixelBufferCGBitmapContextCompatibilityKey:true] as CFDictionary,&buffer) == kCVReturnSuccess)
        CVPixelBufferLockBaseAddress(buffer!,[])
        let context=CGContext(data:CVPixelBufferGetBaseAddress(buffer!),width:1280,height:720,bitsPerComponent:8,bytesPerRow:CVPixelBufferGetBytesPerRow(buffer!),space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(NSColor(calibratedRed:0.87,green:0.53,blue:0.43,alpha:1).cgColor);context.fill(CGRect(x:0,y:0,width:1280,height:720))
        context.setFillColor(NSColor.white.cgColor);context.fill(CGRect(x:50,y:50,width:400,height:100))
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:false)
        ("417" as NSString).draw(at:NSPoint(x:100,y:65),withAttributes:[.font:NSFont.monospacedSystemFont(ofSize:64,weight:.bold),.foregroundColor:NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        CVPixelBufferUnlockBaseAddress(buffer!,[])
        var format:CMVideoFormatDescription?;CMVideoFormatDescriptionCreateForImageBuffer(allocator:nil,imageBuffer:buffer!,formatDescriptionOut:&format)
        var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:1),presentationTimeStamp:.zero,decodeTimeStamp:.invalid)
        var sample:CMSampleBuffer?;CMSampleBufferCreateReadyWithImageBuffer(allocator:nil,imageBuffer:buffer!,formatDescription:format!,sampleTiming:&timing,sampleBufferOut:&sample)
        let attachments=CMSampleBufferGetSampleAttachmentsArray(sample!,createIfNecessary:true)! as NSArray
        let info=attachments[0] as! NSMutableDictionary
        info[SCStreamFrameInfo.status.rawValue]=SCFrameStatus.complete.rawValue
        let sink=ClawdScreenOutput(frames:cache,generation:token)
        let started=ProcessInfo.processInfo.systemUptime
        await withCheckedContinuation { continuation in
            sink.queue.async { precondition(!Thread.isMainThread);sink.consume(sample!);continuation.resume() }
        }
        let encodeMS=(ProcessInfo.processInfo.systemUptime-started)*1000
        guard let frame=cache.latest(token) else { throw RPCError("Capture pipeline did not produce a frame") }
        let image=Data(base64Encoded:frame.block["data"].string)!
        precondition(image.count<400_000 && NSImage(data:image) != nil && frame.block["mimeType"].string == "image/jpeg")
        try image.write(to:folder.appendingPathComponent("synthetic-frame.jpg"))
        let now=ProcessInfo.processInfo.systemUptime
        precondition(cache.latest(token,at:now+10) == nil,"Stale pixels escaped")
        cache.idle(token,at:now+10)
        precondition(cache.latest(token,at:now+11) != nil,"An unchanged live frame was incorrectly discarded")
        cache.invalidate(token);precondition(cache.latest(token) == nil,"Blank/suspended frame retained pixels")
        cache.put(frame,at:now)
        let replacement=UUID();cache.reset(replacement);cache.put(frame,at:now)
        precondition(cache.latest(replacement) == nil && cache.latest(token) == nil,"Late capture survived source revocation")
        var initiative=ClawdScreenInitiative()
        precondition(!initiative.take(frame,at:0,idle:false,enabled:true,interval:10))
        precondition(initiative.take(frame,at:0,idle:true,enabled:true,interval:10))
        precondition(!initiative.take(frame,at:100,idle:true,enabled:true,interval:10),"Static screen caused another model call")
        let changed=ClawdScreenFrames.Frame(generation:token,block:frame.block,capturedAt:frame.capturedAt,bytes:frame.bytes,digest:"changed")
        precondition(!initiative.take(changed,at:9,idle:true,enabled:true,interval:10))
        precondition(initiative.take(changed,at:10,idle:true,enabled:true,interval:10))
        initiative.leaveSpace();precondition(!initiative.take(frame,at:100,idle:true,enabled:true,interval:10))
        initiative.userSpoke();precondition(initiative.take(frame,at:100,idle:true,enabled:true,interval:10))
        precondition(CompanionDialogue.eventLabel(CompanionDialogue.screenObservation) == "共享画面更新")
        let share=ClawdScreenShare();share.beginCall();share.frames.reset(share.generation)
        share.frames.put(.init(generation:share.generation,block:frame.block,capturedAt:frame.capturedAt,bytes:frame.bytes,digest:frame.digest),at:now)
        precondition(share.observation == nil && share.metadata == .null,"Pixels without a picker selection escaped")
        share.endCall();precondition(!share.callActive && share.source == nil && share.observation == nil)
        var reads:[Double]=[]
        cache.reset(token);cache.put(frame,at:ProcessInfo.processInfo.systemUptime)
        // Repeated full-size encoding on a utility queue while the call actor
        // takes snapshots: acquisition must never await the encoder or timer.
        sink.queue.async { for _ in 0..<30 { _ = ClawdScreenOutput.jpeg(context.makeImage()!) } }
        var maxGap=0.0,last=ProcessInfo.processInfo.systemUptime
        for _ in 0..<100 {
            let start=ProcessInfo.processInfo.systemUptime;_ = cache.latest(token)
            reads.append((ProcessInfo.processInfo.systemUptime-start)*1000)
            try await Task.sleep(for:.milliseconds(5))
            let current=ProcessInfo.processInfo.systemUptime;maxGap=max(maxGap,current-last);last=current
        }
        let suite="plaude.screen-check."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdSounds=false
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("unused-index"))
        let call=ClawdCallController(store:store,preferences:prefs)
        let window=ClawdCallWindow(controller:call);window.show()
        window.window!.setContentSize(NSSize(width:360,height:420))
        try await Task.sleep(for:.milliseconds(600))
        func nodes(_ object:Any)->[NSObject] {
            guard let node=object as? NSObject else { return [] }
            let children=(node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren"):node.accessibilityAttributeValue(.children)) as? [Any]
            return [node]+(children ?? []).flatMap(nodes)
        }
        let tree=nodes(window.window!)
        let screen=tree.first { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == "clawd.call.screen-share" }
        precondition(screen != nil,"Native screen sharing control was not exposed")
        let view=window.window!.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
        let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("call-header.png"))
        window.close()
        let gallery=NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:250),styleMask:[.titled],backing:.buffered,defer:false)
        gallery.contentView=NSHostingView(rootView:HStack(spacing:4) {
            ForEach(ClawdScreenMotion.allCases,id:\.rawValue) { motion in
                let face=motion == .speaking ? "happy":motion == .focusing ? "curious":"neutral"
                VStack { OriginalClawdSVG(url:ClawdAssets.directory.appendingPathComponent(motion.asset),viewport:"-4 1 26 17",reduceMotion:false,face:face == "neutral" ? nil:ClawdAssets.directory.appendingPathComponent("clawd-call-face-\(face).svg"),expressive:true).frame(width:156,height:140);Text(motion.rawValue).font(Theme.sans(12)).foregroundStyle(Theme.secondary) }
            }
        }.padding(10).frame(width:1000,height:250).background(Theme.canvas))
        gallery.orderFront(nil);try await Task.sleep(for:.seconds(1))
        let galleryView=gallery.contentView!,galleryBitmap=galleryView.bitmapImageRepForCachingDisplay(in:galleryView.bounds)!
        galleryView.cacheDisplay(in:galleryView.bounds,to:galleryBitmap)
        try galleryBitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("screen-poses.png"))
        let gif=CGImageDestinationCreateWithURL(folder.appendingPathComponent("screen-poses.gif") as CFURL,UTType.gif.identifier as CFString,90,nil)!
        CGImageDestinationSetProperties(gif,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        for _ in 0..<90 {
            let bitmap=galleryView.bitmapImageRepForCachingDisplay(in:galleryView.bounds)!
            galleryView.cacheDisplay(in:galleryView.bounds,to:bitmap)
            CGImageDestinationAddImage(gif,bitmap.cgImage!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.1]] as CFDictionary)
            try await Task.sleep(for:.milliseconds(100))
        }
        precondition(CGImageDestinationFinalize(gif))
        var liveCapture=false,liveCaptureNote="Not offered without system consent"
        if #available(macOS 14.4,*) {
            // This API lists surfaces this process may already capture without
            // a TCC grant. Never enumerate or capture another app's windows.
            let content=try await SCShareableContent.currentProcess
            if #available(macOS 15.2,*) {
                for display in content.displays {
                    let filter=SCContentFilter(display:display,excludingWindows:[])
                    let selected=ClawdScreenShare.selection(for:filter)
                    precondition(selected.displayID == Int(display.displayID) && selected.captureBounds == CGDisplayBounds(display.displayID),"Display filter lost its exact selected monitor identity")
                }
            }
            if let own=content.windows.first(where:{$0.windowID == gallery.windowNumber}) {
                let filter=SCContentFilter(desktopIndependentWindow:own),frames=ClawdScreenFrames(),token=UUID()
                if #available(macOS 15.2,*) {
                    let selected=ClawdScreenShare.selection(for:filter)
                    precondition(selected.windowID == Int(own.windowID) && selected.captureBounds == own.frame,"Window filter lost its selected window geometry")
                }
                frames.reset(token)
                let output=ClawdScreenOutput(frames:frames,generation:token)
                let stream=SCStream(filter:filter,configuration:ClawdScreenShare.configuration(for:filter),delegate:nil)
                try stream.addStreamOutput(output,type:.screen,sampleHandlerQueue:output.queue)
                try await stream.startCapture()
                for _ in 0..<50 { if frames.latest(token) != nil { break };try await Task.sleep(for:.milliseconds(100)) }
                let captured=frames.latest(token)
                try await stream.stopCapture()
                guard let captured else { throw RPCError("The real selected own-window stream did not deliver pixels") }
                try Data(base64Encoded:captured.block["data"].string)!.write(to:folder.appendingPathComponent("own-window-capture.jpg"))
                liveCapture=true;liveCaptureNote="Own fixture window via real SCContentFilter/SCStream and production configuration/encoder; no other app captured"
            }
        }
        gallery.orderOut(nil)
        let result:[String:Any] = ["passed":true,"capture":"synthetic CVPixelBuffer through production SCStreamOutput encoder; no desktop captured","jpegBytes":image.count,"encodeMS":encodeMS,"snapshotReadP99MS":reads.sorted()[98],"maximumActorGapMS":maxGap*1000,"systemPickerExercised":false,"actualOwnWindowCaptured":liveCapture,"actualCaptureNote":liveCaptureNote,"frameRevocation":true,"staticScreenDedup":true,"quietUntilUser":true,"nativeHeaderAndSVGRendered":true]
        precondition(reads.max()!<10 && maxGap<0.2,"Screen encoding blocked call actor")
        let report=try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]);try report.write(to:folder.appendingPathComponent("native-check.json"));print(String(decoding:report,as:UTF8.self))
    }
}

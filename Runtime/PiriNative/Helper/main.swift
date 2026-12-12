// Adapted from Claudex Sources/NativeDesktopHelper/main.swift.
// Source SHA-256: 1f854e02f2bffe8540b117c07f65a66c6f93989aecbadf73348a164b67c87a5d
import AppKit
import ApplicationServices
import CoreGraphics
import CoreText
import Darwin
import Foundation
import ScreenCaptureKit
import Vision

private struct Failure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

// VNRequest.cancel is safe while perform runs. The lock makes timeout and
// completion a single winner, and prevents a late frame from resuming twice.
private final class TextRecognition: @unchecked Sendable {
    let request=VNRecognizeTextRequest()
    private let lock=NSLock()
    private var finished=false
    private let continuation:CheckedContinuation<([[String:Any]],Bool),Never>
    init(_ continuation:CheckedContinuation<([[String:Any]],Bool),Never>) { self.continuation=continuation }
    func finish(_ rows:[[String:Any]],timedOut:Bool=false) {
        lock.lock();defer{lock.unlock()}
        if !finished { finished=true;continuation.resume(returning:(rows,timedOut)) }
    }
}

/// LaunchServices and window-bound ScreenCaptureKit capture for the native host.
/// The host owns the model, session, approval and cancellation. Native keyboard
/// events are accepted only for the exact captured foreground window.
@main @MainActor enum NativeDesktopHelper {
    /// Keep observation rasters below the VLM's effective input size. Retina
    /// windows otherwise get resized a second time before coordinate reasoning.
    /// The exact delivered dimensions still travel in `imageScale`.
    private static let observationMaxLongEdge: CGFloat = 1280

    static func main() async {
        let requestStarted=ProcessInfo.processInfo.systemUptime
        var acceptedLaunch:[String:Any]?
        var keyboardRequest=false
        var keyboardMayHaveDelivered=false
        do {
            let data=FileHandle.standardInput.readDataToEndOfFile()
            guard data.count<65536,let request=try JSONSerialization.jsonObject(with:data) as? [String:Any],
                  let action=request["action"] as? String,["open","quit","activate","keyboard","capture","inspect","resolve"].contains(action) else { throw Failure("Invalid native desktop request") }
            keyboardRequest=action == "keyboard"
            // Piri can request an unannotated lossless frame for its existing OCR and grid.
            let rawImage = request["raw_image"] as? Bool == true
            let maximumEdge = request["max_edge"] as? Int ?? Int(observationMaxLongEdge)
            let captureScale = request["capture_scale"] as? Double ?? 1
            guard (1...1920).contains(maximumEdge), captureScale.isFinite,
                  captureScale > 0, captureScale <= 2 else { throw Failure("Invalid capture dimensions") }
            let started=ProcessInfo.processInfo.systemUptime
            if action == "quit" {
                let result = try await quit(request)
                try output(["ok":true,"data":result])
                return
            }
            let app=try resolve(request)
            if action == "resolve" {
                try output(["ok":true,"data":["app":displayName(app),"path":app.path,"bundle_id":Bundle(url:app)?.bundleIdentifier ?? "","category":Bundle(url:app)?.object(forInfoDictionaryKey:"LSApplicationCategoryType") as? String ?? ""]]);return
            }
            let running:NSRunningApplication
            if action == "open" {
                let config=NSWorkspace.OpenConfiguration();config.activates=true;config.addsToRecentItems=false
                running=try await NSWorkspace.shared.openApplication(at:app,configuration:config)
                acceptedLaunch=["app":running.localizedName ?? displayName(app),"path":app.path,
                    "bundle_id":running.bundleIdentifier ?? "","category":Bundle(url:app)?.object(forInfoDictionaryKey:"LSApplicationCategoryType") as? String ?? "","pid":Int(running.processIdentifier),
                    "process_start":processStart(running) ?? 0,"launch_accepted":true]
            } else {
                let requestedPID=request["pid"] as? Int
                let canonicalApp=absoluteBundle(app)
                guard let found=NSWorkspace.shared.runningApplications.first(where:{$0.bundleURL.map(absoluteBundle) == canonicalApp && !$0.isTerminated && (requestedPID == nil || Int($0.processIdentifier) == requestedPID)}) else { throw Failure("Requested application/process is not running; open the actual app first") }
                running=found
            }
            let pid=running.processIdentifier
            guard let birth=processStart(running) else { throw Failure("The target process identity is unavailable") }
            if let wanted=request["pid"] as? Int,wanted != Int(pid) { throw Failure("The target process changed; capture it again") }
            if let expected=request["process_start"] as? Double,expected != birth { throw Failure("The target process was replaced; capture it again") }
            let deadline=ProcessInfo.processInfo.systemUptime+(action == "open" ? 2.5:0)
            var selection=request
            if ["capture","inspect"].contains(action),let follow=request["follow_from"] as? [String:Any],
               let before=follow["top_window_id"] as? Int,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
               let top=try targetWindow(pid:pid,request:[:]),let topID=top[kCGWindowNumber as String] as? Int,
               topID != before {
                // Follow a real foreground window transition caused by input.
                // An already-open player above a background main window is
                // not evidence that this action navigated into that player.
                selection["window_id"]=topID
            }
            var window=try targetWindow(pid:pid,request:selection)
            while window == nil && action == "open" && ProcessInfo.processInfo.systemUptime<deadline {
                try await Task.sleep(for:.milliseconds(25));window=try targetWindow(pid:pid,request:request)
            }
            guard var window else { throw Failure("Application has no visible normal window yet; do not repeat an already accepted launch") }
            var wid=window[kCGWindowNumber as String] as! Int
            var rect=CGRect(dictionaryRepresentation:window[kCGWindowBounds as String] as! CFDictionary)!
            if keyboardRequest {
                guard let expected=request["expected_bounds"] as? [String:Double],
                      expected["x"] == rect.minX,expected["y"] == rect.minY,
                      expected["width"] == rect.width,expected["height"] == rect.height else {
                    throw Failure("Keyboard target moved since capture; no input delivered")
                }
            }
            if rawImage, let expected=request["expected_bounds"] as? [String:Double] {
                guard expected["x"] == rect.minX, expected["y"] == rect.minY,
                      expected["width"] == rect.width, expected["height"] == rect.height else {
                    throw Failure("The target window moved before capture; observe it again")
                }
            }
            if action == "activate" || action == "open" {
                running.activate(options:[])
                if action == "activate" { try raiseWindow(pid:pid,window:window,rect:rect) }
                let activationDeadline=ProcessInfo.processInfo.systemUptime+0.6
                while ProcessInfo.processInfo.systemUptime<activationDeadline {
                    if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                       try targetWindow(pid:pid,request:[:])?[kCGWindowNumber as String] as? Int == wid { break }
                    try await Task.sleep(for:.milliseconds(10))
                }
            }
            var captured:CGImage?
            var deliveredScaleX:Double=1.0
            var deliveredScaleY:Double=1.0
            let began=ProcessInfo.processInfo.systemUptime
            if action == "capture" || (action == "open" && request["capture"] as? Bool == true) {
                // Launch once. Only read-only frames are retried while the new
                // window animates/resizes; no input can use unstable geometry.
                while true {
                    let content=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
                    guard let target=content.windows.first(where:{$0.windowID == UInt32(wid) && $0.owningApplication?.processID == pid}) else { throw Failure("The exact target window disappeared before capture") }
                    let filter=SCContentFilter(desktopIndependentWindow:target)
                    // The input surface must map 1:1 onto the window's logical
                    // bounds, so the pixel->global mapping in orb_computer stays
                    // exact. We request a fixed logical size (never upscaled) and
                    // record the true delivered raster width/height, so the
                    // caller can derive the exact scale instead of assuming it.
                    let factor=min(captureScale,CGFloat(maximumEdge)/max(rect.width,rect.height))
                    let config=SCStreamConfiguration();config.width=max(1,Int((rect.width*factor).rounded()));config.height=max(1,Int((rect.height*factor).rounded()))
                    config.showsCursor=false;config.capturesAudio=false;config.ignoreShadowsSingleWindow=true
                    if rawImage {
                        config.ignoreGlobalClipSingleWindow = true
                        config.scalesToFit = true
                        config.preservesAspectRatio = false
                    }
                    // SCK includes child windows by default. The system's
                    // sharing badge (or an app panel outside the window) can
                    // expand that composition, which SCK then fits into our
                    // requested size. Its pixels no longer map to `rect`.
                    // Capture only the exact input surface; a child dialog
                    // must be observed/targeted as its own window.
                    if #available(macOS 14.2, *) { config.includeChildWindows=false }
                    let image=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
                    // The delivered raster's actual dimensions are the single
                    // source of truth for the pixel->point scale. Report them
                    // exactly so a Retina backing or a shared-window crop can
                    // never silently desynchronise the click mapping.
                    deliveredScaleX = Double(image.width) / max(1, rect.width)
                    deliveredScaleY = Double(image.height) / max(1, rect.height)
                    guard sameProcess(pid:pid,started:birth) else { throw Failure("The target process was replaced during capture") }
                    if let current=try targetWindow(pid:pid,request:["window_id":wid]),
                       let now=CGRect(dictionaryRepresentation:current[kCGWindowBounds as String] as! CFDictionary),now == rect {
                        captured=image;break
                    }
                    guard action == "open",ProcessInfo.processInfo.systemUptime<deadline,
                          let current=try targetWindow(pid:pid,request:request),
                          let now=CGRect(dictionaryRepresentation:current[kCGWindowBounds as String] as! CFDictionary) else { throw Failure("The target window moved during capture; observe it again") }
                    wid=current[kCGWindowNumber as String] as! Int;rect=now;window=current
                }
            }
            let topWindow=try targetWindow(pid:pid,request:[:])
            let foreground=NSWorkspace.shared.frontmostApplication?.processIdentifier == pid && topWindow?[kCGWindowNumber as String] as? Int == wid
            let targetCheckedAt=ProcessInfo.processInfo.systemUptime
            if keyboardRequest {
                guard foreground,let topWindow,
                      let topBounds=topWindow[kCGWindowBounds as String] as? NSDictionary,
                      CGRect(dictionaryRepresentation:topBounds) == rect else {
                    throw Failure("Keyboard target changed before dispatch; no input delivered")
                }
                // Any failure once the dispatch begins can mean partial input.
                keyboardMayHaveDelivered=true
                try await keyboard(request,pid:pid,started:birth,windowID:wid,rect:rect)
            }
            var result:[String:Any]=["app":running.localizedName ?? displayName(app),"bundle_id":running.bundleIdentifier ?? "", "category":Bundle(url:app)?.object(forInfoDictionaryKey:"LSApplicationCategoryType") as? String ?? "", "path":app.path,
                "pid":Int(pid),"window_id":wid,"title":window[kCGWindowName as String] as? String ?? "",
                "bounds":["x":rect.minX,"y":rect.minY,"width":rect.width,"height":rect.height],
                "foreground":foreground,
                "frontmost_pid":Int(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0),
                "process_start":birth]
            result["top_window_id"]=topWindow?[kCGWindowNumber as String]
            if keyboardRequest {
                result["keyboard_target_ms"]=(targetCheckedAt-started)*1000
                result["keyboard_input_ms"]=(ProcessInfo.processInfo.systemUptime-targetCheckedAt)*1000
            }
            if let image=captured {
                let raster = NSBitmapImageRep(cgImage:rawImage ? image : coordinateGrid(image))
                let encoded = rawImage
                    ? raster.representation(using: .png, properties: [:])
                    : raster.representation(using: .jpeg, properties: [.compressionFactor:0.82])
                guard let encoded else { throw Failure("Native target image encoding failed") }
                guard sameProcess(pid:pid,started:birth),
                      let current=try targetWindow(pid:pid,request:["window_id":wid]),
                      let now=CGRect(dictionaryRepresentation:current[kCGWindowBounds as String] as! CFDictionary),now == rect else { throw Failure("The target window moved during capture; observe it again") }
                result["image"]=["data":encoded.base64EncodedString(),"mediaType":rawImage ? "image/png" : "image/jpeg","width":image.width,"height":image.height]
                // Exact delivered pixel scale per axis. The mapping layer uses
                // this instead of guessing; it is 1.0 when the raster maps 1:1
                // onto the window points, and differs on Retina / shared-window
                // crops where a naive width/width ratio would silently drift.
                result["imageScale"]=["x":deliveredScaleX,"y":deliveredScaleY]
                result["observationMaxLongEdge"]=maximumEdge
                result["capture_ms"]=(ProcessInfo.processInfo.systemUptime-began)*1000
                if request["recognize_text"] as? Bool == true {
                    let ocrStarted=ProcessInfo.processInfo.systemUptime
                    let (regions,timedOut)=await recognize(image)
                    result["text_regions"]=regions
                    result["ocr_status"]=timedOut ? "timed_out":"completed"
                    result["ocr_ms"]=(ProcessInfo.processInfo.systemUptime-ocrStarted)*1000
                    // OCR can suspend for its entire budget. Reject a frame
                    // whose target changed while its text anchors were read.
                    guard sameProcess(pid:pid,started:birth),
                          let current=try targetWindow(pid:pid,request:["window_id":wid]),
                          let now=CGRect(dictionaryRepresentation:current[kCGWindowBounds as String] as! CFDictionary),now == rect else { throw Failure("The target window moved during text recognition; observe it again") }
                }
            }
            result["elapsed_ms"]=(ProcessInfo.processInfo.systemUptime-started)*1000
            if action == "open" { result["launch_accepted"]=true;result["observation_ready"]=true }
            try output(["ok":true,"data":result])
        } catch {
            if var accepted=acceptedLaunch {
                accepted["observation_ready"]=false;accepted["observation_error"]=error.localizedDescription
                accepted["elapsed_ms"]=(ProcessInfo.processInfo.systemUptime-requestStarted)*1000
                try? output(["ok":true,"data":accepted]);return
            }
            var result:[String:Any]=["ok":false,"error":error.localizedDescription]
            if keyboardRequest && !keyboardMayHaveDelivered { result["delivery"]="not_delivered" }
            try? output(result)
            exit(1)
        }
    }
    static func output(_ value:[String:Any]) throws {
        let data=try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys]);FileHandle.standardOutput.write(data)
    }
    static func processStart(_ app: NSRunningApplication) -> Double? {
        if let launchDate = app.launchDate { return launchDate.timeIntervalSince1970 }
        // A matching kernel PID and start time still identify apps omitted by LaunchServices.
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let pid = app.processIdentifier
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_start_tvsec != 0 else { return nil }
        return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
    }
    static func sameProcess(pid: pid_t, started: Double) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
        return processStart(app) == started
    }
    static func keyboard(_ request:[String:Any],pid:pid_t,started:Double,windowID:Int,rect:CGRect) async throws {
        guard AXIsProcessTrusted(),let source=CGEventSource(stateID:.hidSystemState) else { throw Failure("Native keyboard Accessibility permission is unavailable") }
        func checkTarget() throws {
            guard sameProcess(pid:pid,started:started),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let window=try targetWindow(pid:pid,request:[:]),
                  window[kCGWindowNumber as String] as? Int == windowID,
                  let bounds=window[kCGWindowBounds as String] as? NSDictionary,
                  CGRect(dictionaryRepresentation:bounds) == rect else {
                throw Failure("Keyboard target changed during dispatch; input may be partial")
            }
        }
        func post(_ code:CGKeyCode,_ down:Bool,_ flags:CGEventFlags=[]) throws {
            guard let event=CGEvent(keyboardEventSource:source,virtualKey:code,keyDown:down) else { throw Failure("Native keyboard event could not be created") }
            event.flags=flags;event.postToPid(pid)
        }
        func tap(_ code:CGKeyCode,_ flags:CGEventFlags=[]) async throws {
            try post(code,true,flags);try post(code,false,flags)
            // Event spacing lets the target consume each key pair. There is
            // no clipboard restoration race or model/UI waiting timer.
            try await Task.sleep(for:.milliseconds(8))
        }
        if request["kind"] as? String == "type" {
            guard let text=request["text"] as? String,text.utf8.count<=40000 else { throw Failure("Invalid native text input") }
            guard let point=request["point"] as? [Double],point.count == 2,rect.contains(CGPoint(x:point[0],y:point[1])) else { throw Failure("Native field position is outside its captured window") }
            let location=CGPoint(x:point[0],y:point[1])
            for kind in [CGEventType.mouseMoved,.leftMouseDown,.leftMouseUp] {
                guard let event=CGEvent(mouseEventSource:source,mouseType:kind,mouseCursorPosition:location,mouseButton:.left) else { throw Failure("Native field click could not be created") }
                event.setIntegerValueField(.mouseEventClickState,value:1);event.post(tap:.cghidEventTap)
            }
            try await Task.sleep(for:.milliseconds(16))
            try checkTarget()
            if request["replace"] as? Bool == true {
                try await tap(0,.maskCommand)
                if text.isEmpty { try await tap(51) }
            }
            let units=Array(text.utf16)
            var offset=0
            while offset<units.count {
                try checkTarget()
                var end=min(offset+16,units.count)
                if end<units.count,(0xD800...0xDBFF).contains(units[end-1]) { end-=1 }
                let part=Array(units[offset..<end])
                for down in [true,false] {
                    guard let event=CGEvent(keyboardEventSource:source,virtualKey:0,keyDown:down) else { throw Failure("Native text event could not be created") }
                    event.flags=[];event.keyboardSetUnicodeString(stringLength:part.count,unicodeString:part);event.postToPid(pid)
                }
                try await Task.sleep(for:.milliseconds(8));offset=end
            }
            if request["submit"] as? Bool == true { try checkTarget();try await tap(36) }
        } else if request["kind"] as? String == "key" {
            guard let raw=request["keys"] as? [String],!raw.isEmpty,raw.count<=8 else { throw Failure("Invalid native key chord") }
            let keys=raw.map{folded($0)},codes:[String:CGKeyCode]=[
                "a":0,"s":1,"d":2,"f":3,"h":4,"g":5,"z":6,"x":7,"c":8,"v":9,"b":11,"q":12,"w":13,"e":14,"r":15,"y":16,"t":17,
                "1":18,"2":19,"3":20,"4":21,"6":22,"5":23,"equal":24,"=":24,"9":25,"7":26,"minus":27,"-":27,"8":28,"0":29,
                "]":30,"o":31,"u":32,"[":33,"i":34,"p":35,"enter":36,"return":36,"l":37,"j":38,"quote":39,"'":39,"k":40,";":41,"\\":42,",":43,"/":44,"n":45,"m":46,".":47,
                "tab":48,"space":49,"`":50,"backspace":51,"delete":117,"escape":53,"esc":53,"capslock":57,
                "f17":64,"f18":79,"f19":80,"f20":90,"f5":96,"f6":97,"f7":98,"f3":99,"f8":100,"f9":101,"f11":103,"f13":105,"f16":106,"f14":107,"f10":109,"f12":111,"f15":113,
                "home":115,"pageup":116,"f4":118,"end":119,"f2":120,"pagedown":121,"f1":122,"left":123,"right":124,"down":125,"up":126]
            let modifiers:[String:CGEventFlags]=["cmd":.maskCommand,"command":.maskCommand,"meta":.maskCommand,"win":.maskCommand,"windows":.maskCommand,"super":.maskCommand,"shift":.maskShift,"alt":.maskAlternate,"option":.maskAlternate,"control":.maskControl,"ctrl":.maskControl,"fn":.maskSecondaryFn]
            guard keys.allSatisfy({codes[$0] != nil || modifiers[$0] != nil}) else { throw Failure("Unsupported native key name") }
            let flags=keys.reduce(CGEventFlags()){ $0.union(modifiers[$1] ?? []) }
            guard !(flags.contains(.maskCommand) && flags.contains(.maskShift) && keys.contains(where:{["3","4","5"].contains($0)})) else { throw Failure("System screenshot shortcuts are forbidden") }
            for name in keys { if let code=codes[name] { try checkTarget();try await tap(code,flags) } }
        } else { throw Failure("Invalid native keyboard action") }
    }
    static func raiseWindow(pid:pid_t,window:[String:Any],rect:CGRect) throws {
        // Public AX attributes identify the same normal CG window. Never pick
        // the first AX window: player/main windows can share identical bounds.
        let app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.2)
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(app,kAXWindowsAttribute as CFString,&value) == .success,
              let windows=value as? [AXUIElement] else { throw Failure("The target window cannot be raised through Accessibility") }
        let title=window[kCGWindowName as String] as? String ?? ""
        let matches=windows.filter { element in
            var position:CFTypeRef?,size:CFTypeRef?,name:CFTypeRef?
            guard AXUIElementCopyAttributeValue(element,kAXPositionAttribute as CFString,&position) == .success,
                  AXUIElementCopyAttributeValue(element,kAXSizeAttribute as CFString,&size) == .success,
                  let position,let size,CFGetTypeID(position) == AXValueGetTypeID(),CFGetTypeID(size) == AXValueGetTypeID() else { return false }
            var point=CGPoint.zero,extent=CGSize.zero
            AXValueGetValue(position as! AXValue,.cgPoint,&point);AXValueGetValue(size as! AXValue,.cgSize,&extent)
            AXUIElementCopyAttributeValue(element,kAXTitleAttribute as CFString,&name)
            return abs(point.x-rect.minX)<2 && abs(point.y-rect.minY)<2 && abs(extent.width-rect.width)<2 && abs(extent.height-rect.height)<2 && (title.isEmpty || name as? String == title)
        }
        guard matches.count == 1 else { throw Failure("The exact window is ambiguous or moved; capture and select its current window ID") }
        guard AXUIElementPerformAction(matches[0],kAXRaiseAction as CFString) == .success else { throw Failure("The target application refused to raise its exact window") }
    }
    static func coordinateGrid(_ image:CGImage) -> CGImage {
        let w=image.width,h=image.height
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        ctx.setStrokeColor(CGColor(gray:1,alpha:0.17));ctx.setLineWidth(0.5)
        for x in stride(from:0,to:w,by:200) { ctx.move(to:CGPoint(x:x,y:0));ctx.addLine(to:CGPoint(x:x,y:h)) }
        for y in stride(from:0,to:h,by:100) { ctx.move(to:CGPoint(x:0,y:h-y));ctx.addLine(to:CGPoint(x:w,y:h-y)) }
        ctx.strokePath()
        for y in stride(from:100,to:h,by:100) {
            for x in stride(from:0,to:w,by:200) {
                let text=NSAttributedString(string:"\(x),\(y)",attributes:[.font:NSFont.monospacedSystemFont(ofSize:10,weight:.medium),.foregroundColor:NSColor.white])
                let line=CTLineCreateWithAttributedString(text),width=CTLineGetTypographicBounds(line,nil,nil,nil)
                ctx.setFillColor(CGColor(gray:0,alpha:0.65));ctx.fill(CGRect(x:x+2,y:h-y-13,width:Int(width)+5,height:12))
                ctx.textPosition=CGPoint(x:x+4,y:h-y-10);CTLineDraw(line,ctx)
            }
        }
        return ctx.makeImage() ?? image
    }
    // Text anchors are optional. Keep the usable screenshot independent of
    // Vision's cold model load, and report a timeout separately from no text.
    nonisolated static func recognize(_ image:CGImage) async -> ([[String:Any]],Bool) {
        return await withCheckedContinuation { continuation in
            let job=TextRecognition(continuation)
            job.request.recognitionLevel = .accurate
            job.request.recognitionLanguages=["zh-Hans","en-US"];job.request.usesLanguageCorrection=false
            DispatchQueue.global(qos:.userInitiated).async {
                try? VNImageRequestHandler(cgImage:image).perform([job.request])
                job.finish((job.request.results ?? []).compactMap { observation -> [String:Any]? in
                    guard let candidate=observation.topCandidates(1).first,candidate.confidence>=0.6,candidate.string.count>1 else { return nil }
                    let b=observation.boundingBox
                    return ["text":String(candidate.string.prefix(120)),"bounds":[b.minX*Double(image.width),(1-b.maxY)*Double(image.height),b.width*Double(image.width),b.height*Double(image.height)]]
                }.prefix(100).map{$0})
            }
            DispatchQueue.global(qos:.userInitiated).asyncAfter(deadline:.now()+0.3) {
                job.finish([],timedOut:true);job.request.cancel()
            }
        }
    }
    static func folded(_ text:String)->String {
        text.folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX")).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func displayName(_ url:URL)->String {
        let bundle=Bundle(url:url)
        return bundle?.localizedInfoDictionary?["CFBundleDisplayName"] as? String ?? bundle?.localizedInfoDictionary?["CFBundleName"] as? String ?? bundle?.infoDictionary?["CFBundleName"] as? String ?? url.deletingPathExtension().lastPathComponent
    }
    static func bundleNames(_ url: URL, runningNames: [String] = []) -> [String] {
        let bundle = Bundle(url: url), info = bundle?.infoDictionary ?? [:], local = bundle?.localizedInfoDictionary ?? [:]
        let file = FileManager.default.displayName(atPath: url.path)
        let nameKeys = ["CFBundleName", "CFBundleDisplayName"]
        var translations: [String] = []
        // The helper's own locale may differ from the user's app name.
        for language in bundle?.localizations ?? [] {
            guard let path = bundle?.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil, localization: language),
                  let data = try? Data(contentsOf: path), data.count <= 262144,
                  let dictionary = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { continue }
            translations += nameKeys.compactMap { dictionary[$0] as? String }
        }
        let filenames = [url.lastPathComponent, url.deletingPathExtension().lastPathComponent,
                         displayName(url), file, (file as NSString).deletingPathExtension]
        return (filenames + runningNames + (nameKeys + ["CFBundleExecutable", "CFBundleIdentifier"]).compactMap { info[$0] as? String }
                + nameKeys.compactMap { local[$0] as? String } + translations).map(folded)
    }

    static func absoluteBundle(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath() }

    static func quit(_ request: [String: Any]) async throws -> [String: Any] {
        let started = ProcessInfo.processInfo.systemUptime
        let namedApp = (request["app"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = (request["bundle_id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !namedApp.isEmpty || !bundleID.isEmpty, namedApp.utf8.count < 1024, bundleID.utf8.count < 256,
              !namedApp.contains("\0"), !bundleID.contains("\0") else { throw Failure("Name the actual desktop app or bundle ID to quit") }
        let expectedPID = (request["pid"] as? Int).flatMap(pid_t.init(exactly:))
        let expectedStart = request["process_start"] as? Double
        if request["pid"] != nil && (expectedPID ?? 0) <= 0
            || request["process_start"] != nil && !(expectedStart.map { $0.isFinite && $0 > 0 } ?? false) {
            throw Failure("Invalid quit process identity")
        }

        let tracked = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }
        let query = folded(namedApp)
        // The common running-app path avoids enumerating installed folders or
        // indexing the translations of unrelated bundles.
        var candidates = Set(tracked.compactMap { app -> URL? in
            guard let url = app.bundleURL else { return nil }
            if !bundleID.isEmpty {
                return app.bundleIdentifier.map(folded) == folded(bundleID) ? absoluteBundle(url) : nil
            }
            if namedApp.hasPrefix("/") {
                return absoluteBundle(URL(fileURLWithPath: namedApp)) == absoluteBundle(url) ? absoluteBundle(url) : nil
            }
            let aliases = [app.localizedName, app.bundleIdentifier, app.executableURL?.lastPathComponent,
                           url.lastPathComponent, url.deletingPathExtension().lastPathComponent]
            return aliases.compactMap { $0 }.map(folded).contains(query) ? absoluteBundle(url) : nil
        })
        if !bundleID.isEmpty && !namedApp.isEmpty {
            candidates = candidates.filter { url in
                if namedApp.hasPrefix("/") { return absoluteBundle(URL(fileURLWithPath: namedApp)) == url }
                return query == folded(bundleID) || bundleNames(url, runningNames:
                    tracked.filter { $0.bundleURL.map(absoluteBundle) == url }.compactMap(\.localizedName)).contains(query)
            }
        }
        guard candidates.count <= 1 else { throw Failure("Several running desktop apps match this name; specify the exact application bundle") }
        let url: URL
        if let running = candidates.first { url = running }
        else {
            // This fallback distinguishes a stopped app from an unknown name.
            // The ordinary launch resolver can accept unique partial aliases;
            // quitting additionally requires an exact name, bundle ID or path.
            var selector: [String: Any] = ["app":namedApp.isEmpty ? bundleID : namedApp]
            if !bundleID.isEmpty { selector["bundle_id"] = bundleID }
            url = absoluteBundle(try resolve(selector))
            if !namedApp.isEmpty && !namedApp.hasPrefix("/") && !bundleNames(url).contains(query) {
                throw Failure("Quit requires the exact desktop application name, bundle ID or path")
            }
        }
        let actualBundleID = Bundle(url: url)?.bundleIdentifier ?? ""
        guard !actualBundleID.isEmpty, !url.path.hasPrefix("/System/Library/"), !url.path.contains(".app/Contents/"),
              !["local.claudex.native", "local.plaude.native", "app.plaude.community", "local.piri.assistant"].contains(folded(actualBundleID)) else {
            throw Failure("This system or host application is protected from quit")
        }
        var result: [String: Any] = ["app":displayName(url), "bundle_id":actualBundleID, "path":url.path]
        func finish(_ state: String, accepted: Bool) -> [String: Any] {
            result["quit_state"] = state
            result["quit_accepted"] = accepted
            result["elapsed_ms"] = (ProcessInfo.processInfo.systemUptime-started)*1000
            return result
        }
        func liveMatches() -> [NSRunningApplication] {
            NSWorkspace.shared.runningApplications.filter {
                !$0.isTerminated && $0.bundleURL.map(absoluteBundle) == url
            }
        }
        let matches = liveMatches()
        guard matches.count <= 1 else { throw Failure("Several instances of the target desktop app are running; no quit was sent") }
        guard let running = matches.first else {
            guard expectedPID == nil && expectedStart == nil else { throw Failure("The requested process identity is no longer running") }
            return finish("already_exited", accepted: false)
        }
        let pid = running.processIdentifier
        guard running.activationPolicy != .prohibited, pid != ProcessInfo.processInfo.processIdentifier,
              let birth = running.launchDate?.timeIntervalSince1970, birth > 0 else {
            throw Failure("The running app has no eligible process identity; no quit was sent")
        }
        guard (expectedPID == nil || expectedPID == pid), (expectedStart == nil || expectedStart == birth) else {
            throw Failure("The target process changed; no quit was sent")
        }
        func currentInstance() -> NSRunningApplication? {
            guard let process = NSRunningApplication(processIdentifier: pid), !process.isTerminated,
                  process.bundleURL.map(absoluteBundle) == url,
                  process.launchDate?.timeIntervalSince1970 == birth else { return nil }
            return process
        }
        guard let process = currentInstance() else {
            if expectedPID == nil && expectedStart == nil && liveMatches().isEmpty { return finish("already_exited", accepted: false) }
            throw Failure("The target process ended or was replaced before quit")
        }
        result["pid"] = Int(pid)
        result["process_start"] = birth
        guard process.terminate() else {
            if process.isTerminated && liveMatches().isEmpty { return finish("already_exited", accepted: false) }
            throw Failure("macOS did not accept the normal quit request")
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 1.2
        while !process.isTerminated && ProcessInfo.processInfo.systemUptime < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        return finish(process.isTerminated && liveMatches().isEmpty ? "terminated" : "quit_pending", accepted: true)
    }

    static func resolve(_ request:[String:Any]) throws -> URL {
        if let bundle=request["bundle_id"] as? String {
            guard let bound=NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundle) else { throw Failure("Requested bundle ID is not installed") }
            if let app=request["app"] as? String,app != bundle {
                let named=try resolve(request.filter{$0.key != "bundle_id"})
                guard absoluteBundle(named) == absoluteBundle(bound) else { throw Failure("Application name and bundle ID identify different apps") }
            }
            return absoluteBundle(bound)
        }
        if let pid=request["pid"] as? Int,let app=NSRunningApplication(processIdentifier:pid_t(pid)),let url=app.bundleURL {
            let canonical=absoluteBundle(url)
            // An explicit app must identify this process too; PID never widens a target.
            if let query=request["app"] as? String,!query.isEmpty {
                let aliases=[app.localizedName,app.bundleIdentifier,app.executableURL?.lastPathComponent,url.path,canonical.path,url.lastPathComponent,url.deletingPathExtension().lastPathComponent].compactMap{$0}.map(folded)
                if aliases.contains(folded(query)) { return canonical }
                let withoutPID=request.filter{$0.key != "pid"}
                guard absoluteBundle(try resolve(withoutPID)) == canonical else { throw Failure("Requested app and PID do not identify the same application") }
            }
            return canonical
        }
        guard let raw=request["app"] as? String,!raw.isEmpty,raw.utf8.count<1024,!raw.contains("\0") else { throw Failure("Name the actual desktop app or bundle ID") }
        let query=folded(raw)
        if raw.hasPrefix("/") {
            let url=absoluteBundle(URL(fileURLWithPath:raw))
            guard url.pathExtension == "app",Bundle(url:url)?.executableURL != nil else { throw Failure("Requested path is not an installed application bundle") };return url
        }
        if let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:raw) { return absoluteBundle(url) }
        let runningApps=NSWorkspace.shared.runningApplications
        var candidates=Set<URL>()
        for app in runningApps where app.activationPolicy != .prohibited {
            if let url=app.bundleURL,!url.path.contains(".app/Contents/") { candidates.insert(absoluteBundle(url)) }
        }
        let roots=["/Applications","/System/Applications","/System/Applications/Utilities",NSHomeDirectory()+"/Applications"]
        for root in roots {
            for url in (try? FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:root),includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])) ?? [] where url.pathExtension == "app" { candidates.insert(absoluteBundle(url)) }
        }
        // Index each bundle once; a partial-name lookup must not re-read all
        // localization files or repeatedly enumerate every running process.
        let index = candidates.map { url in
            (url:url, names:bundleNames(url, runningNames:runningApps.filter { $0.bundleURL.map(absoluteBundle) == url }.compactMap(\.localizedName)))
        }
        let exact=index.filter{$0.names.contains(query)}.map(\.url)
        if exact.count == 1 { return exact.first! }
        let partial=exact.isEmpty ? index.filter{$0.names.contains(where:{$0.contains(query)})}.map(\.url):exact
        if partial.count == 1 { return partial.first! }
        if partial.count>1 { throw Failure("Ambiguous application name: "+partial.map(displayName).sorted().joined(separator:", ")) }
        throw Failure("No installed application matches "+raw)
    }
    static func targetWindow(pid:pid_t,request:[String:Any]) throws -> [String:Any]? {
        guard let windows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { throw Failure("Native window list is unavailable") }
        return windows.first { row in
            guard row[kCGWindowOwnerPID as String] as? Int == Int(pid),row[kCGWindowLayer as String] as? Int == 0,
                  let raw=row[kCGWindowBounds as String] as? NSDictionary,let rect=CGRect(dictionaryRepresentation:raw),rect.width>60,rect.height>60 else { return false }
            return request["window_id"] as? Int == nil || row[kCGWindowNumber as String] as? Int == request["window_id"] as? Int
        }
    }
}

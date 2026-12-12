import AppKit
import Darwin
import ScreenCaptureKit
import SwiftUI
import PiKit

struct ClawdCapturedContext {
    let file: Attachment
    let metadata: JSON
}

/// One user-triggered frame; coordinates and window identity travel together.
/// Continuous sharing continues to belong to ClawdScreenShare.
@MainActor final class ClawdDesktopObservation {
    private var directoryEvents: DispatchSourceFileSystemObject?
    private var fallbackTimer: Timer?
    private var activeTimer: Timer?
    private var lastNonce = ""
    private var lastPointer = ""
    private var lastWardrobeNonce = ""
    private var cloak: [(NSWindow, Bool, NSWindow.SharingType)] = []
    private var captureHidden: [(NSWindow, CGFloat)] = []
    private var frame: NSPanel?
    var windows: (() -> [NSWindow])?
    var accepts: ((JSON) -> Bool)?
    var applyWardrobe: ((JSON) -> (status: String, outfit: ClawdCallOutfit?))?
    var showFrame: (() -> Bool)?
    var accentSkin: (() -> ClawdProviderSkin)?
    var onPointer: ((JSON) -> Void)?
    var mouseEventsOnRestore: ((NSWindow, Bool) -> Bool)?
    func isCloaked(_ window: NSWindow) -> Bool { cloak.contains { $0.0 === window } }
    private let token: String
    private var path: URL { Self.channelPath(token: token) }
    static func channelPath(token: String) -> URL {
        PiRuntime.root.appendingPathComponent("state/plaude-desktop/control-" + token, isDirectory: true)
            .appendingPathComponent("event.json")
    }
    init(token: String) {
        self.token=token
        observeDirectory()
    }
    private func observeDirectory() {
        let directory=path.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let fd=open(directory.path,O_EVTONLY|O_CLOEXEC)
        guard fd >= 0 else {
            fallbackTimer=Timer.scheduledTimer(withTimeInterval:0.04,repeats:true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.pollWardrobe()
                    self?.poll(refreshFrame:true)
                }
            }
            return
        }
        // The publisher replaces event.json atomically. Watch its directory so
        // the next rename still wakes us after the previous file is retired.
        let source=DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.delete,.rename,.revoke],queue:.main)
        source.setCancelHandler { _ = close(fd) }
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.directoryChanged() }
        }
        directoryEvents=source
        source.resume()
    }
    private func directoryChanged() {
        if let changes=directoryEvents?.data, !changes.intersection([.delete,.rename,.revoke]).isEmpty {
            directoryEvents?.cancel()
            directoryEvents=nil
            observeDirectory()
        }
        pollWardrobe()
        poll(refreshFrame:false)
    }
    private func pollWardrobe() {
        let request = path.deletingLastPathComponent().appendingPathComponent("wardrobe.json")
        guard let applyWardrobe,
              let data = try? Data(contentsOf: request), data.count < 2000,
              let event = try? JSONDecoder().decode(JSON.self, from: data), event["token"].string == token,
              Date.now.timeIntervalSince1970 - event["at"].doubleValue >= -0.2,
              Date.now.timeIntervalSince1970 - event["at"].doubleValue < 1.5 else { return }
        let nonce = event["nonce"].string
        guard nonce.count == 32, nonce != lastWardrobeNonce else { return }
        lastWardrobeNonce = nonce
        let outcome = applyWardrobe(event)
        var receipt: [String: JSON] = ["nonce": .string(nonce), "lifetime": event["lifetime"],
                                       "status": .string(outcome.status)]
        if let outfit = outcome.outfit { receipt["outfit"] = .string(outfit.rawValue) }
        if let bytes = try? JSONEncoder().encode(JSON.object(receipt)) {
            try? bytes.write(to: request.deletingPathExtension().appendingPathExtension("ack"), options: .atomic)
        }
    }
    static func frontWindow(_ pid: pid_t?, windowID:Int? = nil) -> [String: Any]? {
        guard let pid, pid != getpid(), let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else { return nil }
        return rows.first { row in
            guard (row[kCGWindowOwnerPID as String] as? Int) == Int(pid), (row[kCGWindowLayer as String] as? Int) == 0,
                  let bounds=row[kCGWindowBounds as String] as? NSDictionary,
                  let rect=CGRect(dictionaryRepresentation:bounds),rect.width>24,rect.height>24 else { return false }
            return windowID == nil || (row[kCGWindowNumber as String] as? Int) == windowID
        }
    }
    static func metadata(pid: pid_t?, bounds: CGRect, image: CGImage, region: CGRect? = nil, windowID:Int? = nil) -> JSON {
        guard let pid, let window=frontWindow(pid,windowID:windowID),let id=window[kCGWindowNumber as String] as? Int else { return .null }
        let app=NSRunningApplication(processIdentifier:pid)?.localizedName ?? ""
        func rect(_ value: CGRect) -> JSON { .object(["x":.number(value.minX),"y":.number(value.minY),"width":.number(value.width),"height":.number(value.height)]) }
        var facts: [String:JSON] = ["pid":.number(Double(pid)),"windowID":.number(Double(id)),"app":.string(app),"bounds":rect(bounds),"width":.number(Double(image.width)),"height":.number(Double(image.height)),"scale":.number(Double(image.width)/max(1,bounds.width)),"capturedAt":.number(Date.now.timeIntervalSince1970),"generation":.string(UUID().uuidString)]
        facts["boundsSpace"] = .string("quartz-points")
        if let region { facts["region"]=rect(region);facts["regionSpace"] = .string("image-pixels") }
        return .object(facts)
    }
    static func capture(pid: pid_t?) async throws -> ClawdCapturedContext {
        guard let info=frontWindow(pid),let raw=info[kCGWindowBounds as String] as? NSDictionary,
              let rect=CGRect(dictionaryRepresentation:raw), let pid else { throw RPCError("没有可附带的外部应用窗口") }
        let content=try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        try Task.checkCancellation()
        guard let display=content.displays.max(by:{ $0.frame.intersection(rect).area < $1.frame.intersection(rect).area }),display.frame.intersects(rect) else { throw RPCError("当前窗口不在可用屏幕上") }
        let filter=SCContentFilter(display:display,excludingApplications:content.applications.filter{$0.processID == getpid()},exceptingWindows:[])
        let config=SCStreamConfiguration();config.width=display.width;config.height=display.height;config.showsCursor=true;config.capturesAudio=false
        let full=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:config)
        try Task.checkCancellation()
        let visible=rect.intersection(display.frame),sx=Double(full.width)/display.frame.width,sy=Double(full.height)/display.frame.height
        let crop=CGRect(x:(visible.minX-display.frame.minX)*sx,y:(visible.minY-display.frame.minY)*sy,width:visible.width*sx,height:visible.height*sy).integral
        guard let image=full.cropping(to:crop) else { throw RPCError("无法截取当前窗口，请重试") }
        let directory=PiRuntime.root.appendingPathComponent("Attachments/Captured",isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let url=directory.appendingPathComponent(UUID().uuidString+".png")
        let representation=NSBitmapImageRep(cgImage:image)
        guard let data=representation.representation(using:.png,properties:[:]) else { throw RPCError("无法保存窗口画面") }
        try data.write(to:url,options:.atomic)
        return .init(file:try ClawdAttachmentReader.read(url),metadata:metadata(pid:pid,bounds:visible,image:image,windowID:info[kCGWindowNumber as String] as? Int))
    }
    private func poll(refreshFrame: Bool) {
        guard let data=try? Data(contentsOf:path),data.count<8000,let event=try? JSONDecoder().decode(JSON.self,from:data),
              event["token"].string == token,accepts?(event) == true else { restore();return }
        let active=event["active"] == .bool(true),time=event["at"].doubleValue
        let age=Date.now.timeIntervalSince1970-time
        guard age >= -0.5,age<3 else { restore();return }
        // A quick dispatch can finish between polls. Its final receipt retains
        // the pointer, but never reapplies the input cloak.
        let pointer=event["pointer"]
        if !pointer["id"].string.isEmpty,pointer["id"].string != lastPointer,
           pointer["space"].string == "quartz-points",
           Date.now.timeIntervalSince1970-pointer["at"].doubleValue < 2 {
            lastPointer=pointer["id"].string;onPointer?(event)
        }
        guard active else { restore();return }
        guard event["nonce"].string != lastNonce else {
            if refreshFrame,showFrame?() == true { presentTarget(event["target"]) }
            return
        }
        lastNonce=event["nonce"].string
        restore()
        for window in windows?() ?? [] where window.isVisible {
            cloak.append((window,window.ignoresMouseEvents,window.sharingType))
            window.ignoresMouseEvents=true;window.sharingType = .none
            // A display capture cannot exclude our process through a third
            // party driver. Native own captures use SCK exclusion instead.
            if event["capture"] == .bool(true),event["target"]["app"].string == "desktop" {
                captureHidden.append((window,window.alphaValue));window.alphaValue=0
            }
        }
        if showFrame?() == true { presentTarget(event["target"]) }
        let receipt=JSON.object(["nonce":event["nonce"],"lifetime":event["lifetime"]])
        if let data=try? JSONEncoder().encode(receipt) { try? data.write(to:path.deletingPathExtension().appendingPathExtension("ack"),options:.atomic) }
        if directoryEvents != nil {
            // Watch lease validity and animate a moving target only while the
            // overlay is actually cloaked. The idle channel does no polling.
            activeTimer=Timer.scheduledTimer(withTimeInterval:0.04,repeats:true) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll(refreshFrame:true) }
            }
        }
    }
    private func presentTarget(_ target: JSON) {
        let pid=target["pid"].integer.map{pid_t($0)} ?? NSWorkspace.shared.runningApplications.first(where:{$0.localizedName == target["app"].string || $0.bundleIdentifier == target["app"].string})?.processIdentifier
        guard let window=Self.frontWindow(pid,windowID:target["window_id"].integer),let bounds=window[kCGWindowBounds as String] as? NSDictionary,
              let cg=CGRect(dictionaryRepresentation:bounds),let primary=NSScreen.screens.first else { return }
        let rect=CGRect(x:cg.minX-3,y:primary.frame.maxY-cg.maxY-3,width:cg.width+6,height:cg.height+6)
        let panel=frame ?? NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        let skin = accentSkin?() ?? .plaude
        if frame == nil {
            panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=false;panel.ignoresMouseEvents=true;panel.sharingType = .none;panel.level = .floating
            panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
            panel.contentView=NSHostingView(rootView:ObservationBorder(skin:skin));frame=panel
        } else if let hosting = panel.contentView as? NSHostingView<ObservationBorder> {
            hosting.rootView = ObservationBorder(skin: skin)
        }
        if panel.frame != rect { panel.setFrame(rect,display:true) };if !panel.isVisible { panel.orderFrontRegardless() }
    }
    func restore() {
        activeTimer?.invalidate();activeTimer=nil
        for (window,ignores,sharing) in cloak { window.ignoresMouseEvents=mouseEventsOnRestore?(window,ignores) ?? ignores;window.sharingType=sharing }
        for (window,alpha) in captureHidden { window.alphaValue=alpha }
        cloak=[];captureHidden=[];frame?.orderOut(nil)
    }
    deinit { directoryEvents?.cancel(); fallbackTimer?.invalidate(); activeTimer?.invalidate() }
}

private struct ObservationBorder: View {
    var skin: ClawdProviderSkin = .plaude
    @Environment(\.accessibilityReduceMotion) private var reduced
    @ViewState private var visible=false
    var body: some View {
        let accent = skin == .plaude ? Theme.clay : skin.bubbleAccent
        RoundedRectangle(cornerRadius:12).stroke(accent.opacity(visible ? 0.7:0.3),lineWidth:1.5)
            .padding(2).shadow(color:accent.opacity(0.22),radius:4)
            .animation(reduced ? nil:.easeInOut(duration:1.2).repeatForever(autoreverses:true),value:visible)
            .onAppear{visible=true}.accessibilityLabel(InterfaceLanguage.text("小 C 正在操作此窗口"))
    }
}

private extension CGRect { var area: CGFloat { isNull ? 0:width*height } }
private extension JSON { var doubleValue: Double { if case .number(let n)=self { return n };return 0 } }

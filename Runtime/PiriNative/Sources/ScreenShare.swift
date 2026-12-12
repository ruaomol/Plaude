import AppKit
import Combine
import ScreenCaptureKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import CryptoKit
import OSLog

/// One bounded, in-memory observation. Capture/encoding never runs on the call
/// actor, and a spoken turn never waits for a frame or invokes a vision model.
final class ScreenFrames: @unchecked Sendable {
    struct Frame: Sendable {
        let generation: UUID
        let data: Data
        let capturedAt: Double
        let bytes: Int
        let digest: String
    }
    private let lock=NSLock()
    private var generation=UUID()
    private var frame:Frame?
    private var seenAt=0.0
    func reset(_ token:UUID) { lock.lock();defer { lock.unlock() };generation=token;frame=nil;seenAt=0 }
    func put(_ value:Frame,at time:Double) {
        lock.lock();defer { lock.unlock() }
        guard value.generation == generation else { return }
        frame=value;seenAt=time
    }
    func idle(_ token:UUID,at time:Double) {
        lock.lock();defer { lock.unlock() }
        if token == generation { seenAt=time }
    }
    func invalidate(_ token:UUID) {
        lock.lock();defer { lock.unlock() }
        if token == generation { frame=nil;seenAt=0 }
    }
    func latest(_ token:UUID,at time:Double=ProcessInfo.processInfo.systemUptime)->Frame? {
        lock.lock();defer { lock.unlock() }
        guard token == generation,time-seenAt<5 else { return nil }
        return frame
    }
}

/// A separate utility queue owns the pixel buffers and JPEG encoder. There is
/// at most one queued frame in our code; SCStream itself has three buffers.
final class ScreenOutput:NSObject,SCStreamOutput, @unchecked Sendable {
    let queue=DispatchQueue(label:"local.oregairu.call-screen",qos:.utility)
    let frames:ScreenFrames
    let generation:UUID
    private lazy var context=CIContext(options:[.cacheIntermediates:false])
    private var encodedAt = -Double.infinity
    init(frames:ScreenFrames,generation:UUID) { self.frames=frames;self.generation=generation }
    func stream(_ stream:SCStream,didOutputSampleBuffer sampleBuffer:CMSampleBuffer,of type:SCStreamOutputType) {
        guard type == .screen else { return };consume(sampleBuffer)
    }
    func consume(_ sampleBuffer:CMSampleBuffer) {
        guard sampleBuffer.isValid,
              let info=(CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]])?.first,
              let raw=info[.status] as? Int,let status=SCFrameStatus(rawValue:raw) else { return }
        let now=ProcessInfo.processInfo.systemUptime
        if status == .idle { frames.idle(generation,at:now);return }
        guard status == .complete else {
            frames.invalidate(generation)
            // A blank or suspended source can recover with one complete
            // sample followed solely by idle callbacks. Admit the recovery
            // immediately, even if the invalidated frame was just encoded.
            encodedAt = -.infinity
            return
        }
        guard now-encodedAt>=0.8 else { return }
        encodedAt=now
        let frame:ScreenFrames.Frame?=autoreleasepool {
            guard let buffer=sampleBuffer.imageBuffer,
                  let image=context.createCGImage(CIImage(cvPixelBuffer:buffer),from:CGRect(x:0,y:0,width:CVPixelBufferGetWidth(buffer),height:CVPixelBufferGetHeight(buffer))),
                  let data=Self.jpeg(image) else { return nil }
            return .init(generation:generation,data:data,capturedAt:Date.now.timeIntervalSince1970,bytes:data.count,digest:SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined())
        }
        if let frame {
            frames.put(frame,at:now)
        } else {
            // A new frame arrived, but its pixels are unavailable. A later
            // idle sample describes that new frame, not the old cached JPEG.
            frames.invalidate(generation)
        }
    }
    static func jpeg(_ image:CGImage)->Data? {
        // Keep the usual quality and raster for ordinary frames. Retry dense
        // content within the payload budget, with a bounded amount of work.
        for quality in [0.68,0.45,0.25,0.14] {
            guard let candidate=encodeJPEG(image,quality:quality) else { return nil }
            if candidate.count<=400_000 { return candidate }
        }
        return nil
    }
    private static func encodeJPEG(_ image:CGImage,quality:Double)->Data? {
        let data=NSMutableData()
        guard let destination=CGImageDestinationCreateWithData(data,UTType.jpeg.identifier as CFString,1,nil) else { return nil }
        CGImageDestinationAddImage(destination,image,[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

/// A picker observer belongs to one call. Removing it does not cancel already
/// queued OS callbacks, so a retired observer must never target a new call.
@MainActor private final class ScreenPickerLease:NSObject,SCContentSharingPickerObserver {
    weak var owner:ScreenShare?
    init(_ owner:ScreenShare) { self.owner=owner }
    nonisolated func contentSharingPicker(_ picker:SCContentSharingPicker,didUpdateWith filter:SCContentFilter,for stream:SCStream?) {
        Task { @MainActor [weak self] in
            guard let self,let owner=self.owner,owner.pickerObserver === self else { return }
            owner.selected(filter,for:stream)
        }
    }
    nonisolated func contentSharingPicker(_ picker:SCContentSharingPicker,didCancelFor stream:SCStream?) {
        Task { @MainActor [weak self] in
            guard let self,let owner=self.owner,owner.pickerObserver === self else { return }
            owner.cancelled(stream)
        }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error:Error) {
        Task { @MainActor [weak self] in
            guard let self,let owner=self.owner,owner.pickerObserver === self else { return }
            owner.pickerFailed(error)
        }
    }
}

/// Owned by AppStore. The OS picker is the authority for the content filter;
/// there is no fallback to another window or the whole desktop on an error.
@MainActor final class ScreenShare:NSObject,ObservableObject,SCContentSharingPickerObserver,SCStreamDelegate {
    private static let logger=Logger(subsystem:"local.oregairu.service",category:"screen-sharing")
    enum Phase:Equatable { case off,choosing,starting,sharing }
    struct Source:Equatable {
        var kind:String
        var title:String
        var app:String=""
        var pid:Int=0
        var windowID:Int=0
        var displayID:Int=0
        // Local positioning only; never added to the model/tool metadata.
        var captureBounds:CGRect?
        func isSameSelection(as other:Source)->Bool {
            guard kind == other.kind else { return false }
            if kind == "window" { return windowID>0 && pid>0 && windowID == other.windowID && pid == other.pid }
            return displayID>0 && displayID == other.displayID
        }
    }
    @Published private(set) var phase=Phase.off
    @Published private(set) var source:Source?
    @Published private(set) var error:String?
    @Published var comments=true
    @Published var reviewInterval=10.0
    @Published private(set) var callActive=false
    private(set) var generation=UUID()
    let frames=ScreenFrames()
    private(set) var stream:SCStream?
    private var output:ScreenOutput?
    private var installedOutput:ScreenOutput?
    private var capturingStream:SCStream?
    private var operation:Task<Void,Never>?
    private var cleanup:Task<Void,Never>?
    private var observing=false
    private var pickerStream:SCStream?
    private(set) var pickerObserver:(any SCContentSharingPickerObserver)?
    @Published private(set) var choosing=false
    private var choosingStartedAt: Double = 0
    private var openedAt=0.0
    var onChange:(()->Void)?
    var opening:Bool { phase == .starting || (sharing && ProcessInfo.processInfo.systemUptime-openedAt<0.9) }
    var sharing:Bool { phase == .sharing || phase == .starting }
    var observation:ScreenFrames.Frame? { sharing ? frames.latest(generation):nil }
    /// Observe once per call. Presenting/replacing a selection must not toggle
    /// the process-wide picker or discard the identity it is replying to.
    func beginCall() {
        if callActive { return }
        callActive=true
        guard !observing else { return }
        let observer=ScreenPickerLease(self);pickerObserver=observer
        SCContentSharingPicker.shared.add(observer);observing=true
    }
    func endCall() { callActive=false;stop();releasePicker() }
    private func releasePicker() {
        guard observing else { return }
        observing=false
        let picker=SCContentSharingPicker.shared
        picker.isActive=false
        if let pickerObserver { picker.remove(pickerObserver) }
        pickerObserver=nil
    }
    func choose() {
        guard callActive else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // Guard rapid double-clicks, but allow recovery if macOS dismissed the system picker
        // across spaces or desktop switches without delivering a cancel callback.
        if choosing && now - choosingStartedAt < 0.75 { return }
        let picker=SCContentSharingPicker.shared
        Self.logger.notice("picker.present associated=\(self.stream != nil)")
        error=nil;choosing=true;choosingStartedAt=now;pickerStream=stream
        guard observing else { return }
        var config=SCContentSharingPickerConfiguration()
        config.allowedPickerModes=[.singleWindow,.singleDisplay]
        config.allowsChangingSelectedContent=true
        config.excludedWindowIDs=NSApp.windows.filter {
            ($0.identifier?.rawValue ?? "").hasPrefix("Oregairu")
        }.map { $0.windowNumber }
        picker.defaultConfiguration=config;picker.maximumStreamCount=1;picker.isActive=true
        if stream == nil { phase = .choosing }
        onChange?()
        if let stream { picker.present(for:stream) }
        else { picker.present() }
    }
    func stop() {
        generation=UUID();frames.reset(generation);choosing=false;pickerStream=nil
        let pending=operation,priorCleanup=cleanup
        pending?.cancel();operation=nil
        let old=stream;stream=nil;output=nil;installedOutput=nil;capturingStream=nil
        source=nil;phase = .off;error=nil
        // A new selection may follow immediately. Let the actual old startup
        // finish and release its stream before admitting another SCK startup.
        // Clearing only the Swift reference can temporarily exceed the OS's
        // one-stream lease during stop/redial or rapid source selection.
        cleanup=Task {
            await priorCleanup?.value;await pending?.value
            if let old { try? await old.stopCapture() }
        }
        onChange?()
    }
    func selected(_ filter:SCContentFilter,for selectedStream:SCStream?) {
        Self.logger.notice("picker.selected style=\(filter.style.rawValue) active=\(self.callActive) observing=\(self.observing) choosing=\(self.choosing) associated=\(selectedStream != nil) current=\(selectedStream === self.stream)")
        let matches:Bool
        if let selectedStream { matches = selectedStream === stream || (choosing && selectedStream === pickerStream) }
        else { matches = choosing && pickerStream == nil }
        guard callActive,observing,matches else {
            Self.logger.notice("selection.dropped active=\(self.callActive) observing=\(self.observing) choosing=\(self.choosing) associated=\(selectedStream != nil)")
            return
        }
        guard filter.style == .window || filter.style == .display else {
            stop()
            error="无法共享此画面，请重新选择窗口或桌面。"
            onChange?()
            return
        }
        choosing=false;pickerStream=nil
        let selected=Self.selection(for:filter)
        if let source,source.isSameSelection(as:selected),stream != nil,sharing {
            // The system may return the SAME window from its sharing badge.
            // Recreating it loses the stream's OS identity and repositions the
            // island. Metadata is not a new selection or an input generation.
            if self.source != selected { self.source=selected;onChange?() }
            Self.logger.notice("selection.unchanged")
            return
        }
        let previousOperation=operation,previousCleanup=cleanup;previousOperation?.cancel()
        let old=stream
        generation=UUID();let token=generation;frames.reset(token)
        source=selected;phase = .starting;openedAt=ProcessInfo.processInfo.systemUptime;error=nil
        onChange?()
        let config=Self.configuration(for:filter)
        let sink=ScreenOutput(frames:frames,generation:token)
        let next=old ?? SCStream(filter:filter,configuration:config,delegate:self)
        stream=next;output=sink
        operation=Task {
            await previousCleanup?.value;await previousOperation?.value
            guard token == generation,callActive,!Task.isCancelled else { return }
            do {
                if let old {
                    if let installedOutput { try old.removeStreamOutput(installedOutput,type:.screen);self.installedOutput=nil }
                    try await old.updateContentFilter(filter)
                    guard token == generation,callActive,!Task.isCancelled else { return }
                    try await old.updateConfiguration(config)
                }
                guard token == generation,callActive,!Task.isCancelled else { return }
                try next.addStreamOutput(sink,type:.screen,sampleHandlerQueue:sink.queue)
                installedOutput=sink
                if capturingStream !== next {
                    try await next.startCapture()
                    if stream === next { capturingStream=next }
                }
                guard token == generation,callActive,!Task.isCancelled else { return }
                phase = .sharing;onChange?()
                Self.logger.notice("stream.started")
            } catch {
                let failure=error as NSError
                Self.logger.error("stream.start_failed domain=\(failure.domain,privacy:.public) code=\(failure.code)")
                guard token == generation else { return }
                stop()
                self.error="无法共享此画面，请重新选择窗口或桌面。"
                onChange?()
            }
        }
    }
    static func selection(for filter:SCContentFilter) -> Source {
        var selected=Source(kind:filter.style == .window ? "window":"display",title:(filter.style == .window ? "共享窗口":"共享桌面"),captureBounds:filter.contentRect)
        if #available(macOS 15.2,*) {
            if filter.style == .window,let window=filter.includedWindows.first {
                selected.title=[window.title,window.owningApplication?.applicationName].compactMap{$0?.trimmingCharacters(in:.whitespacesAndNewlines)}.first(where:{!$0.isEmpty}) ?? selected.title
                selected.windowID=Int(window.windowID);selected.pid=Int(window.owningApplication?.processID ?? 0)
                selected.app=window.owningApplication?.bundleIdentifier ?? ""
                selected.captureBounds=window.frame
            } else if let display=filter.includedDisplays.first {
                selected.displayID=Int(display.displayID);selected.captureBounds=CGDisplayBounds(display.displayID)
            }
        }
        return selected
    }
    static func configuration(for filter:SCContentFilter)->SCStreamConfiguration {
        let config=SCStreamConfiguration()
        let size=filter.contentRect.size,ratio=min(CGFloat(filter.pointPixelScale),1280/max(1,max(size.width,size.height)))
        config.width=max(2,Int(size.width*ratio)/2*2);config.height=max(2,Int(size.height*ratio)/2*2)
        config.minimumFrameInterval=CMTime(value:1,timescale:1)
        config.queueDepth=3;config.pixelFormat=kCVPixelFormatType_32BGRA
        config.showsCursor=true;config.capturesAudio=false;config.ignoreShadowsSingleWindow=true
        if #available(macOS 14.2,*) { config.includeChildWindows=false }
        return config
    }
    nonisolated func contentSharingPicker(_ picker:SCContentSharingPicker,didCancelFor stream:SCStream?) {
        Task { @MainActor in self.cancelled(stream) }
    }
    fileprivate func cancelled(_ stream:SCStream?) {
        Self.logger.notice("picker.cancelled associated=\(stream != nil) choosing=\(self.choosing) current=\(stream === self.stream)")
        guard observing,choosing,(stream == nil ? pickerStream == nil:stream === pickerStream) else { return }
        choosing=false;pickerStream=nil
        if self.stream == nil { stop() }
        else { onChange?() }
    }
    nonisolated func contentSharingPicker(_ picker:SCContentSharingPicker,didUpdateWith filter:SCContentFilter,for stream:SCStream?) {
        Task { @MainActor in self.selected(filter,for:stream) }
    }
    nonisolated func contentSharingPickerStartDidFailWithError(_ error:Error) {
        Task { @MainActor in self.pickerFailed(error) }
    }
    fileprivate func pickerFailed(_ error:Error) {
        let failure=error as NSError
        Self.logger.error("picker.failed domain=\(failure.domain,privacy:.public) code=\(failure.code)")
        guard callActive,choosing else { return }
        choosing=false;pickerStream=nil
        if stream == nil { stop() }
        self.error="无法打开屏幕共享选择器，请重试。"
        onChange?()
    }
    nonisolated func stream(_ stream:SCStream,didStopWithError error:Error) {
        Task { @MainActor in
            let failure=error as NSError
            let userStopped=failure.code == SCStreamError.Code.userStopped.rawValue
            Self.logger.notice("stream.stopped domain=\(failure.domain,privacy:.public) code=\(failure.code) current=\(stream === self.stream) choosing=\(self.choosing) userStopped=\(userStopped)")
            guard stream === self.stream else { return }
            // -3817 is the OS user's stop (the captured logs show an empty
            // picker selection), not a promise of a replacement callback.
            // Clear the exact request and pixels; retain the call observer so
            // the next explicit choose can start again without re-registering.
            self.stop()
            if !userStopped {
                self.error="屏幕共享已停止，请重新选择画面。"
                self.onChange?()
            }
        }
    }
    func synchronizationFailed(generation token:UUID) {
        guard token == generation,sharing else { return }
        Self.logger.error("sync.failed current=true")
        stop();error="共享状态未能同步，请重新选择画面。";onChange?()
    }
}

/// A changed frame can invite a quiet observation. User speech/typing/work
/// always has priority; missed intervals collapse into one latest observation.
struct ScreenInitiative {
    private var due=0.0
    private var lastDigest=""
    private var waitingForUser=false
    private var generation:UUID?
    mutating func reset() { self=Self() }
    mutating func leaveSpace() { waitingForUser=true }
    mutating func userSpoke() { waitingForUser=false }
    mutating func take(_ frame:ScreenFrames.Frame?,at time:Double,idle:Bool,enabled:Bool,interval:Double)->Bool {
        guard enabled,idle,!waitingForUser,let frame else { return false }
        if generation != frame.generation { generation=frame.generation;lastDigest="";due=0 }
        guard time>=due,frame.digest != lastDigest else { return false }
        due=time+max(5,interval);lastDigest=frame.digest
        return true
    }
}

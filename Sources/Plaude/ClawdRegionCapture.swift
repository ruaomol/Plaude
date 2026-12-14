import AppKit
import SwiftUI
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers
import PiKit

/// No satellite/ball is introduced. The existing companion toolbar starts the
/// original freehand-lasso algorithm; only a confirmed action captures pixels.
@MainActor final class ClawdRegionCapture: ObservableObject {
    enum Action { case send, translate, copy, cuet }

    struct SelectionControls {
        let primary: Action
        let primaryTitle: String
        let items: [ReferenceMenuItem]
        let perform: (Action) -> Void
        let select: (String) -> Void
    }
    var compactToolbar: ((SelectionControls) -> AnyView)?
    var closeMenu: ((NSWindow) -> Void)?
    private var requiresRightSetting = false

    static func selectionItems(callOnly: Bool, allowsCuet: Bool, allowsTranslation: Bool) -> [ReferenceMenuItem] {
        var rows: [ReferenceMenuItem] = [.init(id:"copy", title:"复制", symbol:"Copy")]
        if !callOnly {
            if allowsCuet { rows.append(.init(id:"send",title:"发给小 C",symbol:"Chat")) }
            if allowsTranslation { rows.append(.init(id:"translate",title:"翻译",symbol:"Globe")) }
            rows.append(.init(id:"annotate",title:"标注",symbol:"Edit"))
        }
        rows.append(.init(id:"close",title:"关闭",symbol:"X",shortcut:"Esc"))
        return rows
    }
    @Published private(set) var active = false
    @Published private(set) var working = false
    @Published private(set) var error: String?
    @Published private(set) var copied = false
    var onCuet: ((Data, CGRect, pid_t) -> Void)?
    var onImage: ((URL, JSON) throws -> Void)?
    var onImageTranslation: ((URL) -> Void)?
    var onCancel: (() -> Void)?
    var onWillCommit: (() async -> Void)?
    var onChange: (() -> Void)?
    var skin: ClawdProviderSkin = .plaude { didSet { canvas?.skin = skin } }
    private var panel: CapturePanel?
    private var canvas: CaptureCanvas?
    private struct Display {
        let id: CGDirectDisplayID
        let frame: CGRect
        let quartzBounds: CGRect
        let scale: CGFloat

        init?(_ screen: NSScreen) {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            self.id = id
            frame = screen.frame
            quartzBounds = CGDisplayBounds(id)
            scale = screen.backingScaleFactor
        }

        func localPoint(_ quartzPoint: CGPoint) -> CGPoint {
            CGPoint(x: quartzPoint.x - quartzBounds.minX, y: quartzPoint.y - quartzBounds.minY)
        }

        var isCurrent: Bool {
            NSScreen.screens.compactMap(Self.init).contains {
                $0.id == id && $0.frame == frame && $0.quartzBounds == quartzBounds && $0.scale == scale
            }
        }
    }
    private var display: Display?
    private var externalStroke = false
    private var frontPID: pid_t?
    private var generation = UUID()
    private var token: Task<Void, Never>?
    private var destinationIsCurrent: (() -> Bool)?
    private var allowsTranslation = true
    func refreshOwner(rightEnabled: Bool) {
        guard active, destinationIsCurrent?() != true || requiresRightSetting && !rightEnabled else { return }
        abort()
    }
    func start(frontPID: pid_t? = nil, at point: CGPoint? = nil, annotate:Bool=false, allowsTranslation:Bool=true, fromGlobalGesture:Bool=false, destinationIsCurrent: @escaping () -> Bool = { true }) {
        guard !active, destinationIsCurrent() else { return }
        let displays = NSScreen.screens.compactMap(Display.init)
        let target: Display?
        if let point {
            target = displays.first { $0.quartzBounds.contains(point) }
        } else {
            target = displays.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main.flatMap(Display.init)
        }
        guard let target else { return }
        display = target
        externalStroke = point != nil
        let foreground = frontPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        self.frontPID = foreground == getpid() ? nil : foreground
        self.destinationIsCurrent = destinationIsCurrent
        self.allowsTranslation = allowsTranslation
        requiresRightSetting = fromGlobalGesture
        generation = UUID(); active = true; error = nil; copied = false
        let panel = self.panel ?? CapturePanel(contentRect: target.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.setFrame(target.frame,display:false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false; panel.level = .screenSaver
        panel.ignoresMouseEvents = point != nil
        panel.sharingType = .none; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let canvas = self.canvas ?? CaptureCanvas(frame: CGRect(origin: .zero, size: target.frame.size))
        canvas.frame = CGRect(origin:.zero,size:target.frame.size);canvas.skin=skin;canvas.reset()
        canvas.automaticallyAnnotate=annotate;canvas.allowsTranslation=allowsTranslation
        canvas.allowsCuet = allowsTranslation && onCuet != nil && self.frontPID != nil
        let owner = generation
        let canAsk = canvas.allowsCuet
        let primary: Action = canAsk ? .cuet : .send
        canvas.compactToolbar = compactToolbar?(.init(primary: primary,
            primaryTitle: canAsk ? "问 Cuet" : "发给小 C",
            items: Self.selectionItems(callOnly: annotate, allowsCuet: canAsk, allowsTranslation: allowsTranslation),
            perform: { [weak self] action in
                guard let self, self.generation == owner, self.destinationIsCurrent?() == true else { return }
                self.perform(action)
            }, select: { [weak self] item in
                guard let self, self.generation == owner, self.destinationIsCurrent?() == true, !self.working else { return }
                switch item {
                case "copy": self.perform(.copy)
                case "translate" where allowsTranslation: self.perform(.translate)
                case "send" where canAsk: self.perform(.send)
                case "annotate" where !annotate: self.canvas?.showAnnotation()
                case "close": self.abort()
                default: break
                }
            }))
        canvas.cancel = { [weak self] in self?.abort() }
        canvas.action = { [weak self] action, rect in
            guard let self,!self.working else { return }
            guard self.destinationIsCurrent?() == true else { self.abort();return }
            self.canvas?.setRegion(rect)
            self.perform(action == "copy" ? .copy : action == "translate" ? .translate : action == "cuet" ? .cuet : .send)
        }
        panel.contentView = canvas; self.canvas = canvas; self.panel = panel
        if let point {
            canvas.begin(at: target.localPoint(point))
            panel.orderFrontRegardless()
        } else { resumePanel() }
        onChange?()
    }
    func cancel() {
        guard active || token != nil || panel?.isVisible == true else { return }
        generation = UUID(); token?.cancel(); token = nil
        if let panel { closeMenu?(panel) }
        canvas?.end(); panel?.orderOut(nil); display = nil; externalStroke = false; requiresRightSetting = false
        destinationIsCurrent = nil
        active = false; working = false; onChange?()
    }
    private func abort() { cancel();onCancel?() }
    func cancelExternalStroke() {
        if externalStroke { abort() }
    }

    private func resumePanel() {
        panel?.ignoresMouseEvents = false
        panel?.makeKeyAndOrderFront(nil)
        canvas?.focusForInteraction()
    }

    func continueStroke(at point: CGPoint, ended: Bool = false) {
        guard active, externalStroke, let display, let canvas else { return }
        guard destinationIsCurrent?() == true else { abort(); return }
        let local = display.localPoint(point)
        if ended {
            externalStroke = false
            guard display.isCurrent else { abort(); return }
            canvas.finish(at: local)
            // A rejected global stroke never turns into a blank modal canvas.
            // The next right drag can start normally in the foreground app.
            guard canvas.region != nil else { abort(); return }
            resumePanel()
        } else { canvas.append(local) }
    }
    /// The optical cursor trail already painted the stroke. Resolve the closed
    /// region once with Orb geometry and enter the normal editable confirmation.
    func review(_ points: [CGPoint], frontPID: pid_t, annotate: Bool,
                destinationIsCurrent: @escaping () -> Bool) {
        guard !active, let first = points.first else { return }
        start(frontPID: frontPID, at: first, annotate: annotate, allowsTranslation: !annotate, fromGlobalGesture: true,
              destinationIsCurrent: destinationIsCurrent)
        guard active, let display, let canvas else { return }
        externalStroke = false
        let local = points.map(display.localPoint)
        guard display.isCurrent, local.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
              let rect = ClawdOrbGeometry.closedRegion(local), canvas.bounds.contains(rect) else { abort(); return }
        canvas.review(rect, path: local)
        resumePanel()
    }
    func perform(_ action: Action) {
        guard action != .cuet || (allowsTranslation && onCuet != nil && frontPID != nil) else { return }
        guard action != .translate || allowsTranslation else { return }
        guard active, !externalStroke, !working, let rect = canvas?.region, let display else { return }
        working = true; error = nil; copied = false
        let ink=canvas?.annotationSnapshot() ?? ClawdRegionInk()
        canvas?.editable = false
        let generation = self.generation, pid = frontPID
        token = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.generation == generation {
                    self.token = nil
                    self.working = false
                    self.canvas?.editable = true
                }
            }
            var writtenURL:URL?
            do {
                guard self.destinationIsCurrent?() == true else { self.abort(); return }
                // Match Orb's actual capture path; hide the overlay before any system consent.
                self.panel?.orderOut(nil)
                // Panels are not ordinary on-screen windows; querying all windows
                // is required for SCK to include our application for exclusion.
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard !Task.isCancelled, self.generation == generation else { return }
                guard self.destinationIsCurrent?() == true else { self.abort(); return }
                guard display.isCurrent, let captureDisplay = content.displays.first(where: { $0.displayID == display.id }) else {
                    self.abort()
                    return
                }
                let displayBounds = display.quartzBounds
                let globalCenter = CGPoint(x: displayBounds.minX + rect.midX, y: displayBounds.minY + rect.midY)
                let window = pid.flatMap { owner in content.windows.first { $0.isOnScreen && $0.owningApplication?.processID == owner && $0.windowLayer == 0 && $0.frame.contains(globalCenter) } }
                let globalRegion = rect.offsetBy(dx: displayBounds.minX, dy: displayBounds.minY)
                let bounds = Self.captureBounds(region: globalRegion, window: action == .send ? window?.frame : nil, display: displayBounds)
                let filter = try Self.filter(for: captureDisplay, in: content, captureBounds: bounds)
                let scale = filter.pointPixelScale > 0 ? CGFloat(filter.pointPixelScale) : display.scale
                let config = SCStreamConfiguration()
                config.width = Int((display.frame.width * scale).rounded())
                config.height = Int((display.frame.height * scale).rounded())
                config.showsCursor = false
                config.capturesAudio = false
                let captured = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                guard !Task.isCancelled, self.generation == generation else { return }
                guard self.destinationIsCurrent?() == true else { self.abort(); return }
                guard display.isCurrent else { self.abort(); return }
                let sx = CGFloat(captured.width) / display.frame.width
                let sy = CGFloat(captured.height) / display.frame.height
                let imagePixels = CGRect(x: 0, y: 0, width: captured.width, height: captured.height)
                let crop = CGRect(x: (bounds.minX - displayBounds.minX) * sx, y: (bounds.minY - displayBounds.minY) * sy,
                                  width: bounds.width * sx, height: bounds.height * sy).integral.intersection(imagePixels)
                let size = display.frame.size
                let image = try await Task.detached(priority: .userInitiated) {
                    try ink.render(captured, displaySize: size, region: rect, pixelCrop: crop, dimOutside: action == .send)
                }.value
                guard !Task.isCancelled,self.generation==generation else { return }
                guard self.destinationIsCurrent?() == true else { self.abort();return }
                ClaudeUIAudio.shared.play(.captureSnap)
                switch action {
                case .cuet:
                    guard let pid, let completion = onCuet else { throw CancellationError() }
                    // Both Cuet transports declare JPEG. Keep this one-shot crop in memory.
                    let data = try await Task.detached(priority: .userInitiated) {
                        try Self.cuetImage(image)
                    }.value
                    guard !Task.isCancelled, self.generation == generation else { return }
                    guard self.destinationIsCurrent?() == true,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { self.abort(); return }
                    self.cancel()
                    completion(data, globalRegion, pid)
                    return
                case .copy:
                    let value = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
                    NSPasteboard.general.clearContents()
                    guard NSPasteboard.general.writeObjects([value]) else { throw RPCError("截图失败，请重试") }
                    copied = true
                    self.resumePanel()
                    self.canvas?.result(ok:true,action:"copy")
                case .translate:
                    let url = try await Self.write(image)
                    writtenURL=url
                    guard !Task.isCancelled, self.generation == generation, self.destinationIsCurrent?() == true else {
                        try? FileManager.default.removeItem(at: url)
                        if self.generation == generation { self.abort() }
                        return
                    }
                    let completion = onImageTranslation; cancel(); completion?(url); return
                case .send:
                    let url = try await Self.write(image)
                    writtenURL=url
                    guard !Task.isCancelled, self.generation == generation, self.destinationIsCurrent?() == true else {
                        try? FileManager.default.removeItem(at: url)
                        if self.generation == generation { self.abort() }
                        return
                    }
                    let pixelAlignedBounds = CGRect(x: displayBounds.minX + crop.minX / sx, y: displayBounds.minY + crop.minY / sy,
                                                   width: crop.width / sx, height: crop.height / sy)
                    let regionPixels = CGRect(x: rect.minX * sx - crop.minX, y: rect.minY * sy - crop.minY,
                                              width: rect.width * sx, height: rect.height * sy)
                    let metadata = ClawdDesktopObservation.metadata(pid:window?.owningApplication?.processID,bounds:pixelAlignedBounds,image:image,region:regionPixels,windowID:window.map{Int($0.windowID)})
                    await self.onWillCommit?()
                    guard !Task.isCancelled,self.generation==generation,self.destinationIsCurrent?()==true else {
                        try? FileManager.default.removeItem(at:url)
                        if self.generation==generation { self.abort() };return
                    }
                    try onImage?(url,metadata)
                    writtenURL=nil;cancel();return
                }
            } catch {
                if let writtenURL { try? FileManager.default.removeItem(at:writtenURL) }
                guard !Task.isCancelled, self.generation == generation else { return }
                let message = ClawdScreenCaptureAccess.message(for:error)
                if ClawdScreenCaptureAccess.isPermissionFailure(error) {
                    self.abort(); self.error = message
                    ClawdScreenCaptureAccess.recover()
                } else {
                    self.resumePanel()
                    self.error = message; self.canvas?.result(ok:false,message:InterfaceLanguage.text(message))
                }
            }
        }
    }
    private static func captureBounds(region: CGRect, window: CGRect?, display: CGRect) -> CGRect {
        let windowOnDisplay = window?.intersection(display) ?? .null
        return region.union(windowOnDisplay).intersection(display)
    }

    private static func filter(for display: SCDisplay, in content: SCShareableContent, captureBounds: CGRect) throws -> SCContentFilter {
        let pid = getpid()
        let ownApplications = content.applications.filter { $0.processID == pid }
        if !ownApplications.isEmpty {
            return SCContentFilter(display: display, excludingApplications: ownApplications, exceptingWindows: [])
        }

        // A helper, a hidden app, or an app with only floating panels can be
        // absent from the application list while the display remains usable.
        let ownAppKitWindows = NSApp.windows.filter { $0.windowNumber > 0 }
        let ownWindowIDs = Set(ownAppKitWindows.map { CGWindowID($0.windowNumber) })
        let ownWindows = content.windows.filter {
            $0.owningApplication?.processID == pid || ownWindowIDs.contains($0.windowID)
        }
        let visibleIDs: Set<CGWindowID>
        if let windowList = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] {
            visibleIDs = Set(windowList.compactMap { record in
                guard record[kCGWindowOwnerPID as String] as? pid_t == pid,
                      (record[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                      let id = record[kCGWindowNumber as String] as? CGWindowID else { return nil }
                let rectangle = (record[kCGWindowBounds as String] as? NSDictionary).flatMap {
                    CGRect(dictionaryRepresentation: $0 as CFDictionary)
                }
                if let rectangle, !rectangle.intersects(captureBounds) { return nil }
                return id
            })
        } else {
            visibleIDs = Set(ownAppKitWindows.filter {
                $0.isVisible && $0.alphaValue > 0 && ClawdOrbGeometry.toQuartz($0.frame).intersects(captureBounds)
            }.map { CGWindowID($0.windowNumber) })
        }
        guard visibleIDs.isSubset(of: Set(ownWindows.map(\.windowID))) else {
            throw RPCError("无法隐藏截图工具，请重试")
        }
        return SCContentFilter(display: display, excludingWindows: ownWindows)
    }
    nonisolated private static func encode(_ image: CGImage, _ type: UTType, quality: Double? = nil) throws -> Data {
        let data = NSMutableData()
        guard let destination=CGImageDestinationCreateWithData(data,type.identifier as CFString,1,nil) else { throw RPCError("截图失败，请重试") }
        let properties: CFDictionary? = quality.map { [kCGImageDestinationLossyCompressionQuality:$0] as CFDictionary }
        CGImageDestinationAddImage(destination,image,properties)
        guard CGImageDestinationFinalize(destination) else { throw RPCError("截图失败，请重试") }
        return data as Data
    }

    /// One explicit spoken pointer reference. Use the same display map, app
    /// exclusion filter and JPEG encoding as a manually reviewed region.
    static func pointerImage(_ point: CGPoint) async throws -> (Data, CGRect) {
        guard let display = NSScreen.screens.compactMap(Display.init).first(where: { $0.quartzBounds.contains(point) }) else {
            throw RPCError("鼠标所在显示器已更改")
        }
        let rect = CGRect(x: point.x - 220, y: point.y - 145, width: 440, height: 290).intersection(display.quartzBounds)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let screen = content.displays.first(where: { $0.displayID == display.id }), display.isCurrent else {
            throw RPCError("显示器已断开")
        }
        let filter = try filter(for: screen, in: content, captureBounds: rect)
        let config = SCStreamConfiguration()
        config.sourceRect = rect.offsetBy(dx: -display.quartzBounds.minX, dy: -display.quartzBounds.minY)
        config.width = Int(rect.width * display.scale)
        config.height = Int(rect.height * display.scale)
        config.showsCursor = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard display.isCurrent, !Task.isCancelled else { throw CancellationError() }
        return (try cuetImage(image), rect)
    }

    nonisolated static func cuetImage(_ image: CGImage) throws -> Data {
        let data = try encode(image, .jpeg, quality: 0.92)
        guard data.count <= 5 * 1024 * 1024 else { throw RPCError("圈选图片超过 5 MB，请缩小范围") }
        return data
    }

    static func write(_ image: CGImage, directory: URL = PiRuntime.root.appendingPathComponent("Attachments/Captured",isDirectory:true)) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            var data = try encode(image, .png), suffix = "png"
            // Generated captures keep their pixel dimensions. Prefer lossless
            // PNG; dense/large screens can use JPEG within the existing limit.
            if data.count > 5 * 1024 * 1024 { data = try encode(image, .jpeg, quality: 0.9); suffix = "jpg" }
            guard data.count <= 5 * 1024 * 1024 else { throw RPCError("圈选图片超过 5 MB，请缩小范围") }
            let url=directory.appendingPathComponent(UUID().uuidString+"."+suffix)
            try data.write(to:url,options:.atomic)
            return url
        }.value
    }
}

private final class CapturePanel: NSPanel { override var canBecomeKey: Bool { true }; override var canBecomeMain: Bool { false } }

@MainActor final class CaptureCanvas: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var cancel: (() -> Void)?
    var action: ((String, CGRect) -> Void)?
    var editable = true { didSet { annotation.editable=editable } }
    var automaticallyAnnotate=false
    var allowsCuet=false { didSet { surface.allowsCuet=allowsCuet } }
    var allowsTranslation=true { didSet { surface.allowsTranslation=allowsTranslation } }
    var skin: ClawdProviderSkin = .plaude { didSet { surface.skin = skin; annotation.skin = skin } }
    private(set) var region: CGRect?
    private var points: [CGPoint] = []
    private let surface: ClawdLassoSurface
    private let annotation:ClawdRegionAnnotation
    private var toolbar: NSHostingView<AnyView>?
    var compactToolbar: AnyView? {
        didSet {
            toolbar?.removeFromSuperview(); toolbar = nil
            surface.compactConfirmation = compactToolbar != nil
            if let compactToolbar {
                let view = NSHostingView(rootView: compactToolbar)
                view.isHidden = true
                toolbar = view; addSubview(view)
            }
            positionToolbar()
        }
    }
    override func layout() { super.layout(); positionToolbar() }
    private func positionToolbar() {
        guard let toolbar, let region else { toolbar?.isHidden = true; return }
        let fitted = toolbar.fittingSize
        let width = min(max(fitted.width, 96), bounds.width - 16)
        let height = min(max(fitted.height, 36), 80)
        guard width > 0 else { toolbar.isHidden = true; return }
        let preferredY = region.maxY + 2
        let y = preferredY + height <= bounds.height - 6 ? preferredY : max(6, region.minY - height - 2)
        let x = min(max(8, region.midX - width / 2), bounds.width - width - 8)
        toolbar.frame = CGRect(x: x, y: y, width: width, height: height)
        toolbar.isHidden = false
    }
    func showAnnotation() { if editable, region != nil { annotation.showTools() } }
    override init(frame: NSRect) {
        surface = ClawdLassoSurface(frame:CGRect(origin:.zero,size:frame.size))
        annotation=ClawdRegionAnnotation(frame:CGRect(origin:.zero,size:frame.size))
        super.init(frame:frame)
        surface.autoresizingMask = [.width,.height]; addSubview(surface)
        annotation.autoresizingMask=[.width,.height];addSubview(annotation)
        annotation.onCancel={ [weak self] in self?.cancel?() }
        surface.cancel = { [weak self] in self?.cancel?() }
        surface.action = { [weak self] name,rect in self?.action?(name,rect) }
        surface.annotation = { [weak self] rect in guard let self,self.editable else { return };self.setRegion(rect);self.annotation.showTools() }
        surface.geometry = { [weak self] rect in
            guard let self, self.editable else { return }
            self.setRegion(rect)
        }
        surface.begin(display:bounds,point:nil)
    }
    required init?(coder:NSCoder) { nil }
    override func resetCursorRects() { if region == nil { addCursorRect(bounds,cursor:.crosshair) } }
    override func keyDown(with event:NSEvent) { if event.keyCode == 53 { cancel?() } else if !annotation.consumeUndo(event) { super.keyDown(with:event) } }
    override func performKeyEquivalent(with event:NSEvent)->Bool { annotation.consumeUndo(event) || super.performKeyEquivalent(with:event) }
    override func mouseDown(with event:NSEvent) { if editable && region == nil { begin(at:convert(event.locationInWindow,from:nil)) } }
    override func mouseDragged(with event:NSEvent) { if editable && region == nil { append(convert(event.locationInWindow,from:nil)) } }
    override func mouseUp(with event:NSEvent) { if editable && region == nil { finish(at:convert(event.locationInWindow,from:nil)) } }
    override func rightMouseDown(with event:NSEvent) { mouseDown(with:event) }
    override func rightMouseDragged(with event:NSEvent) { mouseDragged(with:event) }
    override func rightMouseUp(with event:NSEvent) { mouseUp(with:event) }
    func begin(at point:CGPoint) {
        points = [clamped(point)]; region = nil;positionToolbar();annotation.reset()
        surface.begin(display:bounds,point:points[0]); needsDisplay = true
    }
    func reset() {
        points=[];region=nil;positionToolbar();editable=true;annotation.reset();surface.begin(display:bounds,point:nil);needsDisplay=true
    }
    func append(_ point:CGPoint) {
        let point = clamped(point)
        guard let previous = points.last, hypot(previous.x-point.x,previous.y-point.y) >= 2, points.count < 4096 else { return }
        points.append(point); surface.point(point)
    }
    func finish(at point:CGPoint) {
        append(point); region = ClawdOrbGeometry.closedRegion(points)
        surface.finish(points:points,region:region,dark:NSApp.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua)
        annotation.region=region; positionToolbar()
        if automaticallyAnnotate,region != nil { annotation.showTools() }
        window?.invalidateCursorRects(for:self); needsDisplay = true
    }
    func review(_ rect: CGRect, path: [CGPoint]) {
        setRegion(rect)
        surface.finish(points: path, region: rect, dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
        if automaticallyAnnotate { annotation.showTools() }
        window?.invalidateCursorRects(for: self)
    }
    func setRegion(_ rect:CGRect) { region = rect;annotation.region=rect;positionToolbar() }
    func focusForInteraction() { window?.makeFirstResponder(annotation.annotating ? annotation : self) }
    func annotationSnapshot()->ClawdRegionInk { annotation.snapshot() }
    func result(ok:Bool,action:String="",message:String="") { surface.result(ok:ok,action:action,message:message) }
    func end() { surface.end();annotation.end();compactToolbar=nil;region=nil }
    private func clamped(_ point:CGPoint)->CGPoint { CGPoint(x:min(max(0,point.x),bounds.width),y:min(max(0,point.y),bounds.height)) }
    override func draw(_ dirtyRect:NSRect) {
        guard points.isEmpty else { return }
        let text = InterfaceLanguage.text("按住左键或右键画一圈 · Esc 取消") as NSString
        let attributes:[NSAttributedString.Key:Any] = [
            .font: Theme.nsSans(12.5),
            .foregroundColor: NSColor(Theme.text).withAlphaComponent(0.9)
        ]
        let textSize = text.size(withAttributes: attributes)
        let padX: CGFloat = 15, padY: CGFloat = 7
        let pillRect = CGRect(
            x: max(16, (bounds.width - (textSize.width + padX * 2)) * 0.5),
            y: 22,
            width: textSize.width + padX * 2,
            height: textSize.height + padY * 2
        )
        let pill = NSBezierPath(roundedRect: pillRect, xRadius: pillRect.height * 0.5, yRadius: pillRect.height * 0.5)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.10)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.set()
        NSColor(Theme.canvas).withAlphaComponent(0.95).setFill()
        pill.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor(Theme.border).withAlphaComponent(0.85).setStroke()
        pill.lineWidth = 0.75
        pill.stroke()
        text.draw(at: CGPoint(x: pillRect.minX + padX, y: pillRect.minY + padY), withAttributes: attributes)
    }
}

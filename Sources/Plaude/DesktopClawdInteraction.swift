import AppKit
import Carbon

final class ClawdDesktopPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class ClawdDesktopHitView: NSView {
    private let physicsContainer = NSView()
    let artwork = DesktopClawdArtwork()
    var desktopActionsEnabled = false {
        didSet {
            guard desktopActionsEnabled != oldValue else { return }
            cancelClick()
            setAccessibilityRole(desktopActionsEnabled ? .button : .image)
            setAccessibilityHelp(desktopActionsEnabled
                ? InterfaceLanguage.text("单击互动，双击显示或收起对话，拖动移动，右键打开菜单。")
                : InterfaceLanguage.text("可拖到桌面。"))
        }
    }
    var onPressDown: (() -> Void)?
    var onClick: ((Bool) -> Void)?
    var onDoubleClick: (() -> Void)?
    var onScrollNudge: ((CGFloat, CGFloat) -> Void)?
    var onDragStart: (() -> Void)?
    var onDrag: ((CGPoint) -> Void)?
    var onDragEnd: (() -> Void)?
    var onMenu: ((NSEvent) -> Void)?
    var onMotionPointer: ((String,CGPoint,Double)->Void)?
    private var downPoint = CGPoint.zero
    private var downOrigin = CGPoint.zero
    private var dragging = false
    private var pressed = false
    private var click: DispatchWorkItem?
    private var clickGeneration = 0
    private var lastClick: (time: TimeInterval, point: CGPoint)?
    private var pairedClick = false
    /// Local point under the hand, used to compensate the live artwork pose.
    private(set) var gripPoint: CGPoint?
    private(set) var gripReference: CGPoint?
    var landingDust: Double? { didSet { needsDisplay = true } }
    private func dustPalette(for skin: ClawdProviderSkin) -> [(CGFloat, CGFloat, CGFloat)] {
        switch skin {
        case .plaude:
            return [(0.82, 0.52, 0.37), (0.86, 0.59, 0.44), (0.76, 0.46, 0.33)]
        case .antigravityCat:
            return [(0.56, 0.42, 0.96), (0.42, 0.78, 0.99), (0.84, 0.54, 0.98)]
        case .codexDragon:
            return [(0.93, 0.94, 1.00), (0.61, 0.67, 0.99), (0.78, 0.75, 0.98)]
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let progress = landingDust else { return }
        let p = CGFloat(min(1, max(0, progress))), unit = bounds.width / 45
        let palette = dustPalette(for: artwork.providerSkin)
        let baseAlpha = artwork.providerSkin == .plaude ? 0.38 : 0.52
        for side: CGFloat in [-1, 1] {
            for i in 0..<5 {
                let rgb = palette[i % palette.count]
                NSColor(calibratedRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: (1 - p) * baseAlpha).setFill()
                let n = CGFloat(i), spread = (5 + n*1.5 + p*(8+n*2)) * unit
                let size = max(0.7, (1.6-n*0.16)*(1-p*0.6)) * unit
                let x = bounds.midX + side*spread - size/2
                let y = bounds.height/9 + sin(p * .pi) * (2+n*0.7)*unit
                NSBezierPath(rect: CGRect(x:x,y:y,width:size,height:size)).fill()
            }
        }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        physicsContainer.wantsLayer = true
        physicsContainer.frame = bounds
        physicsContainer.autoresizingMask = [.width, .height]
        artwork.frame = physicsContainer.bounds
        artwork.autoresizingMask = [.width, .height]
        physicsContainer.addSubview(artwork)
        addSubview(physicsContainer)
        setAccessibilityElement(true); setAccessibilityRole(.image)
        setAccessibilityLabel("Clawd 桌宠")
        setAccessibilityHelp(InterfaceLanguage.text("可拖到桌面。"))
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func screenPoint(_ event:NSEvent)->CGPoint {
        // Pair each event's timestamp with its own position, rather than the
        // latest global cursor (which can be several coalesced events ahead).
        if let point=event.cgEvent?.location,let primary=NSScreen.screens.first {
            return CGPoint(x:point.x,y:primary.frame.maxY-point.y)
        }
        return window?.convertPoint(toScreen:event.locationInWindow) ?? NSEvent.mouseLocation
    }
    func applyInteractiveTransform(tilt: CGFloat, scaleX: CGFloat, scaleY: CGFloat, offsetX: CGFloat, hopY: CGFloat) {
        guard !pressed, !dragging, let layer = physicsContainer.layer else { return }
        let nearIdentity = abs(tilt) < 0.03 && abs(scaleX - 1) < 0.001 && abs(scaleY - 1) < 0.001 && abs(offsetX) < 0.03 && abs(hopY) < 0.03
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if nearIdentity {
            layer.transform = CATransform3DIdentity
        } else {
            let cx = bounds.midX, cy = bounds.height * 0.14
            var t = CATransform3DMakeTranslation(cx + offsetX, cy + hopY, 0)
            t = CATransform3DRotate(t, -tilt * .pi / 180, 0, 0, 1)
            t = CATransform3DScale(t, scaleX, scaleY, 1)
            t = CATransform3DTranslate(t, -cx, -cy, 0)
            layer.transform = t
        }
        CATransaction.commit()
    }
    func resetInteractiveTransform() {
        guard let layer = physicsContainer.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = CATransform3DIdentity
        CATransaction.commit()
    }
    private func setPressSquash(_ active: Bool) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = physicsContainer.layer else { return }
        let target: CATransform3D
        if active {
            let cx = bounds.midX, cy = bounds.height * 0.14
            var t = CATransform3DMakeTranslation(cx, cy, 0)
            t = CATransform3DScale(t, 1.045, 0.935, 1)
            t = CATransform3DTranslate(t, -cx, -cy, 0)
            target = t
        } else {
            target = CATransform3DIdentity
        }
        CATransaction.begin()
        CATransaction.setAnimationDuration(active ? 0.085 : 0.22)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.22, 0.75, 0.25, 1))
        layer.transform = target
        CATransaction.commit()
    }
    override func mouseDown(with event: NSEvent) {
        pressed = true
        setPressSquash(true)
        onPressDown?()
        downPoint = screenPoint(event); downOrigin = window?.frame.origin ?? .zero; dragging = false
        let local=artwork.convert(window?.convertPoint(fromScreen:downPoint) ?? .zero,from:nil)
        gripReference=local;gripPoint=artwork.materialPoint(at:local)
        onMotionPointer?("down",downPoint,event.timestamp)
        // AppKit clickCount can continue across a drag, another button or an
        // interrupted gesture. Only our own completed click can form a pair.
        pairedClick = desktopActionsEnabled && (lastClick.map { event.timestamp >= $0.time && event.timestamp - $0.time <= NSEvent.doubleClickInterval && hypot(downPoint.x - $0.point.x, downPoint.y - $0.point.y) <= 4 } ?? false)
        invalidatePendingClick()
    }
    override func mouseDragged(with event: NSEvent) {
        guard pressed else { return }
        let p = screenPoint(event)
        onMotionPointer?("move",p,event.timestamp)
        if !dragging, hypot(p.x-downPoint.x, p.y-downPoint.y) > 6 {
            setPressSquash(false)
            cancelClick(); dragging = true; onDragStart?()
        }
        if dragging { onDrag?(CGPoint(x: downOrigin.x+p.x-downPoint.x, y: downOrigin.y+p.y-downPoint.y)) }
    }
    override func mouseUp(with event: NSEvent) {
        guard pressed else { return }; pressed = false
        setPressSquash(false)
        onMotionPointer?("up",screenPoint(event),event.timestamp)
        gripPoint=nil;gripReference=nil
        if dragging { dragging = false; cancelClick(); onDragEnd?(); return }
        guard desktopActionsEnabled else { cancelClick(); return }
        if pairedClick { cancelClick(); onDoubleClick?(); return }
        let left = convert(event.locationInWindow, from: nil).x < bounds.midX
        lastClick = (event.timestamp, downPoint)
        let generation = clickGeneration
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.desktopActionsEnabled, self.clickGeneration == generation, !self.dragging else { return }
            self.click = nil; self.lastClick = nil; self.onClick?(left)
        }
        click = item
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: item)
    }
    override func rightMouseDown(with event: NSEvent) { cancelClick(); if desktopActionsEnabled { onMenu?(event) } }
    override func scrollWheel(with event: NSEvent) {
        guard desktopActionsEnabled, !dragging else { return }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        guard abs(dx) > 0.4 || abs(dy) > 0.4 else { return }
        onScrollNudge?(dx, dy)
    }
    override func accessibilityPerformPress() -> Bool { cancelClick(); guard desktopActionsEnabled else { return false }; onClick?(true); return true }
    override func accessibilityPerformShowMenu() -> Bool {
        guard desktopActionsEnabled, let event = NSApp.currentEvent else { return false }; cancelClick(); onMenu?(event); return true
    }
    private func invalidatePendingClick() { clickGeneration += 1; click?.cancel(); click = nil }
    func cancelClick() { invalidatePendingClick(); lastClick = nil; pairedClick = false }
    func cancelGesture() { pressed = false; dragging = false; setPressSquash(false); gripPoint=nil;gripReference=nil; cancelClick() }
}

/// Carbon hot-key registration works without global keyboard monitoring or an
/// Accessibility grant. Registration failures are exposed in Settings.
final class ClawdGlobalShortcuts {
    var onTrigger: ((UInt32) -> Void)?
    var onDictation: ((Bool) -> Void)?
    private var keys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private(set) var available = true
    init() {
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard result == noErr, key.signature == 0x434c4458 else { return OSStatus(eventNotHandledErr) }
            let target = Unmanaged<ClawdGlobalShortcuts>.fromOpaque(context).takeUnretainedValue()
            let id = key.id
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async {
                if id == 3 { target.onDictation?(pressed) }
                else if pressed { target.onTrigger?(id) }
            }
            return noErr
        }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        available = status == noErr
        if available {
            for (id, code) in [(UInt32(1), UInt32(kVK_Space)), (UInt32(2), UInt32(kVK_Return)), (UInt32(3), UInt32(kVK_ANSI_D))] {
                var ref: EventHotKeyRef?
                let result = RegisterEventHotKey(code, UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x434c4458, id: id), GetApplicationEventTarget(), 0, &ref)
                if result == noErr, let ref { keys.append(ref) } else { available = false }
            }
        }
    }
    func stop() {
        keys.forEach { UnregisterEventHotKey($0) }; keys = []
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
    deinit { stop() }
}

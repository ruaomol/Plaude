import AppKit
import SwiftUI
import Combine
import PiKit

private final class ClawdCallPanel: NSPanel, ClawdInputFocusOwner {
    struct InputIdentity:Equatable { let profile:String;let session:String?;let revision:UInt64 }
    var inputIdentity:(()->InputIdentity?)?
    private var pendingInput:InputIdentity?
    private weak var input:ComposerTextView?
    var presentationEscape: (() -> Bool)?
    var interaction: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    func focusEditor(acquireKey:Bool=false) {
        guard let owner=inputIdentity?() else { return }
        pendingInput=owner
        if acquireKey { makeKeyAndOrderFront(nil) }
        resolveInputFocus()
    }
    func cancelInputFocus() { pendingInput=nil }
    func inputReady(_ editor:ComposerTextView) {
        input=editor
        guard let owner=pendingInput else { return }
        guard inputIdentity?() == owner else { pendingInput=nil;return }
        guard isKeyWindow,isVisible,!ignoresMouseEvents,editor.window === self,
              editor.isEditable,!editor.isHiddenOrHasHiddenAncestor,!editor.visibleRect.isEmpty else { return }
        if firstResponder === editor || makeFirstResponder(editor) { pendingInput=nil }
    }
    func resolveInputFocus() { if pendingInput != nil,let input { inputReady(input) } }
    override func becomeKey() { super.becomeKey();resolveInputFocus() }
    override func resignKey() { cancelInputFocus();super.resignKey() }
    override func sendEvent(_ event:NSEvent) {
        if [.keyDown,.leftMouseDown,.rightMouseDown,.scrollWheel].contains(event.type) { interaction?() }
        super.sendEvent(event)
    }
    override func cancelOperation(_ sender: Any?) {
        if presentationEscape?() != true { super.cancelOperation(sender) }
    }
}

@MainActor final class ClawdCallWindow: NSObject, NSWindowDelegate {
    let controller: ClawdCallController
    let companion = ClawdCompanionPresentation()
    var onOpenMain: (() -> Void)?
    var onVisibilityChanged: (() -> Void)?
    var onCompanionWillCollapse: (() -> Void)?
    var isDesktopObservationCloaked: ((NSWindow) -> Bool)?
    private var companionAnchor: CGRect?
    private weak var companionOwner: NSWindow?
    private var companionBodyWidth: CGFloat = 40
    private var returningToCompanion = false
    private var visibilityTimer: Timer?
    private enum FadeReason { case collapse, ended }
    private var fadeReason: FadeReason?
    private var hidingPresentation: Bool { fadeReason != nil }
    private var projectionScheduled = false
    private var projectedPhase: ClawdCallController.Phase?
    private(set) var window: NSWindow?
    private let screens: () -> [ClawdDesktopScreen]
    private var subscriptions = Set<AnyCancellable>()
    private var frameTimer: Timer?
    private var frameSpring: ClawdSurfaceSpring?
    private var animatedFrame: CGRect?
    private var targetFrame: CGRect?
    private var localClick: Any?
    private var globalClick: Any?
    private var dismissalEpoch=UUID()
    private var screenObserver: NSObjectProtocol?
    private let observeGlobalClicks: (@escaping (NSEvent) -> Void) -> Any?
    private var reduced: Bool { InterfaceMotion.reduced(mode:controller.preferences.motion,system:NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
    init(controller: ClawdCallController, screens: @escaping () -> [ClawdDesktopScreen] = { ClawdDesktopScreen.current }, observeGlobalClicks: @escaping (@escaping (NSEvent) -> Void) -> Any? = { NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown],handler:$0) }) {
        self.controller = controller
        self.observeGlobalClicks=observeGlobalClicks
        self.screens=screens
        super.init()
        companion.onShow = { [weak self] pin in self?.showCompanion(pin: pin) }
        companion.onRequestEditorFocus = { [weak self] in
            guard let self, self.companion.composing, self.window?.isKeyWindow == true else { return }
            (self.window as? ClawdCallPanel)?.focusEditor()
        }
        companion.onWillNavigate = { [weak self] in
            guard let self else { return }
            self.controller.companionDictation.cancel()
            (self.window as? ClawdCallPanel)?.cancelInputFocus()
            let store=self.controller.permissionStore
            if let request=store.referenceMenu,request.externalPresentation,
               self.containsPresentationWindow(request.sourceView?.window) { request.closePresentation?() }
            self.window?.makeFirstResponder(nil)
        }
        companion.onWillCollapse = { [weak self] in
            guard let self else { return }
            self.controller.companionDictation.cancel()
            self.onCompanionWillCollapse?()
            (self.window as? ClawdCallPanel)?.cancelInputFocus()
            self.window?.makeFirstResponder(nil)
            self.window?.ignoresMouseEvents = true
        }
        companion.onCollapse = { [weak self] in self?.collapseCompanion() }
        companion.objectWillChange.sink { [weak self] in self?.scheduleProjection() }.store(in: &subscriptions)
        controller.objectWillChange.sink { [weak self] in self?.scheduleProjection() }.store(in: &subscriptions)
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutPresentation() }
        }
    }
    private func scheduleProjection() {
        guard !projectionScheduled else { return }
        projectionScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.projectionScheduled = false
            self.synchronizePresentation()
        }
    }
    func synchronizePresentation() {
        guard companion.visible else { return }
        if controller.phase == .ended, projectedPhase != .ended, controller.error == nil {
            companion.collapse()
        }
        projectedPhase = controller.phase
        if companion.dragging { (window as? ClawdCallPanel)?.cancelInputFocus() }
        layoutPresentation()
    }

    func anchorCompanion(to frame: CGRect,owner:NSWindow? = nil,bodyWidth:CGFloat? = nil) {
        let width=bodyWidth ?? frame.width
        guard companionAnchor != frame || companionOwner !== owner || companionBodyWidth != width else { return }
        companionAnchor=frame;companionOwner=owner;companionBodyWidth=width
        guard companion.visible else { return }
        if let window,window.isVisible,let owner,owner.isVisible,
           let screen=screens().first(where:{$0.visibleFrame.contains(CGPoint(x:frame.midX,y:frame.midY))}) {
            let drawn=frameSpring?.sample(at:ProcessInfo.processInfo.systemUptime).frame.size ?? window.frame.size
            let attached=ClawdSurfacePlacement.attached(to:frame,size:drawn,in:screen.visibleFrame,preferredTailOnTop:companion.tailOnTop)
            if !returningToCompanion,attached.tailOnTop == companion.tailOnTop {
                // A carried child already moved with its owner. Reattach using
                // this same frame's torso; translation never restarts sizing.
                applyFrame(attached.frame,display:false);updateCompanionGeometry(attached,screen:screen.visibleFrame)
                return
            }
            if !returningToCompanion { returningToCompanion=true;companion.attachment(false) }
        }
        layoutPresentation()
    }
    func observeCompanionCursor(_ point:CGPoint) {
        guard let window,window.isVisible else { return }
        companion.observeCursor(point,in:window.frame)
    }
    func showCompanion(pin: Bool = true) {
        let wasVisible=window?.isVisible == true
        revealWindow()
        onVisibilityChanged?();prepareWindow()
        if let owner=companionOwner,owner.isVisible,let window,window.parent !== owner { window.parent?.removeChildWindow(window);window.level=owner.level;owner.addChildWindow(window,ordered:.above) }
        if !wasVisible,window != nil,let anchor=companionAnchor,
           let screen=screens().first(where:{$0.visibleFrame.contains(CGPoint(x:anchor.midX,y:anchor.midY))}) {
            let attached=ClawdSurfacePlacement.attached(to:anchor,size:companion.contentSize,in:screen.visibleFrame)
            stopFrameMotion();applyFrame(attached.frame,display:false);updateCompanionGeometry(attached,screen:screen.visibleFrame)
        }
        if pin { controller.startText(); window?.makeKeyAndOrderFront(nil) }
        else { window?.orderFrontRegardless() }
        layoutPresentation()
        if pin { (window as? ClawdCallPanel)?.focusEditor(acquireKey:true) }
        onVisibilityChanged?()
    }
    private func prepareWindow() {
        if window == nil {
            let initial=companion.contentSize
            let window=ClawdCallPanel(contentRect:CGRect(origin:.zero,size:initial),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            window.identifier=NSUserInterfaceItemIdentifier("PlaudeClawdCall")
            window.appearance = controller.preferences.appearance == "system" ? nil : NSAppearance(named: controller.preferences.appearance == "dark" ? .darkAqua : .aqua)
            window.title="Clawd";window.isReleasedWhenClosed=false;window.level = .floating;window.delegate=self
            window.backgroundColor = .clear;window.isOpaque=false;window.hasShadow = false
            window.isMovable=true;window.isMovableByWindowBackground=true;window.hidesOnDeactivate=false;window.becomesKeyOnlyIfNeeded=false
            window.inputIdentity = { [weak self] in
                guard let self,self.self.companion.visible,!self.companion.dragging,
                      !self.hidingPresentation,self.controller.medium == .text else { return nil }
                return .init(profile:self.controller.permissionStore.profile,session:self.controller.session,revision:self.companion.revision)
            }
            window.isMovable = false
            window.isMovableByWindowBackground = false
            window.collectionBehavior=[.fullScreenAuxiliary,.moveToActiveSpace]
            let host = ClawdSurfaceHosting(rootView: ClawdCompanionView(call: controller, presentation: companion,
                openMain: { [weak self] in self?.onOpenMain?() }))
            // Native measurement and the anchored spring own the frame. A
            // GeometryReader has no intrinsic size and must not resize NSPanel.
            host.sizingOptions=[];window.contentView=host
            window.interaction = { [weak self] in self?.companion.touch() }
            window.presentationEscape = { [weak self] in
                guard let self else { return false }
                    if self.controller.companionDictation.voice.active { self.controller.companionDictation.cancel() }
                    else { self.companion.back() }
                    return true
            }
            self.window=window
        }
    }
    func close() {
        controller.end()
        hideWindow()
    }
    private func stopVisibilityMotion(resetAlpha: Bool) {
        visibilityTimer?.invalidate(); visibilityTimer = nil; fadeReason = nil
        if resetAlpha { window?.alphaValue = 1 }
    }
    private func revealWindow() {
        window?.ignoresMouseEvents = companion.dragging
        let alpha = window?.alphaValue ?? 1
        stopVisibilityMotion(resetAlpha: false)
        if let window, window.isVisible, alpha < 1, !reduced { animateOpacity(to: 1, duration: 0.12) }
        else { window?.alphaValue = 1 }
    }
    private func hideWindow() {
        window?.orderOut(nil); stopVisibilityMotion(resetAlpha: true)
        stopFrameMotion(); removeDismissalMonitors()
    }
    private func animateOpacity(to target: CGFloat, duration: TimeInterval, reason: FadeReason? = nil) {
        guard let window else { return }
        stopVisibilityMotion(resetAlpha: false); fadeReason = reason
        let hide = reason != nil
        let started = ProcessInfo.processInfo.systemUptime, alpha = window.alphaValue
        guard !reduced else {
            if hide { hideWindow(); onVisibilityChanged?() } else { window.alphaValue = target }
            return
        }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self, let window = self.window else { return }
            let progress = min(1, (ProcessInfo.processInfo.systemUptime - started) / duration)
            window.alphaValue = alpha + (target - alpha) * (1 - pow(1 - progress, 2))
            if progress >= 1 {
                self.stopVisibilityMotion(resetAlpha: false)
                if hide { self.hideWindow(); self.onVisibilityChanged?() }
            }
        } }
        visibilityTimer = timer; RunLoop.main.add(timer, forMode: .common)
    }
    private func fadeOut(duration: TimeInterval, reason: FadeReason) {
        guard window?.isVisible == true else { return }
        stopFrameMotion(); removeDismissalMonitors(); animateOpacity(to: 0, duration: duration, reason: reason)
    }
    private func collapseCompanion() {
        controller.typingInput = false; fadeOut(duration: 0.12, reason: .collapse)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { close();return false }
    private func applyFrame(_ frame: CGRect, display: Bool) {
        window?.setFrame(frame, display: display)
        companion.draw(frame.size)
    }

    private func layoutPresentation() {
        guard let window, companion.visible, !hidingPresentation else { return }
        let available = screens()
        guard let screen = available.first else { return }
            if companion.visible { installDismissalMonitors() } else { removeDismissalMonitors() }
            companion.draw(window.frame.size)
            if let owner=companionOwner,owner.isVisible,window.parent !== owner { window.parent?.removeChildWindow(window);window.level=owner.level;owner.addChildWindow(window,ordered:.above) }
            let anchor=companionAnchor ?? CGRect(x:screen.visibleFrame.midX,y:screen.visibleFrame.midY,width:1,height:1)
            let bounds=available.first(where:{$0.visibleFrame.contains(CGPoint(x:anchor.midX,y:anchor.midY))})?.visibleFrame ?? screen.visibleFrame
            let attached=ClawdSurfacePlacement.attached(to:anchor,size:companion.contentSize,in:bounds,preferredTailOnTop:window.isVisible ? companion.tailOnTop:nil)
            if attached.tailOnTop != companion.tailOnTop,!reduced { returningToCompanion=true;companion.attachment(false) }
            updateCompanionGeometry(attached,screen:bounds);move(to:attached.frame)
    }
    private func updateCompanionGeometry(_ attached:ClawdSurfacePlacement,screen:CGRect) {
        companion.geometry(width:companionBodyWidth,tail:attached.tailX,onTop:attached.tailOnTop,maximumHeight:companionHeight(onTop:attached.tailOnTop,screen:screen))
    }
    private func companionHeight(onTop:Bool,screen:CGRect)->CGFloat {
        guard let anchor=companionAnchor else { return min(420,screen.height-24) }
        // Available space depends on the torso, never on the spring's current
        // small frame; otherwise expansion can clip the footer or cap itself.
        return min(420,ClawdSurfacePlacement.availableHeight(to:anchor,in:screen,tailOnTop:onTop))
    }
    private func stopFrameMotion() { frameTimer?.invalidate();frameTimer=nil;frameSpring=nil;animatedFrame=nil;targetFrame=nil }
    private func move(to destination: CGRect) {
        guard let window else { return }
        if !returningToCompanion,frameSpring != nil,targetFrame?.size == destination.size {
            // Only the anchor moved. Keep the original dimension spring and
            // its velocity; every timer frame projects onto the latest torso.
            targetFrame=destination;return
        }
        if frameSpring == nil, window.frame == destination { targetFrame = destination; return }
        if targetFrame == destination, frameSpring != nil || window.frame == destination { return }
        let now=ProcessInfo.processInfo.systemUptime
        let moved=animatedFrame.map { abs($0.minX-window.frame.minX)+abs($0.minY-window.frame.minY)+abs($0.width-window.frame.width)+abs($0.height-window.frame.height)>3 } ?? false
        let current=moved ? nil:frameSpring?.sample(at:now)
        targetFrame=destination
        guard !reduced,window.frame != destination else {
            frameTimer?.invalidate();frameTimer=nil;frameSpring=nil
            returningToCompanion=false;companion.attachment(true)
            applyFrame(destination,display:true);return
        }
        let anchor: ClawdSurfaceSpring.Anchor = .topCenter
        frameSpring=ClawdSurfaceSpring(frame:current?.frame ?? window.frame,target:destination,velocity:current?.velocity(for:anchor) ?? .zero,at:now,anchor:anchor)
        animatedFrame=window.frame
        guard frameTimer == nil else { return }
        let timer=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self,let window=self.window,let spring=self.frameSpring,let destination=self.targetFrame else { return }
            let now=ProcessInfo.processInfo.systemUptime
            if self.reduced || spring.settled(at:now) {
                var final=destination
                if let anchor=self.companionAnchor,
                   let screen=self.screens().first(where:{$0.visibleFrame.contains(CGPoint(x:anchor.midX,y:anchor.midY))}) {
                    let attached=ClawdSurfacePlacement.attached(to:anchor,size:destination.size,in:screen.visibleFrame,preferredTailOnTop:self.companion.tailOnTop)
                    final=attached.frame;self.updateCompanionGeometry(attached,screen:screen.visibleFrame)
                }
                self.applyFrame(final,display:true)
                self.animatedFrame=window.frame
                self.returningToCompanion=false;self.companion.attachment(true)
                self.frameTimer?.invalidate();self.frameTimer=nil;self.frameSpring=nil
            } else {
                var frame=spring.sample(at:now).frame
                if let anchor=self.companionAnchor,
                   let screen=self.screens().first(where:{$0.visibleFrame.contains(CGPoint(x:anchor.midX,y:anchor.midY))}) {
                    let attached=ClawdSurfacePlacement.attached(to:anchor,size:frame.size,in:screen.visibleFrame,preferredTailOnTop:self.companion.tailOnTop)
                    if self.returningToCompanion {
                        // A moved phone flies back from its actual position;
                        // the tail reconnects only when it reaches the actor.
                        self.companion.geometry(width:self.companionBodyWidth,tail:anchor.midX-frame.minX,onTop:attached.tailOnTop,maximumHeight:self.companionHeight(onTop:attached.tailOnTop,screen:screen.visibleFrame))
                        self.companion.attachment(hypot(frame.minX-attached.frame.minX,frame.minY-attached.frame.minY)<10)
                    } else { frame=attached.frame;self.updateCompanionGeometry(attached,screen:screen.visibleFrame) }
                }
                self.applyFrame(frame,display:true)
                self.animatedFrame=window.frame
            }
        } }
        frameTimer=timer;RunLoop.main.add(timer,forMode:.common)
    }
    func containsPresentationWindow(_ candidate:NSWindow?)->Bool {
        var current=candidate
        while let node=current {
            if node === window || node === companionOwner { return true }
            current=node.parent
        }
        return false
    }
    private func installDismissalMonitors() {
        guard localClick == nil else { return }
        let epoch=dismissalEpoch,openedAt=ProcessInfo.processInfo.systemUptime
        localClick=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] event in
            if let self,self.dismissalEpoch == epoch,event.timestamp>openedAt { self.dismissFromOutside(event,global:false) };return event
        }
        globalClick=observeGlobalClicks { [weak self] event in
            MainActor.assumeIsolated {
                if let self,self.dismissalEpoch == epoch,event.timestamp>openedAt { self.dismissFromOutside(event,global:true) }
            }
        }
    }
    private func dismissFromOutside(_ event: NSEvent, global: Bool) {
        guard window?.isVisible == true, NSApp.modalWindow == nil else { return }
        if !global {
            if containsPresentationWindow(event.window) { return }
                var owner = event.window
                while let current = owner {
                    if current === companionOwner { return }
                    owner = current.parent ?? current.sheetParent
                }
        }
            if companion.visible { companion.collapse() }
    }
    private func removeDismissalMonitors() {
        dismissalEpoch=UUID()
        if let localClick { NSEvent.removeMonitor(localClick) };localClick=nil
        if let globalClick { NSEvent.removeMonitor(globalClick) };globalClick=nil
    }
    deinit {
        frameTimer?.invalidate(); visibilityTimer?.invalidate()
        if let localClick { NSEvent.removeMonitor(localClick) }
        if let globalClick { NSEvent.removeMonitor(globalClick) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }
}

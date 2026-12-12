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
    var usesIslandPlacement=false
    var usesCameraPresentation=false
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
        if usesCameraPresentation, event.type == .keyDown, event.keyCode == 53, presentationEscape?() == true { return }
        if [.keyDown,.leftMouseDown,.rightMouseDown,.scrollWheel].contains(event.type) { interaction?() }
        super.sendEvent(event)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        usesIslandPlacement ? frameRect:super.constrainFrameRect(frameRect,to:screen)
    }
    override func cancelOperation(_ sender: Any?) {
        if presentationEscape?() != true { super.cancelOperation(sender) }
    }
}

@MainActor final class ClawdCallWindow: NSObject, NSWindowDelegate {
    let controller: ClawdCallController
    let presentation: ClawdCallIslandPresentation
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
    private var projectedMedium: ClawdCallController.Medium?
    private var projectedPhase: ClawdCallController.Phase?
    private var projectedSharing = false
    private var projectedSource: ClawdScreenShare.Source?
    private var placedSource: ClawdScreenShare.Source?
    private var placedSourceLifetime = ""
    private var frameMutationDepth = 0
    private(set) var window: NSWindow?
    private let frameName: String
    private var conversationFrame: CGRect?
    private var liveStageFrame: CGRect?
    private var renderedLiveStage = false
    private var cameraFrame: CGRect?
    private var cameraLifetime: String?
    private var placement=ClawdCallIslandPlacement()
    private var placementLifetime=""
    private var islandScreen: ClawdCallIslandScreen?
    private var sideFlyout:ClawdCallSideFlyoutWindow?
    private final class SideAnchor { weak var view:NSView?;init(_ view:NSView) { self.view=view } }
    private var sideAnchors:[ClawdCallIslandPresentation.Tray:SideAnchor]=[:]
    private var sideKeyRequested=false
    private var dragOffset: CGPoint?
    private var islandDragSize:CGSize?
    private let screens: () -> [ClawdCallIslandScreen]
    private var renderedMode = ClawdCallIslandPresentation.Mode.conversation
    private var subscriptions = Set<AnyCancellable>()
    private var frameTimer: Timer?
    private var frameSpring: ClawdCallIslandSpring?
    private var animatedFrame: CGRect?
    private var targetFrame: CGRect?
    private var localClick: Any?
    private var globalClick: Any?
    private var dismissalEpoch=UUID()
    private var screenObserver: NSObjectProtocol?
    private let observeGlobalClicks: (@escaping (NSEvent) -> Void) -> Any?
    private var reduced: Bool { InterfaceMotion.reduced(mode:controller.preferences.motion,system:NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
    private var liveStageCall: Bool {
        presentation.liveStageLifetime == controller.lifetime && controller.voiceCall && controller.character != nil
    }
    private var fullLiveStage: Bool {
        presentation.mode == .conversation && liveStageCall
    }
    private var reviewingSharedInput: Bool {
        controller.screenAnnotationReview || controller.screenAnnotationRecording || controller.screenSelectionTranslation != nil
    }
    init(controller: ClawdCallController, presentation: ClawdCallIslandPresentation? = nil, frameAutosaveName: String = "ClawdCallWindow.v3", screens: @escaping () -> [ClawdCallIslandScreen] = { ClawdCallIslandScreen.current }, observeGlobalClicks: @escaping (@escaping (NSEvent) -> Void) -> Any? = { NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown],handler:$0) }) {
        let presentation = presentation ?? ClawdCallIslandPresentation()
        self.controller=controller;self.presentation=presentation;frameName=frameAutosaveName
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
            guard let self, self.presentation.mode == .companion else { return }
            self.controller.companionDictation.cancel()
            self.onCompanionWillCollapse?()
            (self.window as? ClawdCallPanel)?.cancelInputFocus()
            self.window?.makeFirstResponder(nil)
            self.window?.ignoresMouseEvents = true
        }
        companion.onCollapse = { [weak self] in self?.collapseCompanion() }
        companion.objectWillChange.sink { [weak self] in self?.scheduleProjection() }.store(in: &subscriptions)
        presentation.requestKey = { [weak self] in
            guard let self, self.controller.voiceCall, self.presentation.mode == .island, self.window?.isVisible == true else { return }
            if self.presentation.edge != .top { self.sideKeyRequested=true }
            else { self.window?.makeKeyAndOrderFront(nil) }
        }
        presentation.didReturnToConversation = { [weak self] in self?.restoreVoiceWindow() }
        presentation.onSharingTrayDismissed = { [weak controller] in
            guard let controller, controller.screenAnnotationReview else { return }
            controller.keepScreenAnnotationDraft()
        }
        presentation.registerSideAnchor = { [weak self] tray,view in
            guard let self,self.sideAnchors[tray]?.view !== view else { return }
            self.sideAnchors[tray]=SideAnchor(view);self.scheduleProjection()
        }
        presentation.beginDrag = { [weak self] in self?.beginIslandDrag(at:$0) }
        presentation.prepareIsland = { [weak self] in
            guard let self,!self.presentation.sharing,self.placementLifetime != self.controller.lifetime else { return }
            let frame=self.window?.frame ?? .zero
            self.placement.selectVoice(screens:self.screens(),fallback:CGPoint(x:frame.midX,y:frame.midY))
            self.placementLifetime=self.controller.lifetime
        }
        presentation.updateDrag = { [weak self] in self?.updateIslandDrag(at:$0) }
        presentation.endDrag = { [weak self] in self?.endIslandDrag(at:$0) }
        // Read one current projection after Published has committed. Queuing
        // individual medium/source/phase values can replay an obsolete island
        // or steal focus after a newer handoff has already finished.
        controller.objectWillChange.sink { [weak self] in self?.scheduleProjection() }.store(in: &subscriptions)
        presentation.objectWillChange.sink { [weak self] in self?.scheduleProjection() }.store(in: &subscriptions)
        screenObserver=NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.cancelIslandDrag()
                if self.renderedMode == .camera, self.presentation.mode == .camera { self.placeCamera() }
                else { self.layoutPresentation() }
            }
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
    /// Called synchronously before the desktop owner hides/restores its actor,
    /// and coalesced after controller updates for standalone window hosts.
    func synchronizePresentation() {
        let medium = controller.medium, phase = controller.phase
        let mediumChanged = projectedMedium != medium, phaseChanged = projectedPhase != phase
        projectedMedium = medium; projectedPhase = phase
        let resuming = phaseChanged && controller.active && fadeReason == .ended && window?.isVisible == true
        if resuming { revealWindow() }
        if mediumChanged {
            presentation.preferredConversation = medium == .text ? .companion : .conversation
            if medium == .voice {
                if let window { (window as? ClawdCallPanel)?.cancelInputFocus();window.parent?.removeChildWindow(window); window.makeFirstResponder(nil) }
                companion.suspend()
            }
            // Text owns its anchored companion even when voice was compact
            // without capture. Sharing state must not decide the medium.
            if medium == .text { presentation.showCompanion() }
            else if presentation.mode != .island { presentation.showVoice() }
        }
        let sharing = controller.voiceCall && controller.screenShare.sharing
        if mediumChanged || projectedSharing != sharing {
            projectedSharing = sharing
            presentation.sharingChanged(sharing, keepConversation: fullLiveStage)
        }
        if projectedSource != controller.screenShare.source ||
           (controller.screenShare.source != nil && placedSourceLifetime != controller.lifetime) {
            projectedSource = controller.screenShare.source
            // Stopping capture changes the service, not the user's chosen
            // call surface or dock. A newly chosen source still selects it.
            if let projectedSource { sharingSourceChanged(projectedSource) }
        }
        presentation.decisionChanged(controller.active ? controller.pendingDecisionID : nil)
        if presentation.mode == .camera, !liveStageCall || controller.hasPendingDecision || reviewingSharedInput {
            presentation.showVoice()
            if fullLiveStage, !controller.hasPendingDecision, reviewingSharedInput { presentation.openLiveStageSharing() }
        }
        let busy: [ClawdCallActivityState] = [.receiving, .transcribing, .thinking, .speaking]
        presentation.updateCaption(controller.active ? controller.displayContent : .signal, busy: busy.contains(controller.activity),
            messageID: controller.displayMessageID, receiving: controller.active && controller.activity == .receiving)
        if phaseChanged, phase == .ended {
            presentation.sharingChanged(false)
            if presentation.mode == .island { presentation.showConversation() }
            if controller.error != nil, window?.isVisible == true {
                // A failed dial stays visible instead of fading out like a hangup.
                layoutPresentation(); return
            }
            returnToPet(); return
        }
        if (mediumChanged || resuming), medium == .text, controller.active, window?.isVisible == true {
            // Returning from the phone is an explicit text-input entry. A
            // pinned history/reply page alone must never hide the editor here.
            companion.navigate(.conversation);companion.show(pin:true)
        }
        if presentation.mode == .companion {
            if companion.dragging { (window as? ClawdCallPanel)?.cancelInputFocus() }
            if let editor=window?.firstResponder as? ComposerTextView,
               companion.dragging || !editor.isEditable || editor.isHiddenOrHasHiddenAncestor || editor.visibleRect.isEmpty { window?.makeFirstResponder(nil) }
        }
        layoutPresentation()
    }
    /// An external gesture can reveal the existing tray while the target keeps
    /// the keyboard. The editor acquires focus only when the user clicks it.
    func presentScreenSelection() {
        guard controller.voiceCall, !controller.hasPendingDecision else { return }
        if window?.isVisible != true {
            revealWindow()
            prepareWindow()
            window?.orderFrontRegardless()
        }
        if fullLiveStage || presentation.mode == .camera && liveStageCall {
            if presentation.mode == .camera { presentation.showVoice() }
            presentation.openLiveStageSharing()
            layoutPresentation()
            return
        }
        if presentation.mode != .island { presentation.showIsland() }
        presentation.open(.sharing,requestingKey:false)
        layoutPresentation()
    }
    func show() {
        if controller.medium == .text { revealWindow() }
        // An explicit reveal samples the current service. Rapid end/redial
        // can coalesce the ended phase; a previous call's presentation must
        // not leave the new ordinary phone using co-watching artwork.
        presentation.sharingChanged(controller.voiceCall && controller.screenShare.sharing, keepConversation: fullLiveStage)
        if controller.medium == .text { presentation.showCompanion() } else { presentation.showVoice() }
        if controller.medium == .voice {
            restoreVoiceWindow()
        } else {
            prepareWindow()
            window?.makeKeyAndOrderFront(nil)
            layoutPresentation();onVisibilityChanged?()
        }
    }
    private func restoreVoiceWindow() {
        guard controller.medium == .voice, presentation.mode == .conversation else { return }
        prepareWindow()
        guard let window else { return }
        // The island and the phone are the same NSPanel. Retire the small
        // surface's frame/visibility transitions before handing it back.
        // Do not override an active desktop observation's temporary cloak.
        if isDesktopObservationCloaked?(window) != true {
            stopVisibilityMotion(resetAlpha: true)
            window.ignoresMouseEvents = false
        }
        window.parent?.removeChildWindow(window)
        if !window.isVisible { window.orderFrontRegardless() }
        layoutPresentation()
        if isDesktopObservationCloaked?(window) != true { window.makeKeyAndOrderFront(nil) }
        onVisibilityChanged?()
    }
    func anchorCompanion(to frame: CGRect,owner:NSWindow? = nil,bodyWidth:CGFloat? = nil) {
        let width=bodyWidth ?? frame.width
        guard companionAnchor != frame || companionOwner !== owner || companionBodyWidth != width else { return }
        companionAnchor=frame;companionOwner=owner;companionBodyWidth=width
        guard companion.visible else { return }
        if presentation.mode == .companion,let window,window.isVisible,let owner,owner.isVisible,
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
        guard presentation.mode == .companion,let window,window.isVisible else { return }
        companion.observeCursor(point,in:window.frame)
    }
    func showCompanion(pin: Bool = true) {
        let wasVisible=window?.isVisible == true
        revealWindow()
        guard !controller.voiceCall else { show(); return }
        presentation.showCompanion();onVisibilityChanged?();prepareWindow()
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
    private static let phoneSize = CGSize(width: 386, height: 798)
    private func prepareWindow() {
        if window == nil {
            let initial=presentation.mode == .companion ? companion.contentSize:Self.phoneSize
            let window=ClawdCallPanel(contentRect:CGRect(origin:.zero,size:initial),styleMask:[.borderless,.nonactivatingPanel,.resizable],backing:.buffered,defer:false)
            window.identifier=NSUserInterfaceItemIdentifier("PlaudeClawdCall")
            window.appearance = controller.preferences.appearance == "system" ? nil : NSAppearance(named: controller.preferences.appearance == "dark" ? .darkAqua : .aqua)
            window.title="Clawd";window.isReleasedWhenClosed=false;window.level = .floating;window.delegate=self
            window.backgroundColor = .clear;window.isOpaque=false;window.hasShadow = presentation.mode == .conversation
            window.isMovable=true;window.isMovableByWindowBackground=true;window.hidesOnDeactivate=false;window.becomesKeyOnlyIfNeeded=false
            window.inputIdentity = { [weak self] in
                guard let self,self.presentation.mode == .companion,self.companion.visible,!self.companion.dragging,
                      !self.hidingPresentation,self.controller.medium == .text else { return nil }
                return .init(profile:self.controller.permissionStore.profile,session:self.controller.session,revision:self.companion.revision)
            }
            window.contentMinSize=presentation.mode == .companion ? .zero:NSSize(width:320,height:360)
            if presentation.mode == .companion { window.styleMask.remove(.resizable);window.isMovable=false;window.isMovableByWindowBackground=false }
            window.collectionBehavior=[.fullScreenAuxiliary,.moveToActiveSpace]
            let host=ClawdSurfaceHosting(rootView:ClawdCallWindowSurface(call:controller,presentation:presentation,companion:companion,close:{ [weak self] in self?.close() },openMain: { [weak self] in self?.onOpenMain?() }))
            // Native measurement and the anchored spring own the frame. A
            // GeometryReader has no intrinsic size and must not resize NSPanel.
            host.sizingOptions=[];window.contentView=host
            window.interaction = { [weak self] in self?.companion.touch() }
            window.presentationEscape = { [weak self] in
                guard let self else { return false }
                if self.presentation.mode == .camera {
                    self.presentation.showVoice();self.layoutPresentation();return true
                }
                if self.presentation.mode == .companion {
                    if self.controller.companionDictation.voice.active { self.controller.companionDictation.cancel() }
                    else { self.companion.back() }
                    return true
                }
                guard self.presentation.mode == .island else { return false }; self.presentation.dismiss();return true
            }
            if window.setFrameUsingName(frameName), window.frame.width >= 320, window.frame.height >= 360 {
                conversationFrame = window.frame
            } else if presentation.mode != .companion { window.center() }
            self.window=window
        }
    }
    func close() {
        controller.end();controller.music.stop();presentation.showConversation()
        hideWindow()
    }
    private func stopVisibilityMotion(resetAlpha: Bool) {
        visibilityTimer?.invalidate(); visibilityTimer = nil; fadeReason = nil
        if resetAlpha { window?.alphaValue = 1 }
    }
    private func revealWindow() {
        window?.ignoresMouseEvents = presentation.mode == .companion && companion.dragging
        let alpha = window?.alphaValue ?? 1
        stopVisibilityMotion(resetAlpha: false)
        if let window, window.isVisible, alpha < 1, !reduced { animateOpacity(to: 1, duration: 0.12) }
        else { window?.alphaValue = 1 }
    }
    private func hideWindow() {
        sideFlyout?.hide(immediate:true)
        window?.orderOut(nil); stopVisibilityMotion(resetAlpha: true)
        cancelIslandDrag(); stopFrameMotion(); removeDismissalMonitors()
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
        sideFlyout?.hide(immediate:true)
        stopFrameMotion(); removeDismissalMonitors(); animateOpacity(to: 0, duration: duration, reason: reason)
    }
    private func collapseCompanion() {
        guard presentation.mode == .companion else { return }
        controller.typingInput = false; fadeOut(duration: 0.12, reason: .collapse)
    }
    private func returnToPet() { companion.suspend(); fadeOut(duration: 0.18, reason: .ended) }
    func windowShouldClose(_ sender: NSWindow) -> Bool { close();return false }
    func windowDidMove(_ notification: Notification) {
        if frameMutationDepth == 0, renderedMode == .camera, presentation.mode == .camera, let window {
            cameraFrame = window.frame
        } else { saveConversationFrame() }
    }
    func windowDidResize(_ notification: Notification) {
        if presentation.mode == .companion,let window { companion.draw(window.frame.size) }
        saveConversationFrame()
    }
    private func settleConversationControls() {
        guard let window, presentation.mode == .conversation, window.frame.width >= 320, window.frame.height >= 360 else { return }
        guard window.contentMinSize != NSSize(width: 320, height: 360) || !window.styleMask.contains(.resizable) else { return }
        mutateFrame { window.contentMinSize = NSSize(width: 320, height: 360); window.styleMask.insert(.resizable) }
    }
    private func saveConversationFrame() {
        guard frameMutationDepth == 0, let window, window.parent == nil,
              presentation.mode == .conversation, renderedMode == .conversation else { return }
        let current = window.frame, intended = targetFrame?.size ?? current.size
        // User dragging takes ownership even during the small opening frames.
        // Keep its top-left anchor while completing the intended phone size.
        stopFrameMotion()
        if current.width < 320 || current.height < 360 {
            let size = CGSize(width: max(320, intended.width), height: max(360, intended.height))
            let destination = CGRect(x: current.minX, y: current.maxY - size.height, width: size.width, height: size.height)
            if fullLiveStage { liveStageFrame = destination } else { conversationFrame = destination }
            move(to: destination); return
        }
        settleConversationControls()
        if fullLiveStage { liveStageFrame = current }
        else { conversationFrame = current; window.saveFrame(usingName: frameName) }
    }
    private func mutateFrame(_ body: () -> Void) {
        frameMutationDepth += 1; defer { frameMutationDepth -= 1 }; body()
    }
    private func applyFrame(_ requestedFrame: CGRect, display: Bool) {
        guard let window else { return }
        let side=presentation.mode == .island && presentation.edge != .top && dragOffset == nil
        // WindowServer commits whole-point panel frames. Project the artwork
        // from the same sample that AppKit receives.
        let frame = side ? ClawdCallSideIslandLayout.alignedSample(requestedFrame) : requestedFrame
        if side,let screen=islandScreen {
            // Commit the matching local anchor before AppKit lays out the new
            // bounds. Publishing after setFrame leaves SwiftUI one frame late.
            presentation.projectSideCharacter(frame.maxY-ClawdCallSideIslandLayout.anchor(screen:screen.visibleFrame,vertical:placement.vertical)-ClawdCallIslandLayout.margin)
        } else { presentation.projectSideCharacter(nil) }
        mutateFrame {
            window.setFrame(frame,display:side ? false:display)
            if side {
                window.contentView?.needsLayout=true;window.contentView?.layoutSubtreeIfNeeded()
                if display { window.displayIfNeeded() }
            }
        }
        if side { updateSideFlyout() }
    }
    private func layoutPresentation() {
        guard let window, window.isVisible, !hidingPresentation else { return }
        let island=presentation.mode == .island
        let camera=presentation.mode == .camera
        let modeChanged=renderedMode != presentation.mode
        if !island { cancelIslandDrag() }
        guard dragOffset == nil else { return }
        if presentation.mode != .conversation, renderedMode == .conversation {
            let intended = targetFrame ?? window.frame
            if intended.width >= 320, intended.height >= 360 {
                if renderedLiveStage { liveStageFrame = intended } else { conversationFrame = intended }
            }
        } else if presentation.mode == .conversation, renderedMode == .conversation, renderedLiveStage != fullLiveStage {
            let intended = targetFrame ?? window.frame
            if intended.width >= 320, intended.height >= 360 {
                if renderedLiveStage { liveStageFrame = intended } else { conversationFrame = intended }
            }
        }
        let restoringPhone = presentation.mode == .conversation && renderedMode == .island
        if !island,renderedMode == .island { sideFlyout?.hide(immediate:true);removeDismissalMonitors() }
        if modeChanged {
            mutateFrame {
                let movable=presentation.mode == .conversation || camera
                returningToCompanion=presentation.mode == .companion && window.isVisible && !reduced
                companion.attachment(!returningToCompanion)
                (window as? ClawdCallPanel)?.usesIslandPlacement=island || presentation.mode == .companion
                (window as? ClawdCallPanel)?.usesCameraPresentation=camera
                window.contentMinSize = .zero
                window.isMovable = movable;window.isMovableByWindowBackground = movable;window.hasShadow = movable
                window.collectionBehavior=island || camera ? [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]:[.fullScreenAuxiliary,.moveToActiveSpace]
                window.styleMask.remove(.resizable)
            }
        }
        if camera {
            renderedMode = .camera
            if modeChanged || cameraFrame == nil {
                window.parent?.removeChildWindow(window);window.level = .floating
                removeDismissalMonitors();placeCamera()
            }
            return
        }
        let available=screens()
        let fallback=CGPoint(x:window.frame.midX,y:window.frame.midY)
        let screen=placement.resolve(in:available,fallback:fallback)
        guard let screen else { return }
        renderedMode=presentation.mode
        // The phone needs its real bounds for layout and hit testing. A
        // spring starting at the island's 64pt rail leaves the new phone
        // clipped to island geometry while AppKit changes window behavior.
        func placeConversation(_ destination: CGRect) {
            if restoringPhone {
                stopFrameMotion()
                applyFrame(destination,display:true)
                settleConversationControls()
            } else { move(to:destination) }
        }
        if island {
            window.parent?.removeChildWindow(window); window.level = .floating
            islandScreen=screen
            let compactSharing=(presentation.tray == nil || presentation.tray == .sharing) && controller.showsActiveScreenShareControls && !presentation.hasCollapsedPermission
            presentation.setEdge(placement.edge,
                sideHoverHeight:placement.frame(screen:screen.visibleFrame,expanded:true,tray:nil,measuredHeight:nil,caption:false,permission:false).height,
                topExpandedWidth:ClawdCallIslandLayout.expandedWidth(screenWidth:screen.visibleFrame.width,compactSharing:compactSharing))
            move(to:placement.frame(screen:screen.visibleFrame,expanded:presentation.expanded,tray:presentation.tray,measuredHeight:presentation.measuredTrayHeight,caption:presentation.hasCaptionLine,permission:presentation.hasCollapsedPermission,captionHeight:presentation.measuredCaptionHeight,compactSharing:compactSharing))
            updateSideFlyout()
            if presentation.tray != nil { installDismissalMonitors() } else { removeDismissalMonitors() }
        } else if presentation.mode == .companion {
            if companion.visible { installDismissalMonitors() } else { removeDismissalMonitors() }
            companion.draw(window.frame.size)
            if let owner=companionOwner,owner.isVisible,window.parent !== owner { window.parent?.removeChildWindow(window);window.level=owner.level;owner.addChildWindow(window,ordered:.above) }
            let anchor=companionAnchor ?? CGRect(x:screen.visibleFrame.midX,y:screen.visibleFrame.midY,width:1,height:1)
            let bounds=available.first(where:{$0.visibleFrame.contains(CGPoint(x:anchor.midX,y:anchor.midY))})?.visibleFrame ?? screen.visibleFrame
            let attached=ClawdSurfacePlacement.attached(to:anchor,size:companion.contentSize,in:bounds,preferredTailOnTop:window.isVisible ? companion.tailOnTop:nil)
            if attached.tailOnTop != companion.tailOnTop,!reduced { returningToCompanion=true;companion.attachment(false) }
            updateCompanionGeometry(attached,screen:bounds);move(to:attached.frame)
        } else if fullLiveStage {
            removeDismissalMonitors()
            window.parent?.removeChildWindow(window);window.level = .floating
            renderedLiveStage = true
            if let saved = liveStageFrame {
                let destination = available.max { a, b in a.visibleFrame.intersection(saved).area < b.visibleFrame.intersection(saved).area } ?? screen
                placeConversation(ClawdCallIslandLayout.restored(saved, screen: destination.visibleFrame))
            } else {
                let bounds = screen.visibleFrame
                let width = min(386, max(320, bounds.width - 32))
                let height = min(612, max(480, bounds.height - 48))
                let anchor = conversationFrame ?? window.frame
                let originX = min(max(anchor.midX - width / 2, bounds.minX + 12), bounds.maxX - width - 12)
                let originY = min(max(anchor.midY - height / 2, bounds.minY + 12), bounds.maxY - height - 12)
                let target = CGRect(x: originX.rounded(), y: originY.rounded(), width: width.rounded(), height: height.rounded())
                liveStageFrame = target
                placeConversation(target)
            }
        } else if let saved=conversationFrame {
            removeDismissalMonitors()
            window.parent?.removeChildWindow(window);window.level = .floating
            renderedLiveStage = false
            let destination=available.max { a,b in a.visibleFrame.intersection(saved).area < b.visibleFrame.intersection(saved).area } ?? screen
            placeConversation(ClawdCallIslandLayout.restored(saved,screen:destination.visibleFrame))
        } else {
            removeDismissalMonitors()
            window.parent?.removeChildWindow(window);window.level = .floating
            renderedLiveStage = false
            let anchor=companionAnchor ?? CGRect(x:screen.visibleFrame.midX,y:screen.visibleFrame.midY,width:1,height:1)
            placeConversation(ClawdCompanionPresentation.frame(anchor:anchor,screen:screen.visibleFrame,size:Self.phoneSize))
        }
    }
    private func placeCamera() {
        guard let window, window.isVisible, !hidingPresentation else { return }
        if cameraLifetime != controller.lifetime { cameraLifetime=controller.lifetime;cameraFrame=nil }
        let anchor=cameraFrame ?? window.frame
        let center=CGPoint(x:anchor.midX,y:anchor.midY)
        guard let screen=ClawdCallIslandPlacement.nearest(to:center,in:screens()) else { return }
        let bounds=screen.visibleFrame
        let side=max(1,min(244,bounds.width-28,bounds.height-28)).rounded(.down)
        let origin=cameraFrame?.origin ?? CGPoint(x:bounds.maxX-side-16,y:bounds.maxY-side-28)
        let destination=CGRect(x:min(max(origin.x,bounds.minX),bounds.maxX-side),
                               y:min(max(origin.y,bounds.minY),bounds.maxY-side),width:side,height:side)
        cameraFrame=destination
        stopFrameMotion()
        if window.frame != destination { applyFrame(destination,display:true) }
    }
    private func updateCompanionGeometry(_ attached:ClawdSurfacePlacement,screen:CGRect) {
        companion.geometry(width:companionBodyWidth,tail:attached.tailX,onTop:attached.tailOnTop,maximumHeight:companionHeight(onTop:attached.tailOnTop,screen:screen))
    }
    private func updateSideFlyout() {
        guard let window,window.isVisible,presentation.mode == .island,presentation.edge != .top,
              dragOffset == nil,!hidingPresentation,let screen=islandScreen else {
            sideKeyRequested=false;sideFlyout?.hide(immediate:true);return
        }
        let tray=presentation.tray
        guard tray != nil || presentation.hasCaptionLine else { sideKeyRequested=false;sideFlyout?.hide();return }
        let key=tray == .approval || tray == nil ? ClawdCallIslandPresentation.Tray.actions:tray!
        let point:CGPoint
        if let view=sideAnchors[key]?.view,view.window === window {
            point=window.convertPoint(toScreen:view.convert(CGPoint(x:view.bounds.midX,y:view.bounds.midY),to:nil))
        } else {
            point=CGPoint(x:window.frame.midX,y:ClawdCallSideIslandLayout.anchor(screen:screen.visibleFrame,vertical:placement.vertical)+ClawdCallSideIslandLayout.offset(tray ?? .actions))
        }
        if sideFlyout == nil { sideFlyout=ClawdCallSideFlyoutWindow(call:controller,presentation:presentation,parent:window) }
        sideFlyout?.show(tray:tray,edge:presentation.edge,anchor:point,rail:window.frame,screen:screen.visibleFrame,requestKey:sideKeyRequested)
        sideKeyRequested=false
    }
    private func companionHeight(onTop:Bool,screen:CGRect)->CGFloat {
        guard let anchor=companionAnchor else { return min(420,screen.height-24) }
        // Available space depends on the torso, never on the spring's current
        // small frame; otherwise expansion can clip the footer or cap itself.
        return min(420,ClawdSurfacePlacement.availableHeight(to:anchor,in:screen,tailOnTop:onTop))
    }
    /// Starting capture adds a source to an already positioned ordinary phone
    /// island. It must not replace that call's dock with a new top placement.
    /// Later metadata/recovery also retain it; a genuine source change selects
    /// its display normally. Position ownership never crosses call lifetimes.
    func sharingSourceChanged(_ source: ClawdScreenShare.Source?) {
        let firstSource=placedSource == nil || placedSourceLifetime != controller.lifetime
        let sameSource=placedSource.map { previous in source.map { Self.sameSharedSurface(previous,$0) } ?? false } ?? false
        if let source,placementLifetime == controller.lifetime,
           firstSource || (placedSourceLifetime == controller.lifetime && sameSource) {
            placedSource=source;placedSourceLifetime=controller.lifetime;placement.updateSource(source)
            layoutPresentation()
            return
        }
        cancelIslandDrag()
        let frame=window?.frame ?? .zero
        placement.select(source,screens:screens(),fallback:CGPoint(x:frame.midX,y:frame.midY))
        placedSource=source;placedSourceLifetime=controller.lifetime
        placementLifetime=controller.lifetime
        layoutPresentation()
    }
    private static func sameSharedSurface(_ a:ClawdScreenShare.Source,_ b:ClawdScreenShare.Source)->Bool {
        guard a.kind == b.kind else { return false }
        if a.kind == "window",a.pid>0,b.pid>0,a.windowID>0,b.windowID>0 {
            return a.pid == b.pid && a.windowID == b.windowID
        }
        if a.kind == "display",a.displayID>0,b.displayID>0 { return a.displayID == b.displayID }
        // Older systems may not expose exact identities. Do not treat two
        // unrelated anonymous surfaces as the same selection.
        return a == b
    }
    private func beginIslandDrag(at point: CGPoint) {
        guard presentation.mode == .island,let window else { return }
        sideFlyout?.hide(immediate:true)
        stopFrameMotion();targetFrame=nil;removeDismissalMonitors()
        let side=presentation.edge != .top
        let size=side ? CGSize(width:ClawdCallSideIslandLayout.railWidth,height:ClawdCallSideIslandLayout.compactHeight):ClawdCallIslandLayout.frame(screen:window.screen?.visibleFrame ?? window.frame,expanded:false,tray:nil,caption:presentation.hasCaptionLine,captionHeight:presentation.measuredCaptionHeight).size
        islandDragSize=size
        let x=window.frame.midX-size.width/2
        let anchor=islandScreen.map { ClawdCallSideIslandLayout.anchor(screen:$0.visibleFrame,vertical:placement.vertical) } ?? window.frame.midY
        let y=side ? anchor-size.height/2:window.frame.maxY-size.height
        dragOffset=CGPoint(x:point.x-x,y:point.y-y)
        presentation.setDragging(true)
    }
    private func updateIslandDrag(at point: CGPoint) {
        guard presentation.mode == .island,let offset=dragOffset,let size=islandDragSize,window != nil else { return }
        applyFrame(CGRect(x:point.x-offset.x,y:point.y-offset.y,width:size.width,height:size.height),display:true)
    }
    private func endIslandDrag(at point: CGPoint) {
        guard dragOffset != nil else { return }
        placement.drop(at:point,centerX:window?.frame.midX ?? point.x,screens:screens())
        placementLifetime=controller.lifetime
        cancelIslandDrag();layoutPresentation()
    }
    private func cancelIslandDrag() {
        guard dragOffset != nil else { return }
        dragOffset=nil;islandDragSize=nil;presentation.setDragging(false)
    }
    private func stopFrameMotion() { frameTimer?.invalidate();frameTimer=nil;frameSpring=nil;animatedFrame=nil;targetFrame=nil }
    private func move(to destination: CGRect) {
        guard let window else { return }
        if presentation.mode == .companion,!returningToCompanion,frameSpring != nil,targetFrame?.size == destination.size {
            // Only the anchor moved. Keep the original dimension spring and
            // its velocity; every timer frame projects onto the latest torso.
            targetFrame=destination;return
        }
        if frameSpring == nil, window.frame == destination { settleConversationControls(); targetFrame = destination; return }
        if targetFrame == destination, frameSpring != nil || window.frame == destination { return }
        let now=ProcessInfo.processInfo.systemUptime
        let moved=animatedFrame.map { abs($0.minX-window.frame.minX)+abs($0.minY-window.frame.minY)+abs($0.width-window.frame.width)+abs($0.height-window.frame.height)>3 } ?? false
        let current=moved ? nil:frameSpring?.sample(at:now)
        targetFrame=destination
        guard !reduced,window.frame != destination else {
            frameTimer?.invalidate();frameTimer=nil;frameSpring=nil
            returningToCompanion=false;companion.attachment(true)
            applyFrame(destination,display:true);saveConversationFrame();return
        }
        let anchor:ClawdCallIslandSpring.Anchor=presentation.mode != .island || presentation.edge == .top ? .topCenter:
            presentation.edge == .left ? .centerLeft:.centerRight
        frameSpring=ClawdCallIslandSpring(frame:current?.frame ?? window.frame,target:destination,velocity:current?.velocity(for:anchor) ?? .zero,at:now,anchor:anchor)
        animatedFrame=window.frame
        guard frameTimer == nil else { return }
        let timer=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self,let window=self.window,let spring=self.frameSpring,let destination=self.targetFrame else { return }
            let now=ProcessInfo.processInfo.systemUptime
            if self.reduced || spring.settled(at:now) {
                var final=destination
                if self.presentation.mode == .companion,let anchor=self.companionAnchor,
                   let screen=self.screens().first(where:{$0.visibleFrame.contains(CGPoint(x:anchor.midX,y:anchor.midY))}) {
                    let attached=ClawdSurfacePlacement.attached(to:anchor,size:destination.size,in:screen.visibleFrame,preferredTailOnTop:self.companion.tailOnTop)
                    final=attached.frame;self.updateCompanionGeometry(attached,screen:screen.visibleFrame)
                }
                self.applyFrame(final,display:true)
                self.animatedFrame=window.frame
                self.returningToCompanion=false;self.companion.attachment(true)
                self.frameTimer?.invalidate();self.frameTimer=nil;self.frameSpring=nil;self.saveConversationFrame()
            } else {
                var frame=spring.sample(at:now).frame
                if self.presentation.mode == .companion,let anchor=self.companionAnchor,
                   let screen=self.screens().first(where:{$0.visibleFrame.contains(CGPoint(x:anchor.midX,y:anchor.midY))}) {
                    let attached=ClawdSurfacePlacement.attached(to:anchor,size:frame.size,in:screen.visibleFrame,preferredTailOnTop:self.companion.tailOnTop)
                    if self.returningToCompanion {
                        // A moved phone flies back from its actual position;
                        // the tail reconnects only when it reaches the actor.
                        self.companion.geometry(width:self.companionBodyWidth,tail:anchor.midX-frame.minX,onTop:attached.tailOnTop,maximumHeight:self.companionHeight(onTop:attached.tailOnTop,screen:screen.visibleFrame))
                        self.companion.attachment(hypot(frame.minX-attached.frame.minX,frame.minY-attached.frame.minY)<10)
                    } else { frame=attached.frame;self.updateCompanionGeometry(attached,screen:screen.visibleFrame) }
                }
                if self.presentation.mode == .island,let screen=self.islandScreen {
                    // The spring may overshoot by a few points, but never into
                    // the menu bar/notch or out of the available display.
                    let bounds=screen.visibleFrame
                    let center=frame.midX,top=frame.maxY
                    // AppKit rounds frame origins to points. Even widths keep
                    // the centred SVG from wobbling one retina pixel per tick.
                    frame.size.width=(min(frame.width,bounds.width-8)/2).rounded()*2
                    frame.size.height=min(frame.height,bounds.height-8).rounded()
                    frame.origin=CGPoint(x:center-frame.width/2,y:top-frame.height)
                    frame.origin.x=min(max(frame.minX,bounds.minX),bounds.maxX-frame.width)
                    frame.origin.y=min(max(frame.minY,bounds.minY),bounds.maxY-4-frame.height)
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
            if node === window || presentation.mode == .companion && node === companionOwner { return true }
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
            if presentation.mode == .companion {
                var owner = event.window
                while let current = owner {
                    if current === companionOwner { return }
                    owner = current.parent ?? current.sheetParent
                }
            }
        }
        if presentation.mode == .companion {
            if companion.visible { companion.collapse() }
        } else if presentation.mode == .island { presentation.dismiss() }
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

private extension CGRect { var area: CGFloat { isNull ? 0:width*height } }


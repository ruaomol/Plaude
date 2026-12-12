import AppKit
import SwiftUI
import PiKit

/// A single, torso-anchored surface. Speech, composer, approvals and action
/// menus cannot create independent desktop windows or competing tails.
@MainActor final class ClawdBubbleWindow: NSPanel, NSWindowDelegate, ClawdInputFocusOwner {
    let model = ClawdBubbleModel()
    var onInteractionChange: (() -> Void)?
    var onWillInteract: (() -> Void)?
    var onDismissNarrative: (() -> Void)?
    private(set) var isClosingConversation=false
    private var dismissTimer:Timer?
    private var opacityEpoch = UUID()
    private var popTask:Task<Void,Never>?
    var isComposing: Bool { !isClosingConversation && (requested == .composer || requested == .menu && returnToComposer) }
    var isMenuPresented: Bool { requested == .menu }
    var acceptsDialogueReplies:Bool { (isComposing || requested == .artifact && returnToComposer) && model.conversationSession != nil }
    func selectConversation(_ session:String?) {
        guard model.conversationSession != session else { return }
        model.readingReply=false;model.conversationSession=session;model.content=nil;model.visibleText=""
    }
    var hasInteraction: Bool { requested != .none }
    private var requested = ClawdSurfaceInteraction.none
    private var returnToComposer = false
    private var composerHeight: CGFloat = 96
    private var decisionWriting=false
    private var body = CGRect.zero
    private var visibleScreen = CGRect.zero
    private weak var anchorOwner: NSWindow?
    private var dismissedDecision = ""
    private var localClick: Any?
    private var globalClick: Any?
    private var dismissalEpoch=UUID()
    private var desiredSize=CGSize.zero
    private var resize: (start:CGSize,end:CGSize,since:Double)?
    private var resizeTimer:Timer?
    private var inputFocusPending=false
    private var actorDragging=false
    func setActorDragging(_ value:Bool) {
        actorDragging=value
        if value { inputFocusPending=false;makeFirstResponder(nil) }
        if isVisible { layoutSurface() }
    }
    private var lastArrivalReplyKey=""
    override var canBecomeKey: Bool { hasInteraction || model.content?.kind == .decision }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 152, height: 80), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        identifier = NSUserInterfaceItemIdentifier("PlaudeClawdBubble")
        title = "Clawd"; isOpaque = false; backgroundColor = .clear; hasShadow = false
        hidesOnDeactivate = false; isReleasedWhenClosed = false; becomesKeyOnlyIfNeeded = false
        isMovable = false; isMovableByWindowBackground = false; ignoresMouseEvents = true
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        isExcludedFromWindowsMenu = true; animationBehavior = .none; delegate = self
        contentView = ClawdSurfaceHosting(rootView: ClawdCompanionBubble(model: model))
        model.dismiss = { [weak self] in self?.dismissInteraction() }
        model.resizeDecision = { [weak self] writing in
            guard let self,self.requested == .none,self.model.content?.kind == .decision,self.decisionWriting != writing else { return }
            self.decisionWriting=writing;self.layoutSurface()
        }
        model.showPendingDecision = { [weak self] in self?.showPendingDecision() }
    }

    func installComposer<Content: View>(_ content: Content) { model.composer = AnyView(content) }

    func anchor(to body: CGRect, screen: CGRect, owner: NSWindow, reduced: Bool, bodyWidth: CGFloat? = nil) {
        guard owner.isVisible, body.width > 0, !screen.isEmpty else { hide(); return }
        let metrics = ClawdSurfaceMetrics(bodyWidth: bodyWidth ?? body.width)
        let changed=self.body != body || visibleScreen != screen || anchorOwner !== owner || model.metrics != metrics || model.reduced != reduced
        self.body = body; visibleScreen = screen; anchorOwner = owner
        if model.metrics != metrics { model.metrics = metrics }
        if model.reduced != reduced { model.reduced = reduced }
        if changed && (hasInteraction || model.content != nil) { layoutSurface() }
    }

    func present(_ content: ClawdBubbleContent, revealed: String, near body: CGRect, screen: CGRect, owner: NSWindow, reduced: Bool, bodyWidth: CGFloat? = nil) {
        guard !isClosingConversation,!model.poppingThought else { return }
        anchor(to: body, screen: screen, owner: owner, reduced: reduced, bodyWidth: bodyWidth)
        guard owner.isVisible else { return }
        // Manual input/menu/preview owns the surface until the person leaves
        // it. Even a real request waits as a banner instead of destroying IME.
        // It never calls makeKey unless the user explicitly opens the surface.
        if hasInteraction {
            if content.kind == .decision,content.id != dismissedDecision { model.pendingDecision=content }
            if acceptsDialogueReplies,content.kind == .reply,content.session == model.conversationSession {
                noteReplyArrival(content)
                let changed=model.content?.id != content.id || model.content?.text != content.text || model.content?.streaming != content.streaming || model.content?.deliverables != content.deliverables || model.content?.cancelling != content.cancelling
                if changed { model.content=content }
                if model.visibleText != revealed { model.visibleText=revealed }
            }
            return
        }
        let changed=model.content?.id != content.id || model.content?.text != content.text || model.content?.detail != content.detail || model.content?.choices != content.choices || model.content?.deliverables != content.deliverables || model.content?.canReply != content.canReply || model.content?.streaming != content.streaming || model.content?.cancelling != content.cancelling
        if changed {
            noteReplyArrival(content)
            if content.kind == .status,content.icon == .think,model.content?.id != content.id { model.sound?(.pop) }
            if model.content?.id != content.id { decisionWriting=false }
            model.content = content
        }
        if model.visibleText != revealed { model.visibleText = revealed }
        if content.kind == .decision, content.id == dismissedDecision { conceal(); return }
        if !hasInteraction { model.interaction = .none }
        if changed || !isVisible { layoutSurface() }
    }

    // Suffixes, pages, focus and menus never restart a reply's arrival.
    private func noteReplyArrival(_ content:ClawdBubbleContent) {
        guard content.kind == .reply else { return }
        let key=content.replyKey.isEmpty ? content.id:content.replyKey
        guard key != lastArrivalReplyKey else { return }
        lastArrivalReplyKey=key;model.replyArrivalRevision += 1
        arrive(.reply)
    }

    private func arrive(_ kind:ClawdSurfaceArrivalKind) {
        model.surfaceArrival = .init(revision:model.surfaceArrival.revision+1,kind:kind)
        model.sound?(.pop)
    }

    func showComposer() {
        let resumedOpacity: CGFloat? = dismissTimer == nil ? nil : alphaValue
        cancelConversationDismissal();cancelThoughtPop()
        defer { if let resumedOpacity, isComposing, isVisible { animateConversationOpacity(from: resumedOpacity, to: 1) {} } }
        guard anchorOwner?.isVisible == true, !body.isEmpty else { return }
        model.readingReply=false;setAwaitingReply(false)
        if isComposing { if requested == .menu { dismissInteraction() };focusEditor(acquireKey:true);return }
        let continuing=model.content?.kind == .reply && model.content?.session == model.conversationSession
        if !continuing { onWillInteract?() }
        requested = .composer; returnToComposer = false; model.interaction = .composer
        if !continuing { model.content=nil }; dismissedDecision = ""
        arrive(.input)
        layoutSurface(); makeKeyAndOrderFront(nil); installDismissalMonitors(); focusEditor(); onInteractionChange?()
    }
    func dismissConversation() {
        guard hasInteraction,!isClosingConversation else { return }
        let from = alphaValue
        cancelConversationDismissal()
        isClosingConversation=true;ignoresMouseEvents=true;makeFirstResponder(nil)
        animateConversationOpacity(from: from, to: 0) { [weak self] in self?.finishConversationDismissal() }
    }
    private func animateConversationOpacity(from start: CGFloat, to end: CGFloat, completion: @escaping () -> Void) {
        dismissTimer?.invalidate(); dismissTimer = nil; opacityEpoch = UUID()
        let epoch = opacityEpoch, since = ProcessInfo.processInfo.systemUptime
        alphaValue = start
        if model.reduced || abs(start-end)<0.001 { alphaValue=end; completion(); return }
        let timer=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in MainActor.assumeIsolated {
            guard let self,self.opacityEpoch == epoch else { return }
            let p=min(1,(ProcessInfo.processInfo.systemUptime-since)/0.16)
            self.alphaValue=start+(end-start)*CGFloat(p*p*(3-2*p))
            if p>=1 { self.dismissTimer?.invalidate();self.dismissTimer=nil;completion() }
        } }
        RunLoop.main.add(timer,forMode:.common);dismissTimer=timer
    }
    private func finishConversationDismissal() {
        cancelConversationDismissal();requested = .none;returnToComposer=false
        model.interaction = .none;model.readingReply=false;model.awaitingReply=false;model.content=nil
        removeDismissalMonitors();conceal();onInteractionChange?()
    }
    private func cancelConversationDismissal() { opacityEpoch = UUID();dismissTimer?.invalidate();dismissTimer=nil;isClosingConversation=false;alphaValue=1 }
    func popThought()->Bool {
        guard model.content?.dream != nil,!hasInteraction,!model.poppingThought else { return false }
        model.poppingThought=true;ignoresMouseEvents=true
        let id=model.content!.id
        popTask=Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for:.milliseconds(self.model.reduced ? 1:180))
            guard !Task.isCancelled,self.model.poppingThought,self.model.content?.id == id else { return }
            self.model.content=nil;self.model.poppingThought=false;self.conceal();self.popTask=nil
        }
        return true
    }
    private func cancelThoughtPop() { popTask?.cancel();popTask=nil;model.poppingThought=false }

    /// Reading is a layout of this same conversation, not another surface or
    /// a playback command. Keep the editor mounted and retain its selection.
    func setReplyReading(_ reading:Bool) {
        guard requested == .composer,model.readingReply != reading else { return }
        model.readingReply=reading
        if reading {
            makeFirstResponder(nil)
            focusReplyReader()
        } else { makeKeyAndOrderFront(nil);focusEditor() }
    }
    func setAwaitingReply(_ waiting:Bool) {
        guard model.awaitingReply != waiting else { return }
        model.awaitingReply=waiting
        if waiting { makeFirstResponder(nil) } else if isKeyWindow { focusEditor() }
        if requested == .composer { layoutSurface();if waiting { model.sound?(.pop) } }
    }

    func showMenu(_ actions: [ClawdSurfaceAction], title: String = "Clawd") {
        guard anchorOwner?.isVisible == true, !body.isEmpty else { return }
        let opening=requested != .menu
        cancelThoughtPop()
        if !isComposing { onWillInteract?() }
        returnToComposer = isComposing; requested = .menu
        model.menuTitle = title
        installMenuActions(actions)
        model.interaction = .menu
        if opening { arrive(.menu) }
        layoutSurface(); makeKeyAndOrderFront(nil); installDismissalMonitors(); onInteractionChange?()
    }

    private func installMenuActions(_ actions:[ClawdSurfaceAction]) {
        model.actions=actions.map { action in
            .init(id:action.id,title:action.title,icon:action.icon,symbol:action.symbol,perform: { [weak self] in self?.model.sound?(.select);self?.dismissInteraction();action.perform() })
        }
    }
    func updateMenu(_ actions:[ClawdSurfaceAction]) {
        guard requested == .menu,model.actions.map(\.id) != actions.map(\.id) || model.actions.map(\.title) != actions.map(\.title) else { return }
        installMenuActions(actions);layoutSurface()
    }

    func showArtifacts(_ files: [LocalArtifact]) {
        let actual = files.compactMap { LocalArtifact(url:$0.url) }
        guard !actual.isEmpty, anchorOwner?.isVisible == true else { return }
        returnToComposer=isComposing
        if !returnToComposer { onWillInteract?() };requested = .artifact
        model.artifacts=actual;model.artifactIndex=0;model.interaction = .artifact;model.sound?(.pop)
        layoutSurface();makeKeyAndOrderFront(nil);installDismissalMonitors();onInteractionChange?()
    }

    func resizeComposer(height: CGFloat) {
        // Waiting's tiny content is not the editor's resting height. Preserve
        // the destination so the return does not collapse before expanding.
        guard !model.awaitingReply,height.isFinite, abs(composerHeight-height) > 0.5 else { return }
        composerHeight = height
        if requested == .composer { layoutSurface() }
    }
    func updatePendingDecision(_ content:ClawdBubbleContent?) {
        if model.pendingDecision?.id != content?.id { model.pendingDecision=hasInteraction ? content : nil }
    }
    func showPendingDecision() {
        guard let pending=model.pendingDecision,anchorOwner?.isVisible == true else { return }
        onWillInteract?();requested = .none;returnToComposer=false;model.interaction = .none
        model.pendingDecision=nil;model.content=pending;model.visibleText=pending.text
        removeDismissalMonitors();makeFirstResponder(nil);onInteractionChange?()
        layoutSurface();makeKeyAndOrderFront(nil)
    }

    func clearNarrative() {
        guard !isClosingConversation,!model.poppingThought else { return }
        if model.content != nil { model.content = nil }
        if !hasInteraction { conceal() }
    }

    func dismissInteraction(restoreFocus:Bool=true) {
        if (requested == .menu || requested == .artifact), returnToComposer {
            requested = .composer; returnToComposer = false; model.interaction = .composer
            layoutSurface();if model.readingReply { if restoreFocus { makeKeyAndOrderFront(nil) };focusReplyReader() } else { focusEditor(acquireKey:restoreFocus) };onInteractionChange?();return
        }
        if requested == .none, model.content?.kind == .decision { dismissedDecision = model.content?.id ?? "" }
        if requested == .none { onDismissNarrative?() }
        let changed = hasInteraction
        requested = .none; returnToComposer = false; model.readingReply=false;model.awaitingReply=false;model.interaction = .none
        removeDismissalMonitors()
        if changed,let pending=model.pendingDecision {
            model.pendingDecision=nil;model.content=pending;model.visibleText=pending.text
            layoutSurface();onInteractionChange?();return
        }
        if changed,model.content?.kind == .reply,model.content?.session == model.conversationSession {
            layoutSurface()
        } else { model.content=nil;conceal() }
        if changed { onInteractionChange?() }
    }

    func hide() {
        guard anchorOwner != nil || isVisible || hasInteraction || model.content != nil || model.pendingDecision != nil else { return }
        cancelConversationDismissal();cancelThoughtPop()
        let changed = hasInteraction
        requested = .none; returnToComposer = false; model.readingReply=false;model.awaitingReply=false;model.interaction = .none
        model.content = nil;model.conversationSession=nil;model.pendingDecision=nil; dismissedDecision = ""; removeDismissalMonitors(); conceal()
        anchorOwner = nil
        if changed { onInteractionChange?() }
    }

    private func layoutSurface() {
        guard !isClosingConversation else { return }
        guard let owner = anchorOwner, owner.isVisible else { conceal(); return }
        if model.reduced { stopResize() }
        let m = model.metrics
        var width = m.width, height: CGFloat
        let chrome = m.padding*2 + m.tailHeight + 6
        switch requested {
        case .composer:
            if model.awaitingReply { width=m.thinkingSize.width;height=m.thinkingSize.height }
            else { height = composerHeight + chrome }
        case .artifact: width=248*m.scale;height=220*m.scale
        case .menu:
            let menu=ClawdMenuLayout(model:model);width=menu.width;height=menu.height
        case .none:
            guard let content = model.content else { conceal(); return }
            if content.kind == .decision, content.id == dismissedDecision { conceal(); return }
            if content.dream != nil {
                width = m.thoughtSize.width; height = m.thoughtSize.height
            } else if content.kind == .delivery {
                height=ClawdDeliveryCard.height(for:content.deliverables)*m.scale+chrome
            } else if content.kind == .status {
                width=m.thinkingSize.width;height=m.thinkingSize.height
            } else {
                let measuredTextHeight=ClawdBubblePages.height(content.text,size:m.font,width:m.textWidth)
                height=(content.kind == .reply ? max(m.lineHeight*2,measuredTextHeight):measuredTextHeight)+chrome
                if content.kind == .decision {
                    width=max(280,min(380,300*m.scale))
                    height=ClawdDecisionLayout(content:content,metrics:m,width:width,writing:decisionWriting).height
                }
                if content.canReply { height += 22*m.scale }
            }
            if content.kind != .delivery, !content.deliverables.isEmpty { height += (ClawdDeliveryCard.height(for:content.deliverables)+6)*m.scale }
        }
        let maximumHeight=requested == .menu ? min(310,visibleScreen.height*0.7):requested == .artifact ? 220*m.scale : requested == .composer && !model.readingReply ? m.composerMaxHeight : requested == .none && model.content?.kind == .decision ? 440 : m.maxHeight
        let wanted=CGSize(width:width,height:min(maximumHeight,max(36*m.scale,height)))
        if wanted != desiredSize {
            desiredSize=wanted
            if isVisible,!model.reduced {
                resize=(frame.size,wanted,ProcessInfo.processInfo.systemUptime)
                if resizeTimer == nil {
                    let timer=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in MainActor.assumeIsolated { self?.layoutSurface() } }
                    RunLoop.main.add(timer,forMode:.common);resizeTimer=timer
                }
            } else { stopResize() }
        }
        var drawn=wanted
        if let resize {
            let p=min(1,max(0,(ProcessInfo.processInfo.systemUptime-resize.since)/0.18)),ease=p*p*(3-2*p)
            drawn=CGSize(width:resize.start.width+(resize.end.width-resize.start.width)*ease,height:resize.start.height+(resize.end.height-resize.start.height)*ease)
            if p >= 1 { stopResize() }
        }
        // Recompute the attachment throughout resizing: movement and jumps
        // never wait for a size animation to finish or leave a stale tail.
        let placement = ClawdSurfacePlacement.attached(to: body, size: drawn, in: visibleScreen, preferredTailOnTop:isVisible ? model.tailOnTop:nil)
        if model.width != placement.frame.width { model.width = placement.frame.width }
        if model.height != placement.frame.height { model.height = placement.frame.height }
        if model.tailX != placement.tailX { model.tailX = placement.tailX }
        if model.tailOnTop != placement.tailOnTop { model.tailOnTop = placement.tailOnTop }
        if hasShadow { hasShadow = false; invalidateShadow() }
        ignoresMouseEvents = actorDragging || model.poppingThought || (!hasInteraction && model.content?.dream == nil && model.content?.kind != .decision && model.content?.kind != .delivery && model.content?.canReply != true && model.content?.deliverables.isEmpty != false)
        if parent !== owner {
            parent?.removeChildWindow(self); level = owner.level
            owner.addChildWindow(self, ordered: .above)
        }
        if frame != placement.frame { setFrame(placement.frame, display: true); invalidateShadow() }
        if !isVisible {
            let hasArrival=requested == .composer || requested == .menu || model.content?.kind == .reply
            alphaValue = model.reduced || hasArrival ? 1 : 0; order(.above, relativeTo: owner.windowNumber)
            if alphaValue<1 { NSAnimationContext.runAnimationGroup { $0.duration = 0.12; animator().alphaValue = 1 } }
        } else { alphaValue = 1 }
    }

    private func conceal() {
        stopResize();desiredSize = .zero
        if isVisible { orderOut(nil) }
        parent?.removeChildWindow(self); alphaValue = 1; ignoresMouseEvents = true
    }
    private func stopResize() { resize=nil;resizeTimer?.invalidate();resizeTimer=nil }
    private func focusReplyReader() {
        DispatchQueue.main.async { [weak self] in
            guard let self,self.isComposing,self.model.readingReply,let root=self.contentView else { return }
            func find(_ view:NSView)->ClawdReplyTextView? {
                if let result=view as? ClawdReplyTextView,result.navigation != nil { return result }
                return view.subviews.lazy.compactMap { find($0) }.first
            }
            if let view=find(root) { self.makeFirstResponder(view) }
        }
    }
    func focusEditor(acquireKey:Bool=false) {
        guard requested == .composer,!actorDragging,!model.readingReply,!model.awaitingReply,!isClosingConversation else { return }
        if acquireKey { makeKeyAndOrderFront(nil) }
        guard isKeyWindow else { return }
        inputFocusPending=true
        DispatchQueue.main.async { [weak self] in
            guard let self,let root=self.contentView else { return }
            root.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> ComposerTextView? {
                if let editor = view as? ComposerTextView { return editor }
                return view.subviews.lazy.compactMap { find($0) }.first
            }
            if let editor=find(root) { self.inputReady(editor) }
        }
    }
    func resolveInputFocus() {
        guard inputFocusPending,let root=contentView else { return }
        func find(_ view:NSView)->ComposerTextView? {
            if let editor=view as? ComposerTextView { return editor }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        if let editor=find(root) { inputReady(editor) }
    }
    func inputReady(_ editor:ComposerTextView) {
        guard inputFocusPending,requested == .composer,!model.readingReply,!model.awaitingReply,!isClosingConversation,
              isKeyWindow,isVisible,editor.window === self,editor.isEditable,!editor.isHiddenOrHasHiddenAncestor,!editor.visibleRect.isEmpty else { return }
        inputFocusPending=false
        if firstResponder !== editor,!makeFirstResponder(editor) { inputFocusPending=true }
    }
    override func performClose(_ sender: Any?) { dismissInteraction() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isComposing,event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,event.charactersIgnoringModifiers?.lowercased() == "d" {
            model.toggleDictation?();return true
        }
        return super.performKeyEquivalent(with:event)
    }
    override func cancelOperation(_ sender: Any?) {
        if model.awaitingReply { model.cancelWaiting?() }
        else if model.readingReply { setReplyReading(false) } else { dismissInteraction() }
    }
    func windowDidResignKey(_ notification: Notification) {
        inputFocusPending=false
        guard hasInteraction,!model.voicePermissionPending else { return }
        // Switching the content of this same window does not dismiss its menu.
        dismissAllInteraction()
    }
    private func dismissAllInteraction() {
        // An active conversation behaves like the main composer: clicking the
        // desktop/body does not unmount its editor or create another input UI.
        // A new conversation has no backend session yet, but owns its draft
        // exactly like an existing conversation. Focus loss cannot close it.
        if requested == .composer { return }
        if (requested == .menu || requested == .artifact),returnToComposer { dismissInteraction(restoreFocus:false);return }
        returnToComposer=false;dismissInteraction(restoreFocus:false)
    }
    private func installDismissalMonitors() {
        removeDismissalMonitors()
        let epoch=dismissalEpoch,openedAt=ProcessInfo.processInfo.systemUptime
        localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if let self,self.dismissalEpoch == epoch,event.timestamp>openedAt,self.hasInteraction,!self.model.voicePermissionPending,event.window !== self { self.dismissAllInteraction() }
            return event
        }
        globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { if let self,self.dismissalEpoch == epoch,event.timestamp>openedAt,!self.model.voicePermissionPending { self.dismissAllInteraction() } }
        }
    }
    private func removeDismissalMonitors() {
        dismissalEpoch=UUID()
        if let localClick { NSEvent.removeMonitor(localClick); self.localClick = nil }
        if let globalClick { NSEvent.removeMonitor(globalClick); self.globalClick = nil }
    }
}

final class ClawdSurfaceHosting<Content: View>: NSHostingView<Content> {
    override var isOpaque: Bool { false }
    override func layout() {
        super.layout();(window as? ClawdInputFocusOwner)?.resolveInputFocus()
    }
    override func acceptsFirstMouse(for event:NSEvent?)->Bool { true }
}

/// Pagination uses the actual native font/available width, so every spoken
/// page fits three lines at every supported pet scale and in every language.
@MainActor enum ClawdBubblePages {
    static func textWidth(_ text: String, size: CGFloat) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: ClawdTypography.nsFont(size)]).width) }
    private static let heights=NSCache<NSString,NSNumber>()
    static func height(_ text: String, size: CGFloat, width: CGFloat,nativeFont:NSFont?=nil,lineSpacing:CGFloat?=nil) -> CGFloat {
        let key="\(size)|\(width)|\(nativeFont?.fontName ?? "default")|\(lineSpacing ?? -1)|\(text)" as NSString
        if let value=heights.object(forKey:key) { return CGFloat(value.doubleValue) }
        heights.countLimit=384
        let p = NSMutableParagraphStyle(); p.lineSpacing = lineSpacing ?? size*2/11.5
        let result=ceil(NSAttributedString(string: text.isEmpty ? " " : text, attributes: [.font: nativeFont ?? ClawdTypography.nsFont(size), .paragraphStyle: p])
            .boundingRect(with: NSSize(width: max(12,width), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin,.usesFontLeading]).height)
        heights.setObject(NSNumber(value:Double(result)),forKey:key);return result
    }
    /// Inspect at most 181 graphemes. Callers keep the rest unmeasured.
    static func first(_ chars:[Character],metrics m:ClawdSurfaceMetrics)->(text:String,consumed:Int) {
        guard !chars.isEmpty else { return ("",0) }
        var low=1,high=min(180,chars.count)
        while low<high {
            let mid=(low+high+1)/2
            if height(String(chars.prefix(mid)),size:m.font,width:m.textWidth)<=m.lineHeight*3 { low=mid } else { high=mid-1 }
        }
        let boundary=low==chars.count ? low:Array(chars.prefix(low).enumerated()).last { $0.offset>=max(8,low/2) && "，。！？,!?\n ".contains($0.element) }.map { $0.offset+1 } ?? low
        return (String(chars.prefix(boundary)).trimmingCharacters(in:.whitespacesAndNewlines),boundary)
    }
    static func split(_ text:String,metrics m:ClawdSurfaceMetrics)->[String] {
        var rest=text[...],pages:[String]=[]
        while !rest.isEmpty {
            let page=first(Array(rest.prefix(181)),metrics:m)
            if !page.text.isEmpty { pages.append(page.text) }
            rest=rest.dropFirst(page.consumed)
        }
        return pages
    }
}

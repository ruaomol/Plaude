import AppKit
import Combine
import QuartzCore
import SwiftUI

/// Borderless, non-activating native NSPanel that accepts keyboard input during "Type to Piri"
/// while keeping foreground apps undisturbed during voice interactions.
final class PiriFloatingPanel: NSPanel {
    private var presentationAcceptsPointer = false
    private var physicalInputCloaked = false
    var preservesWritebackFocus = false

    override var canBecomeKey: Bool { !preservesWritebackFocus && !physicalInputCloaked }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if physicalInputCloaked { return false }
        if super.performKeyEquivalent(with: event) { return true }
        // Non-activating panels can be key while NSApp is inactive; route standard
        // Edit menu shortcuts (⌘V/⌘C/⌘X/⌘A/⌘Z and user-customized App Shortcuts).
        if !NSApp.isActive, let menu = NSApp.mainMenu, menu.performKeyEquivalent(with: event) {
            return true
        }
        return false
    }

    func setPresentationAcceptsPointer(_ accepts: Bool) {
        presentationAcceptsPointer = accepts
        updatePointerPassthrough()
    }

    func setPhysicalInputCloaked(_ cloaked: Bool) {
        physicalInputCloaked = cloaked
        if cloaked {
            makeFirstResponder(nil)
            if isKeyWindow { resignKey() }
        }
        updatePointerPassthrough()
    }

    private func updatePointerPassthrough() {
        let passthrough = physicalInputCloaked || !presentationAcceptsPointer
        if ignoresMouseEvents != passthrough { ignoresMouseEvents = passthrough }
    }
}

/// Floating panel anchored to the remembered orb position, with transparent click passthrough.
@MainActor
final class PiriPanelController: NSObject {
    private let controller: PiriController
    private let settings: PiriSettings
    private let openSettings: () -> Void
    private let positionStore: UserDefaults
    private let hitRegions = PanelHitRegions()
    private let presentation = PiriPanelPresentation()

    private var panel: PiriFloatingPanel?
    private var cancellables: Set<AnyCancellable> = []
    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?
    private var globalEscapeMonitor: Any?
    private var outsidePress: (location: CGPoint, button: Int, phase: PiriPhase)?
    private var motion = PiriPanelMotion()
    private var displayLink: CADisplayLink?
    private let backdropMonitor = PiriBackdropMonitor()
    private var pendingTypingActivation = false
    private var workspace = PiriWorkspaceMotion()
    private var composer = PiriComposerMotion()
    private var workspaceRefreshScheduled = false
    private var answerTurn = 0
    private var rememberedOrb: PiriOrbPlacement.Saved?
    private var placement: PiriOrbPlacement?
    private var placementDisplayID: String?
    private var dragStartCenter: CGPoint?
    private var dragBookmark: PiriOrbPlacement.Saved?
    private var suspendedForSelectionVoice = false
    var expandReply: ((PiriFloatingReply) -> Bool)?
    var isSelectionVoicePresented: () -> Bool = { false }

    init(controller: PiriController, settings: PiriSettings, openSettings: @escaping () -> Void,
         positionStore: UserDefaults = .standard) {
        self.controller = controller
        self.settings = settings
        self.openSettings = openSettings
        self.positionStore = positionStore
        if let data = positionStore.data(forKey: PiriOrbPlacement.preferenceKey),
           let saved = try? JSONDecoder().decode(PiriOrbPlacement.Saved.self, from: data), saved.isValid {
            rememberedOrb = saved
        }
        super.init()
        bind()
    }

    /// Screen-space center of Piri's floating orb in AppKit coordinates when the panel is visible.
    var orbScreenPoint: CGPoint? {
        guard let panel, panel.isVisible, panel.alphaValue > 0.05 else { return nil }
        return placement?.center
    }

    var orbInteractionFrame: CGRect? {
        guard let center = orbScreenPoint else { return nil }
        let radius = PiriOrbPlacement.orbRadius + 9
        return CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    }

    var currentBackdropStyle: PiriBackdropStyle {
        presentation.backdropStyle
    }

    func prepareSelectionPreview() {
        guard isSelectionVoicePresented() else { return }
        suspendedForSelectionVoice = true
        guard let panel, panel.isVisible else { return }
        resetPanelPresentation(panel)
    }

    private func resetPanelPresentation(_ panel: PiriFloatingPanel) {
        finishOrbDrag(refreshBackdrop: false)
        pendingTypingActivation = false
        backdropMonitor.stop()
        stopPresentationTimer()
        removeMonitors()
        motion = PiriPanelMotion()
        workspace = PiriWorkspaceMotion()
        composer = PiriComposerMotion()
        presentWorkspace(.hidden)
        presentation.lastVisiblePhase = .dormant
        presentation.frame = .hidden
        panel.setPresentationAcceptsPointer(false)
        panel.makeFirstResponder(nil)
        panel.alphaValue = 0
        panel.orderOut(nil)
    }

    private func bind() {
        controller.$phase
            .removeDuplicates()
            .sink { [weak self] phase in
                guard let self else { return }
                if !self.isSelectionVoicePresented() {
                    if self.controller.voiceWriteback != nil, phase == .listening {
                        self.answerTurn += 1
                    } else if self.controller.voiceWriteback == nil, phase == .thinking {
                        self.answerTurn += 1
                    } else if phase == .dormant {
                        self.stageWorkspace(nil, fastDismiss: true)
                    }
                }
                // Window ordering follows the committed phase; the workspace has already saved its last frame.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.controller.phase == phase else { return }
                    self.syncVisibility(for: phase)
                }
            }
            .store(in: &cancellables)

        controller.objectWillChange
            .sink { [weak self] _ in self?.scheduleWorkspaceRefresh() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let panel = self.panel, panel.isVisible, self.dragStartCenter == nil else { return }
                self.restoreOrbPlacement(in: panel)
                self.backdropMonitor.requestSample(force: true)
            }
            .store(in: &cancellables)
    }

    private func scheduleWorkspaceRefresh() {
        guard !workspaceRefreshScheduled else { return }
        workspaceRefreshScheduled = true
        // Submission clears draft and previous answer fields before changing phase. Treat the writes as one edit.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.workspaceRefreshScheduled = false
            if self.isSelectionVoicePresented() {
                self.prepareSelectionPreview()
                return
            }
            let phase = self.controller.phase
            self.stageWorkspace(self.captureWorkspace())
            // A global summon can replace a selection while remaining in the listening phase.
            if self.suspendedForSelectionVoice, phase.isVisible {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.suspendedForSelectionVoice,
                          !self.isSelectionVoicePresented(), self.controller.phase.isVisible else { return }
                    self.syncVisibility(for: self.controller.phase)
                }
            }
        }
    }

    private func captureWorkspace() -> PiriWorkspacePayload? {
        if let preview = controller.voiceWriteback {
            return .reply(.init(turn: answerTurn, question: "", answer: preview.text,
                                activity: nil, showsMusicControls: false))
        }
        if controller.minimized {
            return settings.minimizedSummary ? .transcript(String(controller.response.prefix(52))) : nil
        }
        if controller.isReplyRetracting { return nil }
        if let preview = controller.followUpPreview, case .reply(let reply) = captureReply() {
            return .reply(reply.updatingFollowUp(question: preview.text, isLiveSpeech: true))
        }
        let content = PiriWorkspaceContent.resolve(phase: controller.phase, transcript: controller.transcript,
                                                   response: controller.response)
        // Keep the existing answer and the new question in place through
        // endpointing. The first new result or tool event replaces the answer.
        if controller.phase == .thinking, controller.response.isEmpty, controller.activities.isEmpty,
           controller.replyCards.isEmpty, controller.replyFile == nil, !controller.showsMusicControls,
           presentation.workspace.isCurrent, case .reply(let previous)? = presentation.workspace.payload,
           previous.isUpdatingFollowUp, !controller.transcript.isEmpty {
            return .reply(previous.updatingFollowUp(question: controller.transcript, isLiveSpeech: false))
        }
        switch content {
        case .hidden:
            return nil
        case .composer:
            return .composer(.init(text: controller.typed, attachment: controller.gestureAttachment,
                                   notice: controller.draftNotice, canSubmit: controller.canSubmitTyped,
                                   isListening: controller.isDraftListening, isVoiceReady: controller.isDraftVoiceReady))
        case .transcript:
            return .transcript(controller.transcript)
        case .reply:
            return captureReply()
        case .failure:
            guard case .error(let message) = controller.phase else { return nil }
            return .failure(turn: answerTurn, question: controller.transcript, message: message)
        }
    }

    private func captureReply() -> PiriWorkspacePayload {
        .reply(.init(turn: answerTurn, question: controller.transcript, answer: controller.response,
                     activity: controller.activities.last, activities: controller.activities,
                     showsMusicControls: controller.showsMusicControls,
                     cards: controller.replyCards, file: controller.replyFile, usesMusicReceipt: controller.usesMusicReceipt))
    }

    private func stageWorkspace(_ payload: PiriWorkspacePayload?, fastDismiss: Bool = false) {
        let frame = workspace.request(payload, at: CACurrentMediaTime(),
                                      reduceMotion: CuetMotion.reduced,
                                      fastDismiss: fastDismiss)
        presentWorkspace(frame)
        if frame.payload == nil, controller.isReplyRetracting { controller.finishReplyRetraction() }
        if let panel { startPresentationTimerIfNeeded(in: panel) }
    }

    private func measureWorkspace(_ height: CGFloat, for identity: PiriWorkspacePayload.Identity) {
        guard controller.phase.isVisible, !isSelectionVoicePresented() else { return }
        let now = CACurrentMediaTime()
        // Apply disclosure height immediately in the same commit pass so the outer glass
        // never lags a frame behind the inner Animatable disclosure card.
        presentWorkspace(workspace.measure(height, for: identity, at: now))
        if let panel { startPresentationTimerIfNeeded(in: panel) }
    }

    private func beginReplyDisclosure() {
        workspace.beginDisclosure(at: CACurrentMediaTime())
        if let panel { startPresentationTimerIfNeeded(in: panel) }
    }

    private func presentWorkspace(_ frame: PiriWorkspaceMotion.Frame) {
        hitRegions.workspace = frame.acceptsInput ? frame.payload?.identity : nil
        guard presentation.workspace != frame else { return }
        withTransaction(Transaction(animation: nil)) { presentation.workspace = frame }
    }

    private func ensurePanel() -> PiriFloatingPanel {
        if let panel { return panel }

        let rect = NSRect(x: 0, y: 0, width: PiriSurfaceView.panelWidth, height: PiriSurfaceView.panelHeight)
        let window = PiriFloatingPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Matches SharedWindowControl's overlay cloak identifier so desktop automation
        // never clicks or screenshots Piri's own HUD.
        window.identifier = NSUserInterfaceItemIdentifier("OregairuServiceWindow")
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0
        window.setPresentationAcceptsPointer(false)
        // Glass layers supply local depth. A WindowServer shadow traces the orb's alpha as a dark ring.
        window.hasShadow = false
        window.isMovableByWindowBackground = false
        window.hidesOnDeactivate = false
        window.animationBehavior = .none

        let rootView = PiriSurfaceView(
            controller: controller,
            settings: settings,
            presentation: presentation,
            hitRegions: hitRegions,
            openSettings: openSettings,
            openReplyInWorkspace: expandReply == nil ? nil : { [weak self] identity, id in
                self?.expandPresentedReply(identity, sourceID: id)
            },
            reportWorkspaceHeight: { [weak self] height, identity in
                self?.measureWorkspace(height, for: identity)
            },
            moveOrb: { [weak self] drag in
                self?.handleOrbDrag(drag)
            },
            workspaceDidPaint: { [weak self] in
                guard let self, let panel = self.panel, panel.isVisible,
                      self.motion.end == nil, !self.workspace.needsFrames, !self.composer.needsFrames else { return }
                self.backdropMonitor.requestSample(force: false, minInterval: 0.18)
            }
        )
        let host = PassthroughHostingView(
            rootView: rootView
                .environment(\.piriBeginReplyDisclosure) { [weak self] in
                    self?.beginReplyDisclosure()
                }
                .environment(\.piriReplySoundCue) { [weak self] cue, scale in
                    self?.controller.playInterfaceCue(cue, scale: scale)
                }
                .environment(\.cuetHandoffStore, controller.handoffs)
                .environment(\.cuetOpenHandoff) { [weak self] handoff in
                    self?.controller.openHandoff(handoff) ?? false
                }
                .environment(\.cuetStopHandoffTask) { [weak self] taskID in
                    self?.controller.cancelBackgroundTask(id: taskID)
                },
            hitRegions: hitRegions
        )
        window.contentView = host
        self.panel = window
        return window
    }

    private func expandPresentedReply(_ identity: PiriWorkspacePayload.Identity, sourceID: UUID) {
        guard let expandReply, let panel, panel.isVisible,
              presentation.workspace.acceptsInput, case .reply(let turn) = identity, turn == answerTurn,
              presentation.workspace.payload?.identity == identity,
              let reply = controller.floatingReply, reply.id == sourceID, reply.isComplete,
              let card = hitRegions.paintedWorkspace(for: identity, in: presentation.placement), !card.isEmpty else { return }

        guard expandReply(reply) else { return }
        controller.dismiss(letFeedbackFinish: true)
        resetPanelPresentation(panel)
    }

    private func syncVisibility(for phase: PiriPhase, fromMorphHandoff: Bool = false) {
        if phase == .dormant {
            suspendedForSelectionVoice = false
            finishOrbDrag(refreshBackdrop: false)
            backdropMonitor.stop()
            pendingTypingActivation = false
            removeMonitors()
            guard let panel, panel.isVisible else { return }
            panel.setPresentationAcceptsPointer(false)
            panel.makeFirstResponder(nil)
            let now = CACurrentMediaTime()
            let reduceMotion = CuetMotion.reduced
            let composerRetracting = composer.retargetForDismiss(
                from: presentation.lastVisiblePhase,
                workspace: presentation.workspace,
                at: now,
                reduceMotion: reduceMotion
            )
            let orbDelay = PiriWorkspaceMotion.orbDismissDelay(
                for: workspace.frame(at: now),
                composerRetracting: composerRetracting,
                reduceMotion: reduceMotion
            )
            animate(visible: false, window: panel, delay: orbDelay)
            return
        }

        if isSelectionVoicePresented() {
            prepareSelectionPreview()
            return
        }

        suspendedForSelectionVoice = false
        let reduceMotion = CuetMotion.reduced
        let window = ensurePanel()
        composer.retarget(from: presentation.lastVisiblePhase, to: phase, workspace: presentation.workspace,
                          at: CACurrentMediaTime(), reduceMotion: reduceMotion)
        presentation.lastVisiblePhase = phase
        window.preservesWritebackFocus = controller.voiceWriteback != nil || controller.isGestureVoiceActive
        let firstFrame = !window.isVisible
        if firstFrame {
            restoreOrbPlacement(in: window)
            window.contentView?.layoutSubtreeIfNeeded()
            window.orderFrontRegardless()
        }
        if fromMorphHandoff {
            motion = PiriPanelMotion(visible: true)
            renderPresentation(in: window)
        } else if motion.target == 0 {
            animate(visible: true, window: window, firstFrame: firstFrame)
        } else {
            renderPresentation(in: window)
        }
        if phase == .typing {
            if composer.needsFrames {
                // Defer AppKit activation & IME focus until the fast flight phase finishes
                // so WindowServer focus switching never stalls the opening expansion frames.
                pendingTypingActivation = true
            } else {
                pendingTypingActivation = false
                window.makeKeyAndOrderFront(nil)
            }
        } else if controller.replacementID != nil && !controller.minimized {
            pendingTypingActivation = false
            window.makeKey()
        } else {
            pendingTypingActivation = false
            // Release floating panel keyboard focus once the composer is no longer active
            // so non-activating panel key equivalents never intercept foreground desktop input.
            window.makeFirstResponder(nil)
            if window.isKeyWindow { window.resignKey() }
        }

        startPresentationTimerIfNeeded(in: window)
        installMonitorsIfNeeded()
        // Keep live backdrop adaptation active while visible; avoid interrupting an orb<->composer morph.
        startBackdropMonitoring(for: window, forceImmediate: firstFrame || !composer.needsFrames)
    }

    private func startBackdropMonitoring(for window: PiriFloatingPanel, forceImmediate: Bool) {
        backdropMonitor.start(
            target: { [weak self, weak window] in
                guard let self, let window, window.isVisible, self.controller.phase.isVisible,
                      let screen = window.screen ?? self.activeScreen() else { return nil }
                let frame = window.frame
                let layout = self.presentation.placement
                let shown = self.presentation.workspace
                let card = self.hitRegions.paintedWorkspace(for: shown.payload?.identity, in: layout)
                    ?? shown.presentedRect(in: layout)
                let sampleRect = CGRect(
                    x: frame.minX + card.minX,
                    y: frame.maxY - card.maxY,
                    width: card.width,
                    height: card.height
                ).intersection(screen.visibleFrame)
                guard !sampleRect.isEmpty else { return nil }
                return PiriBackdropMonitor.Target(screenRect: sampleRect, screen: screen)
            },
            currentStyle: { [weak self] in
                self?.presentation.backdropStyle ?? .cuetDefault
            },
            onUpdate: { [weak self, weak window] style in
                guard let self, window != nil, self.controller.phase.isVisible else { return }
                let reduceMotion = CuetMotion.reduced
                withAnimation(PiriBackdropStyle.transitionAnimation(reduceMotion: reduceMotion)) {
                    self.presentation.backdropStyle = style
                }
            }
        )
        if forceImmediate {
            backdropMonitor.requestSample(force: true)
        }
    }

    private func animate(visible: Bool, window: PiriFloatingPanel, firstFrame: Bool = false, delay: TimeInterval = 0) {
        let now = CACurrentMediaTime()
        let reduceMotion = CuetMotion.reduced
        let firstFrameDelay = max(delay, firstFrame ? 1.0 / 60.0 : 0)
        motion = motion.retarget(
            visible: visible, at: now, reduceMotion: reduceMotion, firstFrameDelay: firstFrameDelay
        )
        renderPresentation(in: window)
        startPresentationTimerIfNeeded(in: window)
    }

    private func startPresentationTimerIfNeeded(in window: PiriFloatingPanel) {
        guard window.isVisible, displayLink == nil,
              motion.end != nil || workspace.needsFrames || composer.needsFrames else { return }
        let link = (window.screen ?? NSScreen.main)?.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
            ?? window.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopPresentationTimer() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func handleDisplayLink(_ link: CADisplayLink) {
        guard let window = panel else {
            stopPresentationTimer()
            return
        }
        renderPresentation(in: window)
    }

    private var wantsFloatingOrbVisible: Bool {
        controller.phase.isVisible
    }

    private func renderPresentation(in window: PiriFloatingPanel) {
        let visible = motion.target == 1
        // A phase can commit before the queued AppKit retarget. Leave the presentation frame intact until then.
        guard wantsFloatingOrbVisible == visible else { return }
        let now = CACurrentMediaTime()
        let progress = CGFloat(min(1, max(0, motion.sample(at: now).position)))
        let workspaceFrame = replyHoverFrame(in: window, at: now, materialization: progress)
        presentWorkspace(workspaceFrame)
        if workspaceFrame.payload == nil, controller.isReplyRetracting {
            controller.finishReplyRetraction()
            return
        }
        let composerFrame = composer.frame(at: now)
        let frame = PiriPanelPresentation.Frame(progress: progress, composer: composerFrame)
        if frame != presentation.frame {
            // Drive display-link geometry directly without SwiftUI fighting it with a secondary implicit spring.
            withTransaction(Transaction(animation: nil)) {
                presentation.frame = frame
            }
        }
        if pendingTypingActivation, controller.phase == .typing,
           !composerFrame.connectsGlass || composerFrame.voiceAmount <= 0.14 {
            pendingTypingActivation = false
            window.makeKeyAndOrderFront(nil)
        }
        // The native backdrop is composited by WindowServer. View opacity alone leaves that layer behind.
        let alpha = CuetMotion.reduced ? progress : 1 - pow(1 - progress, 2.4)
        if window.alphaValue != alpha { window.alphaValue = alpha }
        window.setPresentationAcceptsPointer(visible && progress >= 0.08)

        if let end = motion.end, now >= end {
            motion = PiriPanelMotion(visible: visible)
            if !visible {
                window.orderOut(nil)
                withTransaction(Transaction(animation: nil)) {
                    presentation.frame = .hidden
                }
                presentation.lastVisiblePhase = .dormant
                workspace = PiriWorkspaceMotion()
                composer = PiriComposerMotion()
                presentWorkspace(.hidden)
            }
        }
        if motion.end == nil, !workspace.needsFrames, !composer.needsFrames {
            stopPresentationTimer()
        }
    }

    private func replyHoverFrame(in window: PiriFloatingPanel, at now: TimeInterval,
                                 materialization: CGFloat) -> PiriWorkspaceMotion.Frame {
        let frame = workspace.frame(at: now)
        guard controller.phase == .idle, case .reply? = frame.payload, frame.progress > 0.055 else { return frame }
        let layout = presentation.placement
        let reduceMotion = CuetMotion.reduced
        let reveal = min(frame.progress, materialization)
        let transform = PiriWorkspaceTransform(rect: frame.presentedRect(in: layout),
                                               orb: layout.orbCenter,
                                               progress: reduceMotion ? 1 : reveal, identity: frame.payload?.identity)
        let pointer = NSEvent.mouseLocation
        let localPoint = CGPoint(x: pointer.x - window.frame.minX, y: window.frame.maxY - pointer.y)
        let retracting = controller.isReplyRetracting
        controller.setReplyHovering(transform.contains(localPoint, cornerRadius: PiriWorkspaceMotion.cornerRadius)
                                    || PiriReplySourceStrip.containsPopover(at: pointer))
        guard retracting, !controller.isReplyRetracting else { return frame }
        return workspace.request(captureWorkspace(), at: now, reduceMotion: reduceMotion)
    }

    private func restoreOrbPlacement(in window: PiriFloatingPanel) {
        let preferred = rememberedOrb.flatMap { saved in
            NSScreen.screens.first { displayIdentity($0) == saved.displayID }
        }
        let screen = preferred ?? activeScreen()
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let center = rememberedOrb?.center(in: visible) ?? PiriOrbPlacement.defaultCenter(in: visible)
        let displayID = screen.map(displayIdentity)
        place(PiriOrbPlacement(center: center, visibleFrame: visible), on: displayID, in: window)
    }

    private func handleOrbDrag(_ drag: PiriOrbDrag) {
        switch drag {
        case .moved(let start, let pointer):
            guard let window = panel, window.isVisible, controller.phase.isVisible,
                  let center = placement?.center, let screen = screen(at: pointer) else { return }
            if dragStartCenter == nil {
                dragStartCenter = center
            }
            guard let dragStartCenter else { return }
            let desired = CGPoint(x: dragStartCenter.x + pointer.x - start.x,
                                  y: dragStartCenter.y + pointer.y - start.y)
            let displayID = displayIdentity(screen)
            let next = PiriOrbPlacement(center: desired, visibleFrame: screen.visibleFrame,
                                        wasAbove: displayID == placementDisplayID ? placement?.layout.opensAbove : nil)
            place(next, on: displayID, in: window)
            dragBookmark = .init(displayID: displayID, center: next.center, visibleFrame: screen.visibleFrame)
            backdropMonitor.requestSample(force: false, minInterval: 0.20)
        case .ended:
            finishOrbDrag()
        }
    }

    private func finishOrbDrag(refreshBackdrop: Bool = true) {
        guard dragStartCenter != nil else { return }
        dragStartCenter = nil
        if let bookmark = dragBookmark, bookmark.isValid, let data = try? JSONEncoder().encode(bookmark) {
            rememberedOrb = bookmark
            positionStore.set(data, forKey: PiriOrbPlacement.preferenceKey)
        }
        dragBookmark = nil
        if refreshBackdrop, let panel, panel.isVisible { backdropMonitor.requestSample(force: true) }
    }

    private func place(_ next: PiriOrbPlacement, on displayID: String?, in window: PiriFloatingPanel) {
        placement = next
        placementDisplayID = displayID
        if presentation.placement != next.layout {
            hitRegions.placeWorkspace(in: next.layout)
            withTransaction(Transaction(animation: nil)) { presentation.placement = next.layout }
        }
        if window.frame.size != next.frame.size {
            window.setFrame(next.frame, display: true)
        } else if window.frame.origin != next.frame.origin {
            window.setFrameOrigin(next.frame.origin)
        }
    }

    private func displayIdentity(_ screen: NSScreen) -> String {
        guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
            return screen.localizedName
        }
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return "display:\(id)" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    private func screen(at point: CGPoint) -> NSScreen? {
        let screens = NSScreen.screens
        if let containing = screens.first(where: { NSMouseInRect(point, $0.frame, false) }) { return containing }
        func distance(to rect: CGRect) -> CGFloat {
            let dx = max(0, max(rect.minX - point.x, point.x - rect.maxX))
            let dy = max(0, max(rect.minY - point.y, point.y - rect.maxY))
            return hypot(dx, dy)
        }
        return screens.min { distance(to: $0.frame) < distance(to: $1.frame) }
    }

    private func activeScreen() -> NSScreen? {
        screen(at: NSEvent.mouseLocation) ?? NSScreen.main
    }

    // MARK: - Event Monitors

    private func installMonitorsIfNeeded() {
        if globalEscapeMonitor == nil {
            globalEscapeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if let cgEvent = event.cgEvent, OrbPointerTransport.isSyntheticDesktopEvent(cgEvent) { return }
                guard event.keyCode == 53 else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.controller.isGestureVoiceActive else { return }
                    if PiriReplySourceStrip.dismissPopover() { return }
                    self.controller.dismiss(audible: true)
                }
            }
        }
        if localKeyMonitor == nil {
            localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if let cgEvent = event.cgEvent, OrbPointerTransport.isSyntheticDesktopEvent(cgEvent) { return event }
                guard let self, self.controller.phase.isVisible else { return event }
                if event.window === self.panel, (self.panel?.firstResponder as? NSTextView)?.hasMarkedText() != true {
                    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
                    if flags == .command, self.controller.canUsePresets, let digit = Int(event.charactersIgnoringModifiers ?? ""),
                       (1...5).contains(digit) {
                        if !event.isARepeat { self.controller.previewPreset(digit - 1) }
                        return nil
                    }
                    if flags.isEmpty, [36, 76].contains(event.keyCode), let id = self.controller.replacementID {
                        if !event.isARepeat { self.controller.replace(id) }
                        return nil
                    }
                }
                if event.keyCode == 53 { // Escape
                    if PiriReplySourceStrip.dismissPopover() { return nil }
                    self.controller.dismiss(audible: true)
                    return nil
                }
                return event
            }
        }
        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [
                .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged, .rightMouseUp
            ]) { [weak self] event in
                if let cgEvent = event.cgEvent, OrbPointerTransport.isSyntheticDesktopEvent(cgEvent) { return }
                let kind = event.type
                let point = event.locationInWindow
                let button = event.buttonNumber
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.controller.minimized || self.controller.voiceWriteback != nil || self.controller.isGestureVoiceActive
                        || PiriReplySourceStrip.containsPopover(at: point) {
                        self.outsidePress = nil
                        return
                    }
                    switch kind {
                    case .leftMouseDown, .rightMouseDown:
                        switch self.controller.phase {
                        case .idle, .typing, .error:
                            self.outsidePress = (point, button, self.controller.phase)
                        default:
                            self.outsidePress = nil
                        }
                    case .leftMouseDragged, .rightMouseDragged:
                        if let press = self.outsidePress, Self.isDrag(from: press.location, to: point) {
                            self.outsidePress = nil
                        }
                    case .leftMouseUp, .rightMouseUp:
                        guard let press = self.outsidePress, press.button == button else { return }
                        self.outsidePress = nil
                        guard self.controller.phase == press.phase, !Self.isDrag(from: press.location, to: point) else { return }
                        self.controller.dismiss()
                    default:
                        break
                    }
                }
            }
        }
    }

    private static func isDrag(from start: CGPoint, to current: CGPoint) -> Bool {
        hypot(current.x - start.x, current.y - start.y) >= 5
    }

    private func removeMonitors() {
        outsidePress = nil
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        if let globalEscapeMonitor {
            NSEvent.removeMonitor(globalEscapeMonitor)
            self.globalEscapeMonitor = nil
        }
    }
}

/// Passes clicks in the transparent space around the orb and card through to underlying windows.
private final class PassthroughHostingView<Content: View>: NSHostingView<Content> {
    private let hitRegions: PanelHitRegions

    init(rootView: Content, hitRegions: PanelHitRegions) {
        self.hitRegions = hitRegions
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @available(*, unavailable)
    required init(rootView: Content) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isInteractive(convert(point, from: superview)) else { return nil }
        return super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        guard let event else { return false }
        return isInteractive(convert(event.locationInWindow, from: nil))
    }

    private func isInteractive(_ local: NSPoint) -> Bool {
        let topLeft = CGPoint(
            x: local.x - bounds.minX,
            y: isFlipped ? local.y - bounds.minY : bounds.maxY - local.y
        )
        return hitRegions.contains(topLeftPoint: topLeft)
    }
}

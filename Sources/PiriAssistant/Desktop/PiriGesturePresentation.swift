import AppKit
import Combine
import ImageIO
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum PiriGestureGeometry {
    private static var primaryTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    static func appKit(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }

    static func quartz(_ rect: CGRect) -> CGRect { appKit(rect) }

    static func appKit(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryTop - point.y)
    }

    static func quartz(_ point: CGPoint) -> CGPoint { appKit(point) }

    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}

@MainActor
final class PiriGestureCandidatePanel: NSPanel {
    static let orbDiameter: CGFloat = 28
    fileprivate static let orbInset: CGFloat = 6
    static let toolbarHeight: CGFloat = 40
    static let dragWidth: CGFloat = 9
    static let thumbnailWidth: CGFloat = 28

    private let motion = PiriGestureCandidateMotion()
    private weak var controller: PiriController?
    private let openSettings: () -> Void
    private let onCardGeometryChanged: () -> Void

    private var revision = 0
    private var dismissing = false
    private var capsule = CGRect.zero
    private var layout: PiriSelectionCardLayout?
    private var toolbarMotion = PiriPanelMotion(visible: false)
    private var handoffMotion = PiriPanelMotion(visible: false)
    private var workspace = PiriWorkspaceMotion()
    private var displayLink: CADisplayLink?
    private let backdropMonitor = PiriBackdropMonitor()
    private var backdropOverride: PiriBackdropStyle?
    private var lastReportedCardVisible = false
    private var toolbarDrag: (pointer: CGPoint, toolbarOrigin: CGPoint)?
    private var translationTask: Task<Void, Never>?
    private var translationID: UUID?
    // Keep translation reply identity distinct from voice-turn cards.
    private var translationTurn = -1

    var interactionFrame: CGRect? {
        isVisible && !dismissing ? capsule : nil
    }

    var orbCenter: CGPoint? {
        interactionFrame.map { CGPoint(x: $0.minX + Self.orbInset + Self.orbDiameter / 2, y: $0.midY) }
    }

    var interactionFrames: [CGRect] {
        guard let interactionFrame else { return [] }
        return [interactionFrame] + [motion.geometry?.card].compactMap { $0 }
    }

    func setVoiceState(listening: Bool, heardSpeech: Bool, phase: PiriPhase, operating: Bool,
                       freshlySummoned: Bool = false) {
        guard !dismissing else { return }
        let wasListening = motion.isListening
        if motion.isListening != listening { motion.isListening = listening }
        if motion.heardSpeech != heardSpeech { motion.heardSpeech = heardSpeech }
        if freshlySummoned || (listening && !wasListening) {
            motion.summonSerial += 1
        }
        let mood: SiriOrb.Mood
        if phase.isWorking {
            mood = SiriOrb.Mood(phase: phase, heardSpeech: heardSpeech, operating: operating)
        } else if case .error = phase {
            mood = .failed
        } else if listening {
            mood = heardSpeech ? .listening : .waiting
        } else {
            mood = .resting
        }
        if motion.voiceMood != mood { motion.voiceMood = mood }
    }

    func setMotionRate(_ rate: Float) { motion.motionRate = rate }

    func setBackdropOverride(_ style: PiriBackdropStyle?) {
        backdropOverride = style
        if let style { motion.backdropStyle = style }
    }

    var currentBackdropStyle: PiriBackdropStyle {
        motion.backdropStyle
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(controller: PiriController?, openSettings: @escaping () -> Void,
         onCardGeometryChanged: @escaping () -> Void = {}) {
        self.controller = controller
        self.openSettings = openSettings
        self.onCardGeometryChanged = onCardGeometryChanged
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        identifier = NSUserInterfaceItemIdentifier("OregairuServiceWindow")
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        animationBehavior = .none
        isMovableByWindowBackground = false
    }

    func present(attachment: PiriGestureAttachment?, failure: String? = nil, anchor: CGRect,
                 callOnly: Bool = false, actions: (@escaping () -> Bool, @escaping () -> Void) -> AnyView?,
                 voice: @escaping () -> Void, attach: @escaping () -> Void, expand: ((PiriFloatingReply) -> Void)? = nil,
                 close: @escaping () -> Void) {
        cancelInlineTranslation()
        let center = CGPoint(x: anchor.midX, y: anchor.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) })
                ?? NSScreen.screens.first(where: { $0.frame.intersects(anchor) })
                ?? NSScreen.main else { return }
        let visible = screen.visibleFrame.insetBy(dx: 10, dy: 10)
        revision &+= 1
        let token = revision
        let ask = whenCurrent(token, run: attach)
        let controls = actions({ [weak self] in
            guard let self else { return false }
            return self.revision == token && !self.dismissing && self.isVisible
        }, ask)
        let desiredWidth: CGFloat
        if let controls, failure == nil {
            // Measure the localized buttons once. The gap beside the mark doubles
            // as a drag target, with no printed handle or divider.
            let width = ceil(NSHostingView(rootView: controls).fittingSize.width)
            let mark = callOnly ? 0 : Self.orbDiameter
            let thumbnail: CGFloat = if case .screenRegion = attachment { Self.thumbnailWidth + 6 } else { 0 }
            desiredWidth = 2 * Self.orbInset + mark + thumbnail + Self.dragWidth + width
        } else {
            desiredWidth = 224
        }
        let size = CGSize(width: min(desiredWidth, visible.width), height: Self.toolbarHeight)
        let placement = PiriSelectionCardLayout.placeToolbar(for: anchor, toolbarSize: size, visibleFrame: visible)
        capsule = placement.toolbar
        let layout = PiriSelectionCardLayout(toolbar: capsule, visibleFrame: visible,
                                             preferredOpensBelow: placement.opensBelow)
        self.layout = layout

        let reduceMotion = CuetMotion.reduced
        let now = CACurrentMediaTime()

        dismissing = false
        toolbarDrag = nil
        stopDisplayLink()
        backdropMonitor.stop()
        lastReportedCardVisible = false

        workspace = PiriWorkspaceMotion(replyWidth: layout.maxCardWidth)
        handoffMotion = PiriPanelMotion(visible: false)
        // A new selection can arrive while the previous capsule is fading.
        // Keep its current opacity and velocity instead of blinking back to zero.
        let continuing = isVisible && alphaValue > 0
        let initial = continuing ? toolbarMotion : PiriPanelMotion(visible: false)
        toolbarMotion = reduceMotion ? PiriPanelMotion(visible: true) : initial.retarget(
            visible: true, at: now, reduceMotion: false, firstFrameDelay: continuing ? 0 : 1.0 / 60.0
        )

        motion.isListening = false
        motion.heardSpeech = false
        motion.voiceMood = .resting
        motion.handoffProgress = 0
        motion.toolbarProgress = CGFloat(min(1, max(0, toolbarMotion.sample(at: now).position)))
        motion.opensBelow = layout.opensBelow
        motion.geometry = layout.frame(height: 0, progress: 0, reduceMotion: reduceMotion)
        motion.card = .hidden
        motion.expandableReply = nil
        if let backdropOverride {
            motion.backdropStyle = backdropOverride
        }

        let root = PiriGestureCandidateView(
            attachment: attachment,
            failure: attachment != nil ? nil : failure,
            motion: motion,
            controller: controller,
            openSettings: openSettings,
            measure: { [weak self] height, identity in self?.measureCard(height, for: identity) },
            beginDisclosure: { [weak self] in self?.beginDisclosure() },
            callOnly: callOnly, controls: controls,
            voice: whenCurrent(token, run: voice), attach: ask,
            expand: { [weak self] id, identity in
                guard let self, self.revision == token, !self.dismissing,
                      self.motion.card.acceptsInput, self.motion.card.payload?.identity == identity,
                      let binding = self.motion.expandableReply, binding.identity == identity, binding.source.id == id,
                      let rect = self.motion.geometry?.card, !rect.isEmpty else { return }
                expand?(binding.source)
            },
            close: whenCurrent(token, run: close),
            drag: { [weak self] phase, point in
                guard let self, self.revision == token, !self.dismissing else { return }
                self.dragToolbar(phase, at: point)
            }
        )
        if let host = contentView as? PiriGestureCandidateHost<PiriGestureCandidateView> {
            host.rootView = root
        } else {
            let host = PiriGestureCandidateHost(rootView: root) { [weak self] point in self?.contains(point) == true }
            host.sizingOptions = []
            contentView = host
        }

        setFrame(layout.window, display: true)
        ignoresMouseEvents = false
        if reduceMotion || !continuing { alphaValue = reduceMotion ? 1 : 0 }
        contentView?.layoutSubtreeIfNeeded()
        orderFrontRegardless()

        startBackdropMonitoring(on: screen, token: token)
        advancePresentation()
        startDisplayLinkIfNeeded()
    }

    func contains(_ screenPoint: CGPoint) -> Bool {
        guard let toolbar = interactionFrame else { return false }
        if NSBezierPath(roundedRect: toolbar, xRadius: toolbar.height / 2, yRadius: toolbar.height / 2)
            .contains(screenPoint) { return true }
        guard motion.card.acceptsInput, let transform = motion.geometry?.transform else { return false }
        return transform.contains(screenPoint)
    }

    func isToolbarDragStart(at point: CGPoint) -> Bool {
        guard let start = toolbarDrag?.pointer else { return false }
        return hypot(point.x - start.x, point.y - start.y) < 2
    }

    private func dragToolbar(_ phase: PiriGestureToolbarDragPhase, at point: CGPoint) {
        switch phase {
        case .began:
            guard let toolbar = interactionFrame, toolbar.contains(point) else { return }
            toolbarDrag = (point, toolbar.origin)
        case .changed:
            guard let drag = toolbarDrag, let layout,
                  let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? self.screen else { return }
            let visible = screen.visibleFrame.insetBy(dx: 10, dy: 10)
            let origin = CGPoint(x: drag.toolbarOrigin.x + point.x - drag.pointer.x,
                                 y: drag.toolbarOrigin.y + point.y - drag.pointer.y)
            let toolbar = PiriSelectionCardLayout.clampToolbar(at: origin, size: capsule.size, to: visible)
            guard toolbar != capsule || visible != layout.visibleFrame else { return }
            let moved = PiriSelectionCardLayout(toolbar: toolbar, visibleFrame: visible,
                                               preferredOpensBelow: layout.opensBelow)
            self.layout = moved
            capsule = toolbar
            if motion.opensBelow != moved.opensBelow { motion.opensBelow = moved.opensBelow }
            setFrame(moved.window, display: false)
            advancePresentation()
            onCardGeometryChanged()
            backdropMonitor.requestSample(minInterval: 0.18)
        case .ended:
            guard toolbarDrag != nil else { return }
            toolbarDrag = nil
            backdropMonitor.requestSample(force: true)
        }
    }

    @discardableResult
    func translateInline(title: String, valid: @escaping () -> Bool,
                         operation: @escaping @MainActor (_ emit: @escaping @MainActor (String) -> Void) async throws -> Void) -> Bool {
        guard isVisible, !dismissing, valid() else { return false }
        let previous = translationTask
        translationID = nil
        previous?.cancel()
        let identity = UUID()
        translationID = identity
        translationTurn -= 1
        let turn = translationTurn
        setVoiceState(listening: false, heardSpeech: false, phase: .thinking, operating: false)
        showConversation(.reply(.init(turn: turn, question: title, answer: "", activity: nil, showsMusicControls: false)))
        translationTask = Task { @MainActor [weak self] in
            var text = ""
            @MainActor func current() -> Bool {
                guard let self else { return false }
                return self.translationID == identity && self.isVisible && !Task.isCancelled && valid()
            }
            @MainActor func render() {
                self?.showConversation(.reply(.init(turn: turn, question: title, answer: text,
                                                     activity: nil, showsMusicControls: false)))
            }
            do {
                try await operation { delta in
                    guard current() else { return }
                    text += delta
                    self?.setVoiceState(listening: false, heardSpeech: false, phase: .responding, operating: false)
                    render()
                }
                guard current() else { return }
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self?.showConversation(.failure(turn: turn, question: title, message: "没有收到译文，请重试。"))
                } else { render() }
            } catch {
                guard current() else { return }
                self?.showConversation(.failure(turn: turn, question: title, message: error.localizedDescription))
            }
            guard current() else { return }
            self?.translationTask = nil
            self?.setVoiceState(listening: false, heardSpeech: false, phase: .idle, operating: false)
        }
        return true
    }

    func cancelInlineTranslation() {
        guard translationID != nil else { return }
        translationID = nil
        translationTask?.cancel()
        translationTask = nil
        showConversation(nil)
        setVoiceState(listening: false, heardSpeech: false, phase: .dormant, operating: false)
    }

    func showConversation(_ payload: PiriWorkspacePayload?, expandableReply: PiriFloatingReply? = nil) {
        guard isVisible, !dismissing else { return }
        let binding = payload.flatMap { payload in
            expandableReply.map { PiriGestureCandidateMotion.ExpandableReply(identity: payload.identity, source: $0) }
        }
        if motion.expandableReply != binding { motion.expandableReply = binding }
        let now = CACurrentMediaTime()
        let reduceMotion = CuetMotion.reduced
        _ = workspace.request(payload, at: now, reduceMotion: reduceMotion)
        advancePresentation(at: now)
        startDisplayLinkIfNeeded()
    }

    private func measureCard(_ height: CGFloat, for identity: PiriWorkspacePayload.Identity) {
        guard isVisible, !dismissing else { return }
        let now = CACurrentMediaTime()
        _ = workspace.measure(height, for: identity, at: now)
        advancePresentation(at: now)
        startDisplayLinkIfNeeded()
    }

    private func beginDisclosure() {
        guard !dismissing else { return }
        let now = CACurrentMediaTime()
        workspace.beginDisclosure(at: now)
        advancePresentation(at: now)
        startDisplayLinkIfNeeded()
    }

    func dismiss(handoff: Bool = false, immediately: Bool = false) {
        guard isVisible, !dismissing else { return }
        translationID = nil
        translationTask?.cancel()
        translationTask = nil
        revision &+= 1
        dismissing = true
        toolbarDrag = nil
        ignoresMouseEvents = true
        backdropMonitor.stop()

        let reduceMotion = CuetMotion.reduced
        if immediately || reduceMotion {
            finishDismissal()
            return
        }

        let now = CACurrentMediaTime()
        let cardVisible = motion.geometry?.card != nil && motion.card.progress > 0.05
        if cardVisible {
            _ = workspace.request(nil, at: now, reduceMotion: false, fastDismiss: true)
        }
        if handoff {
            handoffMotion = handoffMotion.retarget(visible: true, at: now, reduceMotion: false, profile: .composerDismiss)
            toolbarMotion = toolbarMotion.retarget(visible: false, at: now, reduceMotion: false,
                                                   firstFrameDelay: 0.05, profile: .workspaceDismiss)
        } else {
            let toolbarDelay: TimeInterval = cardVisible ? 0.11 : 0
            toolbarMotion = toolbarMotion.retarget(visible: false, at: now, reduceMotion: false,
                                                   firstFrameDelay: toolbarDelay, profile: .workspaceDismiss)
        }
        advancePresentation(at: now)
        startDisplayLinkIfNeeded()
    }

    private var needsDisplayFrames: Bool {
        toolbarMotion.end != nil || handoffMotion.end != nil || workspace.needsFrames
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, needsDisplayFrames else { return }
        let link = (screen ?? NSScreen.main)?.displayLink(target: self, selector: #selector(handleDisplayLink))
            ?? self.displayLink(target: self, selector: #selector(handleDisplayLink))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func handleDisplayLink() {
        advancePresentation(at: CACurrentMediaTime())
    }

    private func advancePresentation(at now: TimeInterval = CACurrentMediaTime()) {
        guard let layout else { return }
        let reduceMotion = CuetMotion.reduced
        let toolbarProgress = CGFloat(min(1, max(0, toolbarMotion.sample(at: now).position)))
        let handoffProgress = CGFloat(min(1, max(0, handoffMotion.sample(at: now).position)))
        let cardFrame = workspace.frame(at: now)
        let geometry = layout.frame(
            height: cardFrame.height,
            width: cardFrame.width,
            targetWidth: cardFrame.targetWidth,
            progress: cardFrame.progress,
            reduceMotion: reduceMotion
        )

        withTransaction(Transaction(animation: nil)) {
            if motion.toolbarProgress != toolbarProgress { motion.toolbarProgress = toolbarProgress }
            if motion.handoffProgress != handoffProgress { motion.handoffProgress = handoffProgress }
            if motion.geometry != geometry { motion.geometry = geometry }
            if motion.card != cardFrame { motion.card = cardFrame }
        }

        let targetAlpha = reduceMotion ? toolbarProgress : 1 - pow(1 - toolbarProgress, 2.3)
        if abs(alphaValue - targetAlpha) > 0.0005 {
            alphaValue = targetAlpha
        }

        let cardVisible = geometry.card != nil && cardFrame.acceptsInput
        if cardVisible != lastReportedCardVisible {
            lastReportedCardVisible = cardVisible
            onCardGeometryChanged()
            if cardVisible, !dismissing {
                backdropMonitor.requestSample(force: true)
            }
        } else if cardVisible, !dismissing, !workspace.needsFrames {
            backdropMonitor.requestSample(force: false, minInterval: 0.22)
        }

        if !dismissing, cardFrame.payload == nil, controller?.isReplyRetracting == true {
            controller?.finishReplyRetraction()
        }

        if toolbarMotion.end != nil, now >= (toolbarMotion.end ?? now) {
            toolbarMotion = PiriPanelMotion(value: toolbarMotion.target)
        }
        if handoffMotion.end != nil, now >= (handoffMotion.end ?? now) {
            handoffMotion = PiriPanelMotion(value: handoffMotion.target)
        }

        if dismissing, !needsDisplayFrames, toolbarProgress <= 0.002 {
            finishDismissal()
            return
        }
        if !needsDisplayFrames {
            stopDisplayLink()
        }
    }

    private func startBackdropMonitoring(on screen: NSScreen, token: Int) {
        guard !dismissing, backdropOverride == nil else { return }
        backdropMonitor.start(
            target: { [weak self] in
                guard let self, self.revision == token, !self.dismissing, self.backdropOverride == nil else { return nil }
                let center = CGPoint(x: self.capsule.midX, y: self.capsule.midY)
                let activeScreen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? self.screen ?? screen
                let targetRect = (self.motion.geometry?.restingCard.map { self.capsule.union($0) } ?? self.capsule)
                    .intersection(activeScreen.visibleFrame)
                guard !targetRect.isEmpty else { return nil }
                return PiriBackdropMonitor.Target(screenRect: targetRect, screen: activeScreen)
            },
            currentStyle: { [weak self] in
                self?.motion.backdropStyle ?? .cuetDefault
            },
            onUpdate: { [weak self] style in
                guard let self, self.revision == token, !self.dismissing, self.backdropOverride == nil else { return }
                let reduceMotion = CuetMotion.reduced
                withAnimation(PiriBackdropStyle.transitionAnimation(reduceMotion: reduceMotion)) {
                    self.motion.backdropStyle = style
                }
            }
        )
    }

    private func whenCurrent(_ token: Int, run: @escaping () -> Void) -> () -> Void {
        { [weak self] in
            guard let self, self.revision == token, !self.dismissing else { return }
            run()
        }
    }

    private func finishDismissal() {
        stopDisplayLink()
        backdropMonitor.stop()
        orderOut(nil)
        alphaValue = 0
        contentView = nil
        motion.geometry = nil
        motion.card = .hidden
        motion.expandableReply = nil
        layout = nil
        lastReportedCardVisible = false
    }
}

private enum PiriGestureToolbarDragPhase { case began, changed, ended }

/// The matched drag sequence stays on this view as its nonactivating window moves.
private struct PiriGestureToolbarDragHandle: NSViewRepresentable {
    let drag: (PiriGestureToolbarDragPhase, CGPoint) -> Void

    func makeNSView(context: Context) -> Handle {
        let handle = Handle()
        handle.toolTip = "拖动选区工具条"
        handle.drag = drag
        return handle
    }

    func updateNSView(_ nsView: Handle, context: Context) {
        nsView.drag = drag
    }

    final class Handle: NSView {
        var drag: ((PiriGestureToolbarDragPhase, CGPoint) -> Void)?
        private var pressed = false

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: pressed ? .closedHand : .openHand)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            pressed = true
            NSCursor.closedHand.set()
            drag?(.began, window.convertPoint(toScreen: event.locationInWindow))
        }

        override func mouseDragged(with event: NSEvent) {
            guard pressed, let window else { return }
            drag?(.changed, window.convertPoint(toScreen: event.locationInWindow))
        }

        override func mouseUp(with event: NSEvent) {
            guard pressed, let window else { return }
            pressed = false
            window.invalidateCursorRects(for: self)
            let inHandle = bounds.contains(convert(event.locationInWindow, from: nil))
            (inHandle ? NSCursor.openHand : NSCursor.arrow).set()
            drag?(.ended, window.convertPoint(toScreen: event.locationInWindow))
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil, pressed {
                pressed = false
                NSCursor.arrow.set()
            }
            super.viewWillMove(toWindow: newWindow)
        }
    }
}

@MainActor
private final class PiriGestureCandidateMotion: ObservableObject {
    struct ExpandableReply: Equatable {
        let identity: PiriWorkspacePayload.Identity
        let source: PiriFloatingReply
    }
    @Published var toolbarProgress: CGFloat = 1
    @Published var handoffProgress: CGFloat = 0
    @Published var opensBelow = true
    @Published var isListening = false
    @Published var heardSpeech = false
    @Published var summonSerial = 0
    @Published var motionRate: Float = 1
    @Published var voiceMood: SiriOrb.Mood = .resting
    @Published var backdropStyle: PiriBackdropStyle = .cuetDefault
    @Published var geometry: PiriSelectionCardLayout.Frame?
    @Published var card = PiriWorkspaceMotion.Frame.hidden
    @Published var expandableReply: ExpandableReply?
}

private final class PiriGestureCandidateHost<Content: View>: NSHostingView<Content> {
    private let containsScreenPoint: (CGPoint) -> Bool

    init(rootView: Content, containsScreenPoint: @escaping (CGPoint) -> Bool) {
        self.containsScreenPoint = containsScreenPoint
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @available(*, unavailable)
    required init(rootView: Content) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let window, containsScreenPoint(window.convertPoint(toScreen: superview?.convert(point, to: nil) ?? point)) else {
            return nil
        }
        return super.hitTest(point)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        guard let event, let window else { return false }
        return containsScreenPoint(window.convertPoint(toScreen: event.locationInWindow))
    }
}

private struct PiriGestureCandidateView: View {
    private struct Measurement: Equatable {
        let height: CGFloat
        let identity: PiriWorkspacePayload.Identity
    }

    let attachment: PiriGestureAttachment?
    let failure: String?
    @ObservedObject var motion: PiriGestureCandidateMotion
    let controller: PiriController?
    let openSettings: () -> Void
    let measure: (CGFloat, PiriWorkspacePayload.Identity) -> Void
    let beginDisclosure: () -> Void
    let callOnly: Bool
    let controls: AnyView?
    let voice: () -> Void
    let attach: () -> Void
    let expand: (UUID, PiriWorkspacePayload.Identity) -> Void
    let close: () -> Void
    let drag: (PiriGestureToolbarDragPhase, CGPoint) -> Void

    @ViewState private var hoveredAction: String? = nil
    @ViewState private var hoveringOrb = false
    @ViewState private var orbPointerTilt: CGPoint = .zero
    @CuetReducedMotion private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private var orbSize: CGFloat { PiriGestureCandidatePanel.orbDiameter }
    private var orbInset: CGFloat { PiriGestureCandidatePanel.orbInset }

    var body: some View {
        if let geometry = motion.geometry {
            let toolbarOrigin = geometry.topLeft(geometry.toolbar)
            let entrance = reduceMotion ? 1 : motion.toolbarProgress
            let handoff = reduceMotion ? 0 : motion.handoffProgress
            let liftDirection: CGFloat = motion.opensBelow ? -1 : 1
            let toolbarLift: CGFloat = reduceMotion ? 0 : liftDirection * 4 * pow(1 - entrance, 1.35)
            let toolbarScaleX = (0.97 + 0.03 * entrance) * (1 - 0.04 * handoff)
            let toolbarScaleY = toolbarScaleX
            let orbAnchor = UnitPoint(x: (orbInset + orbSize / 2) / max(1, geometry.toolbar.width), y: 0.5)
            let toolbarOpacity = (1 - handoff) * smooth(entrance, from: 0.0, through: 0.24)

            ZStack(alignment: .topLeading) {
                Color.clear
                    .frame(width: geometry.window.width, height: geometry.window.height)
                    .allowsHitTesting(false)

                if let controller,
                   let payload = motion.card.payload,
                   let rect = geometry.card,
                   let transform = geometry.transform {
                    let cardOrigin = geometry.topLeft(rect)
                    cardSurface(
                        controller,
                        payload: payload,
                        size: rect.size,
                        contentWidth: geometry.contentWidth,
                        heightLimit: geometry.heightLimit,
                        transform: transform
                    )
                    .offset(x: cardOrigin.x, y: cardOrigin.y)
                }

                toolbarCapsule(size: geometry.toolbar.size, entrance: entrance, shellOpacity: toolbarOpacity)
                    .scaleEffect(x: toolbarScaleX, y: toolbarScaleY, anchor: handoff > 0.001 ? orbAnchor : .center)
                    .offset(y: toolbarLift)
                    .offset(x: toolbarOrigin.x, y: toolbarOrigin.y)
            }
            .overlay(alignment: .topLeading) {
                if failure == nil && !callOnly {
                    orbControl(entrance: entrance, handoff: handoff)
                        .offset(x: toolbarOrigin.x + orbInset, y: toolbarOrigin.y + orbInset + toolbarLift)
                }
            }
            .frame(width: geometry.window.width, height: geometry.window.height, alignment: .topLeading)
        }
    }

    private func orbControl(entrance: CGFloat, handoff: CGFloat) -> some View {
        let orbScale = (0.92 + 0.08 * entrance)
            * (hoveringOrb && !reduceMotion ? 1.05 : 1.0)
            * (1 - 0.04 * handoff)
        let orbAlpha = smooth(entrance, from: 0.02, through: 0.42) * (1 - smooth(handoff, from: 0.55, through: 1.0))

        return Button(action: voice) {
            ZStack {
                Color.clear
                    .frame(width: orbSize * 0.85, height: orbSize * 0.85)
                    .piriPaper(in: .circle)
                    .mask {
                        RadialGradient(
                            stops: [
                                .init(color: .white, location: 0),
                                .init(color: .white, location: 0.82),
                                .init(color: .clear, location: 0.995)
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: orbSize * 0.425
                        )
                    }

                SiriOrb(
                    mood: motion.voiceMood,
                    softGlow: PiriSettings.shared.orbGlowEnabled,
                    levels: controller?.levels,
                    size: orbSize,
                    summonSerial: motion.summonSerial,
                    ripple: controller?.orbRipple,
                    pointerTilt: orbPointerTilt,
                    paused: entrance < 0.01,
                    hasGlassBacking: true,
                    isDarkBackdrop: motion.backdropStyle.isDark,
                    materialization: Float(min(1, max(0, entrance))),
                    motionRate: motion.motionRate
                )
                .allowsHitTesting(false)
            }
            .frame(width: orbSize, height: orbSize)
            .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.88))
        .scaleEffect(orbScale)
        .opacity(orbAlpha)
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let location):
                if !hoveringOrb {
                    withAnimation(.easeOut(duration: 0.14)) { hoveringOrb = true }
                    controller?.playInterfaceCue(.orbHover, scale: 0.72)
                }
                let nx = min(1, max(-1, (location.x / max(1, orbSize) - 0.5) * 2))
                let ny = min(1, max(-1, (location.y / max(1, orbSize) - 0.5) * 2))
                orbPointerTilt = CGPoint(x: nx, y: ny)
            case .ended:
                withAnimation(.easeOut(duration: 0.16)) { hoveringOrb = false }
                orbPointerTilt = .zero
            }
        }
        .accessibilityLabel(motion.isListening ? "暂停语音聆听" : "对选区语音提问")
        .help(motion.isListening ? "正在聆听选区提问（点击暂停）" : "点击继续对选区语音提问")
    }

    private func toolbarCapsule(size: CGSize, entrance: CGFloat, shellOpacity: CGFloat) -> some View {
        let style = motion.backdropStyle
        let palette = CuetPalette.resolve(isDark: style.isDark)
        let contentReveal = reduceMotion ? 1 : smooth(entrance, from: 0.16, through: 0.88)
        let capsuleRadius = size.height / 2

        return HStack(spacing: 0) {
            if let failure {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.danger)
                    .padding(.leading, 4)
                Text(failure)
                    .font(CuetFont.sans(12, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                iconActionButton("关闭", icon: "xmark", iconSize: 10.5, help: "关闭（Esc）", run: close)
            } else {
                if !callOnly {
                    Color.clear.frame(width: orbSize, height: orbSize).accessibilityHidden(true)
                    if case .screenRegion(let imageData)? = attachment {
                        PiriGestureThumbnail(data: imageData, size: CGSize(width: PiriGestureCandidatePanel.thumbnailWidth, height: 22))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(.leading, 6)
                            .help("已圈选屏幕区域")
                    }
                }
                PiriGestureToolbarDragHandle(drag: drag)
                    .frame(width: PiriGestureCandidatePanel.dragWidth, height: 28)
                    .accessibilityLabel("拖动选区工具条")
                controls
            }
        }
        .opacity(contentReveal * shellOpacity)
        .foregroundStyle(palette.ink)
        .padding(.horizontal, orbInset)
        .frame(width: size.width, height: size.height, alignment: .leading)
        .environment(\.colorScheme, style.colorScheme)
        .background {
            PiriAdaptiveGlassSurface(
                style: style,
                cornerRadius: capsuleRadius,
                interactive: false,
                shellOpacity: shellOpacity,
                clearBorderOpacity: 0,
                hitTestFloor: false
            )
        }
        .clipShape(Capsule(style: .continuous))
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.24), value: hoveredAction)
    }

    private func iconActionButton(_ title: String, icon: String, iconSize: CGFloat = 11,
                                  help: String? = nil, run: @escaping () -> Void) -> some View {
        let hovered = hoveredAction == title
        let palette = CuetPalette.resolve(isDark: motion.backdropStyle.isDark)
        return Button(action: run) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(hovered ? palette.selected : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
        .onHover { hoveredAction = $0 ? title : (hoveredAction == title ? nil : hoveredAction) }
        .foregroundStyle(hovered ? palette.ink : palette.inkSecondary)
        .accessibilityLabel(title)
        .help(help ?? title)
    }

    private func cardSurface(_ controller: PiriController, payload: PiriWorkspacePayload,
                             size: CGSize, contentWidth: CGFloat, heightLimit: CGFloat,
                             transform: PiriSelectionCardLayout.SurfaceTransform) -> some View {
        let frame = motion.card
        let style = motion.backdropStyle
        let shape = RoundedRectangle(cornerRadius: transform.cornerRadius, style: .continuous)
        let isTranscript = payload.identity == .transcript
        let transcriptClipHeight = max(1, size.height - PiriWorkspaceMotion.conversationVerticalPadding + 3)
        let acceptsInput = frame.acceptsInput && transform.contentOpacity > 0.5
        let shellAlignment: Alignment = motion.opensBelow ? .top : .bottom
        let expandAction: (() -> Void)? = {
            guard acceptsInput, let binding = motion.expandableReply, binding.identity == payload.identity,
                  case .reply(let displayed) = payload, !displayed.isUpdatingFollowUp,
                  displayed.question == binding.source.question, displayed.answer == binding.source.answer else {
                return nil
            }
            return { expand(binding.source.id, binding.identity) }
        }()

        return ZStack(alignment: shellAlignment) {
            PiriConversationView(
                controller: controller,
                payload: payload,
                width: contentWidth,
                heightLimit: heightLimit,
                openSettings: openSettings,
                openInWorkspace: expandAction,
                inlineActions: .init(
                    isListening: motion.isListening,
                    toggleVoice: voice,
                    sendToPiri: attach,
                    close: close
                )
            )
            .frame(width: contentWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: Measurement.self) { proxy in
                Measurement(height: proxy.size.height, identity: payload.identity)
            } action: { reading in
                measure(reading.height, reading.identity)
            }
            .environment(\.piriBeginReplyDisclosure, beginDisclosure)
            .environment(\.piriReplySoundCue) { cue, scale in controller.playInterfaceCue(cue, scale: scale) }
            .environment(\.cuetHandoffStore, controller.handoffs)
            .environment(\.cuetOpenHandoff) { handoff in
                controller.openHandoff(handoff)
            }
            .environment(\.cuetStopHandoffTask) { taskID in
                controller.cancelBackgroundTask(id: taskID)
            }
            .frame(height: isTranscript ? transcriptClipHeight : nil, alignment: .topLeading)
            .clipped()
            .offset(y: reduceMotion ? 0 : transform.contentLift)
            .opacity(transform.contentOpacity)
            .piriLegibilityShadow(opacity: style.textShadowOpacity * transform.contentOpacity, radius: 2.0, y: 0.6)
        }
        .opacity(transform.shellOpacity)
        .environment(\.colorScheme, style.colorScheme)
        .frame(width: size.width, height: size.height, alignment: shellAlignment)
        .background {
            PiriAdaptiveGlassSurface(
                style: style,
                cornerRadius: transform.cornerRadius,
                interactive: false,
                shellOpacity: transform.shellOpacity,
                clearBorderOpacity: 0,
                hitTestFloor: false
            )
        }
        .clipShape(shape)
        .allowsHitTesting(acceptsInput)
        .accessibilityHidden(!acceptsInput)
    }

    private func smooth(_ value: CGFloat, from start: CGFloat, through end: CGFloat) -> CGFloat {
        let t = min(1, max(0, (value - start) / max(0.0001, end - start)))
        return t * t * (3 - 2 * t)
    }
}

/// A click-through pearlescent optical lasso overlay, fixed to the display where the right drag began.
@MainActor
final class PiriLassoOverlay {
    private let panel: NSPanel
    private let trail: PiriLassoTrailView
    let quartzFrame: CGRect

    init(screen: NSScreen, displayID: CGDirectDisplayID, at origin: CGPoint) {
        quartzFrame = CGDisplayBounds(displayID)
        let contentBounds = CGRect(origin: .zero, size: screen.frame.size)
        trail = PiriLassoTrailView(frame: contentBounds)
        trail.wantsLayer = true
        trail.layer?.isOpaque = false
        panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false, screen: screen)
        panel.setFrame(screen.frame, display: true)
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.identifier = NSUserInterfaceItemIdentifier("OregairuServiceWindow")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.contentView = trail

        advance(to: origin)
        let reduceMotion = CuetMotion.reduced
        trail.layer?.opacity = reduceMotion ? 1 : 0
        panel.orderFrontRegardless()
        if !reduceMotion {
            fadeTrail(to: 1, duration: 0.09, timing: .easeOut)
        }
    }

    func advance(to point: CGPoint) {
        trail.append(CGPoint(x: min(max(point.x - quartzFrame.minX, 0), quartzFrame.width),
                             y: min(max(point.y - quartzFrame.minY, 0), quartzFrame.height)))
    }

    var quartzPoints: [CGPoint] {
        trail.points.map { CGPoint(x: $0.x + quartzFrame.minX, y: $0.y + quartzFrame.minY) }
    }

    func dismiss() { panel.orderOut(nil) }

    /// Closes the pearlescent loop and dissolves with a soft optical capture pulse while ScreenCaptureKit captures in parallel.
    func dissolveForCapture() async {
        guard !Task.isCancelled, !CuetMotion.reduced else {
            dismiss()
            return
        }
        trail.closeLoop()
        let duration = 0.165
        if let layer = trail.layer {
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [layer.presentation()?.opacity ?? layer.opacity, Float(1.0), Float(0.0)]
            fade.keyTimes = [0, 0.24, 1.0]
            fade.duration = duration
            fade.timingFunctions = [
                CAMediaTimingFunction(name: .easeOut),
                CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            ]
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.opacity = 0
            layer.add(fade, forKey: "opacity")
            CATransaction.commit()
        }
        try? await Task.sleep(for: .seconds(duration))
        dismiss()
    }

    private func fadeTrail(to opacity: Float, duration: CFTimeInterval, timing: CAMediaTimingFunctionName) {
        guard let layer = trail.layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
        fade.toValue = opacity
        fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(name: timing)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = opacity
        layer.add(fade, forKey: "opacity")
        CATransaction.commit()
    }

}

@MainActor
private final class PiriLassoTrailView: NSView {
    private(set) var points: [CGPoint] = []
    private var cursor: CGPoint?
    private var extent: CGRect = .null
    private var closed = false

    override var isFlipped: Bool { true }

    func append(_ point: CGPoint) {
        guard cursor != point else { return }
        closed = false
        cursor = point
        extent = extent.union(CGRect(origin: point, size: .zero))
        if points.last.map({ hypot(point.x - $0.x, point.y - $0.y) >= 1.5 }) ?? true {
            if points.count == 1024 { points = stride(from: 0, to: points.count, by: 2).map { points[$0] } }
            points.append(point)
        }
        setNeedsDisplay(extent.insetBy(dx: -14, dy: -14))
    }

    func closeLoop() {
        guard !closed, points.count >= 3 else { return }
        closed = true
        setNeedsDisplay(extent.insetBy(dx: -16, dy: -16))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setBlendMode(.clear)
        context.fill(dirtyRect)
        context.setBlendMode(.normal)

        guard let cursor else { return }
        var track = points
        if !closed, track.last != cursor { track.append(cursor) }
        PiriOpticalLassoRenderer.draw(
            points: track,
            closed: closed,
            cursorTip: closed ? nil : cursor,
            in: context,
            bounds: bounds,
            displayScale: 1,
            dimOutsideClosed: false,
            veilOpacity: 1
        )
    }
}

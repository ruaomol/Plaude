import Accessibility
import AppKit
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

/// Tracks interactive subview rectangles inside the fixed-size transparent NSPanel
/// so clicks in empty space pass straight through to desktop apps.
@MainActor
final class PanelHitRegions {
    struct WorkspacePaint: Equatable {
        let identity: PiriWorkspacePayload.Identity
        let rect: CGRect
        let layout: PiriOrbPlacement.Layout
        var interactive = true
    }

    var orbRect: CGRect = .zero
    var workspace: PiriWorkspacePayload.Identity? {
        didSet {
            if workspace == nil { activePaint = nil }
            else if let workspacePaint, workspacePaint.identity == workspace, workspacePaint.layout == layout {
                activePaint = workspacePaint
            }
        }
    }
    private var layout = PiriOrbPlacement.Layout()
    private var activePaint: WorkspacePaint?
    private var paint: WorkspacePaint?
    var workspacePaint: WorkspacePaint? {
        get { paint }
        set {
            guard let newValue else {
                paint = nil
                activePaint = nil
                return
            }
            guard newValue.layout == layout, workspace == nil || workspace == newValue.identity else { return }
            paint = newValue
            if workspace == newValue.identity { activePaint = newValue }
        }
    }

    func placeWorkspace(in layout: PiriOrbPlacement.Layout) {
        guard self.layout != layout else { return }
        self.layout = layout
        workspacePaint = nil
    }

    func paintedWorkspace(for identity: PiriWorkspacePayload.Identity?, in layout: PiriOrbPlacement.Layout) -> CGRect? {
        guard let workspacePaint, workspacePaint.identity == identity, workspacePaint.layout == layout else { return nil }
        return workspacePaint.rect
    }

    func contains(topLeftPoint pt: CGPoint) -> Bool {
        if !orbRect.isEmpty, orbRect.insetBy(dx: -6, dy: -6).contains(pt) { return true }
        guard workspace != nil, let activePaint, activePaint.layout == layout,
              activePaint.interactive, !activePaint.rect.isEmpty else { return false }
        return activePaint.rect.insetBy(dx: -6, dy: -6).contains(pt)
    }
}

enum PiriOrbDrag {
    case moved(from: CGPoint, to: CGPoint)
    case ended
}

struct PiriSurfaceView: View {
    private enum OrbPress { case idle, pending, holding, moving, cancelled }
    private struct WorkspaceMeasurement: Equatable {
        let identity: PiriWorkspacePayload.Identity
        let height: CGFloat
    }

    private struct WorkspaceGlass {
        let rect: CGRect
        let radius: CGFloat
        let opacity: CGFloat
        let contentOpacity: CGFloat
        let textReveal: CGFloat
        let buttonReveal: CGFloat
        let sheenProgress: CGFloat
        let sheenOpacity: CGFloat
    }

    @ObservedObject var controller: PiriController
    @ObservedObject var settings: PiriSettings
    @ObservedObject var presentation: PiriPanelPresentation
    let hitRegions: PanelHitRegions
    var openSettings: () -> Void
    var openReplyInWorkspace: ((PiriWorkspacePayload.Identity, UUID) -> Void)? = nil
    var reportWorkspaceHeight: (CGFloat, PiriWorkspacePayload.Identity) -> Void = { _, _ in }
    var moveOrb: (PiriOrbDrag) -> Void = { _ in }
    var workspaceDidPaint: () -> Void = {}

    @CuetReducedMotion private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var typingFocused: Bool
    @GestureState private var orbPressed = false
    @ViewState private var hoveringOrb = false
    @ViewState private var orbPointerTilt: CGPoint = .zero
    @ViewState private var dropTargeted = false
    @ViewState private var orbPress: OrbPress = .idle
    @ViewState private var pressBeganInComposer = false
    @ViewState private var orbPressOrigin = CGPoint.zero
    @ViewState private var orbHoldTask: Task<Void, Never>?
    @ViewState private var draftReveal = PiriSpeechReveal()

    static let panelWidth = PiriOrbPlacement.standardPanelSize.width
    static let panelHeight = PiriOrbPlacement.standardPanelSize.height
    private var cardWidth: CGFloat { presentation.placement.workspaceWidth }
    private let orbSize = PiriOrbPlacement.orbRadius * 2
    private let composerOrbSize: CGFloat = 28
    private let composerOrbInset: CGFloat = 10
    private let composerRowHeight: CGFloat = 46
    private var phase: PiriPhase { controller.phase.isVisible ? controller.phase : presentation.lastVisiblePhase }
    private var isTyping: Bool { phase == .typing }
    private var workspaceHeightLimit: CGFloat { presentation.placement.workspaceHeightLimit }
    private var awaitingReply: Bool { controller.phase.isWorking && !controller.response.contains { !$0.isWhitespace } }
    private var canFocusComposer: Bool {
        guard controller.phase == .typing,
              presentation.workspace.isCurrent,
              presentation.workspace.payload?.identity == .composer else { return false }
        let handoff = presentation.frame.composer
        return !handoff.connectsGlass || handoff.voiceAmount <= 0.14
    }
    private var orbPhase: PiriPhase {
        if controller.isDraftListening { return .listening }
        return awaitingReply ? .thinking : phase
    }
    private var orbMood: SiriOrb.Mood {
        if controller.isDraftListening {
            return SiriOrb.Mood(phase: .listening, heardSpeech: controller.heardSpeech)
        }
        if dropTargeted { return .curious }
        if controller.celebratedAction && phase == .idle { return .delighted }
        return SiriOrb.Mood(phase: orbPhase, heardSpeech: controller.heardSpeech,
                            operating: controller.hasRunningOperation)
    }
    private var draftVoiceLabel: String { controller.isDraftListening ? "停止听写" : "开始听写" }

    private var draftInput: PiriSpeechReveal.Input {
        .init(text: controller.typed, confirmedPrefix: controller.draftVoiceConfirmedPrefix,
              animates: controller.phase == .typing && controller.isDraftListening && !reduceMotion)
    }

    var body: some View {
        surface(at: presentation.frame)
            .tint(Color.assistantClay)
            .frame(width: presentation.placement.panelSize.width, height: presentation.placement.panelSize.height,
                   alignment: .topLeading)
            .coordinateSpace(name: "piriPanel")
            .allowsHitTesting(controller.phase.isVisible && presentation.frame.progress >= 0.08)
            .accessibilityHidden(!controller.phase.isVisible)
            .onChange(of: dropTargeted) { _, targeted in
                controller.updateOrbDropTarget(targeted)
                if targeted {
                    controller.triggerOrbRipple(strength: 0.72)
                    controller.playInterfaceCue(.orbTouch, scale: 0.62)
                }
            }
            .onChange(of: presentation.workspace.payload?.identity) { previous, current in
                guard controller.phase.isVisible else { return }
                if current == .transcript, previous != .transcript {
                    controller.playInterfaceCue(.messageAppear, scale: 0.85)
                }
            }
            .onChange(of: awaitingReply) { _, pending in
                if pending, controller.phase.isVisible, presentation.lastVisiblePhase.isVisible {
                    let message = controller.voiceWriteback == nil ? "正在准备回复" : "正在整理听写"
                    AccessibilityNotification.Announcement(message).post()
                }
            }
            .onChange(of: draftInput, initial: true) { _, input in
                draftReveal.update(input, at: CACurrentMediaTime())
            }
            .task(id: canFocusComposer) {
                guard canFocusComposer else {
                    typingFocused = false
                    return
                }
                await Task.yield()
                guard !Task.isCancelled, canFocusComposer else { return }
                typingFocused = true
            }
    }

    private func surface(at frame: PiriPanelPresentation.Frame) -> some View {
        let position = frame.progress
        let workspace = presentation.workspace
        let handoff = frame.composer
        let amount = handoff.voiceAmount
        let layout = presentation.placement
        let height = workspace.payload == nil ? min(workspaceHeightLimit, handoff.composerHeight)
            : workspace.presentedHeight(in: layout)
        let full = layout.workspaceRect(height: height)
        let base = workspace.payload == nil ? full : workspace.presentedRect(in: layout)
        let composerAnchor = CGPoint(x: full.minX + composerOrbInset + composerOrbSize / 2,
                                     y: full.minY + composerRowHeight / 2)
        let composerPayload = workspace.payload?.identity == .composer
        // Phase and workspace publications can precede the first display tick. Stage a
        // newly mounted composer in the orb silhouette until the handoff clock starts.
        let stagingComposer = composerPayload && controller.phase == .typing && amount == 1
            && presentation.lastVisiblePhase.isVisible
        let connectsGlass = !reduceMotion && (handoff.connectsGlass || stagingComposer)
            && (composerPayload || workspace.payload == nil)
        let orbCenter = handoffCenter(at: amount, from: composerAnchor, to: layout.orbCenter)
        let sizeBlend = fade(amount, from: 0.06, through: 0.94)
        let flightLift: CGFloat = connectsGlass && !reduceMotion ? 1 + 0.045 * sin(.pi * amount) : 1
        let orbDiameter = interpolate(composerOrbSize, orbSize, sizeBlend) * flightLift
        let flightSquish = connectsGlass && !reduceMotion
            ? handoffSquish(at: amount, velocity: handoff.velocity, from: composerAnchor, to: layout.orbCenter) : .zero
        let glass = workspaceGlass(frame: workspace, handoff: handoff, base: base, orbCenter: orbCenter,
                                   orbDiameter: orbDiameter, connected: connectsGlass)
        let orbProgress = reduceMotion ? 1 : fade(position, from: 0.015, through: 0.44)
        let materialization = reduceMotion ? 1 : position
        let easeMat = fade(materialization, from: 0.0, through: 1.0)
        let scale = 0.94 + 0.06 * easeMat
        let dropScale: CGFloat = dropTargeted && !reduceMotion ? 1.04 : 1
        let hitDiameter = scale * orbDiameter * dropScale
        let entranceLift: CGFloat = reduceMotion ? 0 : 7 * (1 - materialization)
        let orbHitRect = CGRect(x: orbCenter.x - hitDiameter / 2, y: orbCenter.y + entranceLift - hitDiameter / 2,
                                width: hitDiameter, height: hitDiameter)
        let orbBacking = connectsGlass ? 1 - glass.opacity : fade(amount, from: 0.24, through: 0.80)
        return ZStack(alignment: .topLeading) {
            Color.clear.frame(width: layout.panelSize.width, height: layout.panelSize.height)
                .allowsHitTesting(false)
            if workspace.payload != nil || connectsGlass {
                workspaceSurface(workspace.payload, frame: workspace, geometry: glass,
                                 contentWidth: workspace.contentWidth(in: layout),
                                 connected: connectsGlass, materialization: materialization, layout: layout)
            }
        }
        // Keep the Metal surface above the glass layer so it is never a backdrop sample.
        .overlay(alignment: .topLeading) {
            orbButton(materialization: materialization, backing: orbBacking,
                      flightSquish: flightSquish,
                      settledVoiceOrb: amount == 1 && !connectsGlass)
                .scaleEffect(dropScale)
                .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.28), value: dropTargeted)
                .scaleEffect(scale * orbDiameter / orbSize)
                .offset(x: orbCenter.x - orbSize / 2, y: orbCenter.y - orbSize / 2 + entranceLift)
                .opacity(orbProgress)
        }
        .onChange(of: orbHitRect, initial: true) { _, rect in hitRegions.orbRect = rect }
    }

    private func handoffControl(from start: CGPoint, to end: CGPoint) -> CGPoint {
        let bend: CGFloat = presentation.placement.opensAbove ? 2 : -2
        return CGPoint(x: interpolate(start.x, end.x, 0.62), y: start.y + bend)
    }

    /// Quadratic Bézier trajectory between the docked composer orb and the floating voice orb.
    /// Both axes start together on frame 1 with zero dead-zone stall and trace one organic swoop.
    private func handoffCenter(at voiceAmount: CGFloat, from p0: CGPoint, to p2: CGPoint) -> CGPoint {
        let t = min(1, max(0, voiceAmount))
        let inv = 1 - t
        let p1 = handoffControl(from: p0, to: p2)
        return CGPoint(
            x: inv * inv * p0.x + 2 * inv * t * p1.x + t * t * p2.x,
            y: inv * inv * p0.y + 2 * inv * t * p1.y + t * t * p2.y
        )
    }

    /// Computes subtle liquid-glass elongation along the instantaneous Bézier flight tangent.
    private func handoffSquish(at voiceAmount: CGFloat, velocity: CGFloat, from p0: CGPoint, to p2: CGPoint) -> CGSize {
        let t = min(1, max(0, voiceAmount))
        let envelope = sin(.pi * t)
        guard envelope > 0.001, abs(velocity) > 0.01 else { return .zero }
        let p1 = handoffControl(from: p0, to: p2)
        let dx = 2 * (1 - t) * (p1.x - p0.x) + 2 * t * (p2.x - p1.x)
        let dy = 2 * (1 - t) * (p1.y - p0.y) + 2 * t * (p2.y - p1.y)
        let length = max(1, hypot(dx, dy))
        let speed = min(0.55, max(-0.55, velocity * 0.13)) * envelope
        return CGSize(width: (dx / length) * speed, height: (dy / length) * speed)
    }

    private func interpolate(_ start: CGFloat, _ end: CGFloat, _ amount: CGFloat) -> CGFloat {
        start + (end - start) * amount
    }

    private func workspaceGlass(frame: PiriWorkspaceMotion.Frame, handoff: PiriComposerMotion.Frame,
                                base: CGRect, orbCenter: CGPoint, orbDiameter: CGFloat, connected: Bool) -> WorkspaceGlass {
        guard connected else {
            return WorkspaceGlass(rect: base, radius: PiriWorkspaceMotion.cornerRadius,
                                  opacity: frame.progress, contentOpacity: 1,
                                  textReveal: 1, buttonReveal: 1, sheenProgress: 1, sheenOpacity: 0)
        }
        let capsuleProgress = 1 - min(1, max(0, handoff.voiceAmount))
        let orbGlass = orbDiameter * 0.83

        // Extrude smoothly from the orb's circular glass silhouette into the full capsule
        // with a whisper-subtle arrival cushion and zero vertical bloat mid-flight.
        let widthReveal = fade(capsuleProgress, from: 0.06, through: 0.88)
        let heightReveal = fade(capsuleProgress, from: 0.08, through: 0.84)
        let anchorReveal = fade(capsuleProgress, from: 0.04, through: 0.90)
        // Subtle complementary horizontal breath as the capsule opens or pulls shut.
        let settleBreath = sin(.pi * fade(capsuleProgress, from: 0.72, through: 1.0)) * 0.014
        let intakeCompress = sin(.pi * fade(capsuleProgress, from: 0.10, through: 0.52)) * 0.024

        let width = interpolate(orbGlass, base.width, widthReveal) * (1 + settleBreath)
        let height = interpolate(orbGlass, base.height, heightReveal) * (1 - intakeCompress)

        // Keep the liquid orb continuously nested inside the morphing glass pill at every frame.
        let desiredCenterX = interpolate(orbCenter.x, base.midX, anchorReveal)
        let minCenterX = orbCenter.x - width / 2 + orbGlass * 0.48
        let maxCenterX = orbCenter.x + width / 2 - orbGlass * 0.48
        let centerX = min(max(desiredCenterX, minCenterX), maxCenterX)
        let centerY = interpolate(orbCenter.y, base.midY, heightReveal)

        let rect = CGRect(x: centerX - width / 2, y: centerY - height / 2, width: width, height: height)
        let radius = min(min(width, height) / 2, interpolate(orbGlass / 2, 23, heightReveal))
        let glassOpacity = fade(capsuleProgress, from: 0.02, through: 0.22)
        // Decouple text field & send button so the input box visibly opens/closes in harmony with the orb.
        let textReveal = fade(capsuleProgress, from: 0.44, through: 0.90)
        let buttonReveal = fade(capsuleProgress, from: 0.62, through: 0.98)
        let sheenOpacity = sin(.pi * capsuleProgress) * 0.26
        return WorkspaceGlass(rect: rect, radius: radius,
                              opacity: glassOpacity,
                              contentOpacity: textReveal,
                              textReveal: textReveal,
                              buttonReveal: buttonReveal,
                              sheenProgress: capsuleProgress,
                              sheenOpacity: sheenOpacity)
    }

    private func fade(_ progress: CGFloat, from start: CGFloat, through end: CGFloat) -> CGFloat {
        let fraction = min(1, max(0, (progress - start) / (end - start)))
        return fraction * fraction * (3 - 2 * fraction)
    }

    // MARK: - Orb and composer

    private func workspaceSurface(_ payload: PiriWorkspacePayload?, frame: PiriWorkspaceMotion.Frame,
                                  geometry: WorkspaceGlass, contentWidth: CGFloat, connected: Bool,
                                  materialization: CGFloat, layout: PiriOrbPlacement.Layout) -> some View {
        let isComposer = payload?.identity == .composer
        let isTranscript = payload?.identity == .transcript
        let style = presentation.backdropStyle
        let acceptsInput = frame.acceptsInput && geometry.contentOpacity > 0.14
        let standaloneReveal: CGFloat = (connected || reduceMotion) ? 1 : min(geometry.opacity, materialization)
        let transform = PiriWorkspaceTransform(rect: geometry.rect, orb: layout.orbCenter,
                                               progress: standaloneReveal, identity: payload?.identity)
        let painted = transform.paintedRect
        let radius = connected ? geometry.radius : transform.cornerRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let bounds = payload.map {
            PanelHitRegions.WorkspacePaint(identity: $0.identity, rect: painted, layout: layout,
                                           interactive: acceptsInput && geometry.opacity > 0.04)
        }
        let sheenStrength: CGFloat = isComposer ? 0.22 : (frame.isCurrent ? 0.18 : 0.08)
        let directSheen: CGFloat = (!connected && !reduceMotion) ? sin(.pi * standaloneReveal) * sheenStrength : 0
        let sheenOpacity = max(geometry.sheenOpacity, directSheen)
        let sheenProgress = connected ? geometry.sheenProgress : standaloneReveal
        let effectiveTextReveal = connected ? geometry.textReveal : fade(standaloneReveal, from: 0.22, through: 0.88)
        let effectiveButtonReveal = connected ? geometry.buttonReveal : fade(standaloneReveal, from: 0.42, through: 0.96)
        let transcriptClipHeight = max(1, painted.height - PiriWorkspaceMotion.conversationVerticalPadding + 3)
        // Flatten and dissolve inner text/cards smoothly ahead of the morphed glass shell so
        // ScrollViews and rich component cards roll up as one unified sheet without piecemeal artifacts.
        let innerContentOpacity: CGFloat = (connected || reduceMotion) ? 1 : fade(standaloneReveal, from: 0.26, through: 0.92)
        let shellOpacity: CGFloat = (connected || reduceMotion) ? geometry.opacity
            : fade(standaloneReveal, from: 0.0, through: 0.18)
        let shellAlignment: Alignment = connected ? .topLeading : (layout.opensAbove ? .bottom : .top)

        // Drive the adaptive glass frame with transform.paintedRect so WindowServer's native
        // Clear/Frosted backdrop layers physically roll up 100% into the orb silhouette.
        return ZStack(alignment: shellAlignment) {
            if case .composer(let draft) = payload {
                measured(
                    typeToPiriField(draft, live: canFocusComposer,
                                    textReveal: reduceMotion ? 1 : effectiveTextReveal,
                                    buttonReveal: reduceMotion ? 1 : effectiveButtonReveal),
                    for: .composer, width: cardWidth
                )
                .transition(connected || reduceMotion ? .identity : .asymmetric(
                    insertion: .opacity.combined(with: .offset(x: -6)),
                    removal: .opacity.combined(with: .offset(x: -10))
                ))
            } else if let payload {
                measured(workspaceConversation(payload, width: contentWidth), for: payload.identity, width: contentWidth)
                    .frame(height: isTranscript ? transcriptClipHeight : nil, alignment: .topLeading)
                    .clipped()
                    .offset(y: reduceMotion ? 0 : transform.contentLift)
                    .opacity(innerContentOpacity)
                    .piriLegibilityShadow(opacity: style.textShadowOpacity * innerContentOpacity, radius: 2.0, y: 0.6)
                    .transition(!isTranscript || reduceMotion ? .identity : .asymmetric(
                        insertion: .opacity.combined(with: .offset(x: 12)),
                        removal: .opacity.combined(with: .offset(y: -4))
                    ))
            }
        }
        .opacity(shellOpacity)
        .environment(\.colorScheme, style.colorScheme)
        .frame(width: painted.width, height: painted.height, alignment: shellAlignment)
        .background {
            PiriAdaptiveGlassSurface(
                style: style,
                cornerRadius: radius,
                interactive: isComposer,
                shellOpacity: shellOpacity,
                clearBorderOpacity: 0,
                hitTestFloor: false,
                sheenOpacity: sheenOpacity,
                sheenProgress: sheenProgress
            )
        }
        .clipShape(shape)
        .animation(connected ? nil : CuetMotion.out(duration: reduceMotion ? 0.14 : 0.36), value: isComposer)
        .offset(x: painted.minX, y: painted.minY)
        .onChange(of: bounds, initial: true) { _, bounds in
            hitRegions.workspacePaint = bounds
            workspaceDidPaint()
        }
        .allowsHitTesting(acceptsInput)
        .accessibilityHidden(!acceptsInput && !(isComposer && canFocusComposer))
    }

    private func expandableReplyID(for payload: PiriWorkspacePayload?) -> UUID? {
        guard openReplyInWorkspace != nil, case .reply(let reply) = payload,
              !reply.isUpdatingFollowUp, let snapshot = controller.floatingReply, snapshot.isComplete else { return nil }
        return snapshot.id
    }

    private func measured<Content: View>(_ content: Content, for identity: PiriWorkspacePayload.Identity,
                                        width: CGFloat) -> some View {
        content
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: WorkspaceMeasurement.self) { proxy in
                WorkspaceMeasurement(identity: identity, height: proxy.size.height)
            } action: { measurement in
                reportWorkspaceHeight(measurement.height, measurement.identity)
            }
    }

    @ViewBuilder
    private func workspaceConversation(_ payload: PiriWorkspacePayload, width: CGFloat) -> some View {
        if let preview = controller.voiceWriteback {
            voiceWritebackCard(preview)
        } else {
            let expansionID = presentation.workspace.acceptsInput ? expandableReplyID(for: payload) : nil
            PiriConversationView(
                controller: controller,
                payload: payload,
                width: width,
                heightLimit: workspaceHeightLimit,
                openSettings: openSettings,
                openInWorkspace: expansionID.map { id in
                    { openReplyInWorkspace?(payload.identity, id) }
                }
            )
        }
    }

    private func voiceWritebackCard(_ preview: PiriVoiceWriteback.Preview) -> some View {
        PiriVoiceWritebackCard(
            preview: preview,
            isDark: presentation.backdropStyle.isDark,
            heightLimit: workspaceHeightLimit,
            onFinish: controller.finishVoiceWriteback,
            onChooseTarget: controller.chooseVoiceWritebackTarget,
            onInsert: controller.insertVoiceWriteback,
            onUndo: controller.undoVoiceWriteback,
            onCopyFeedback: controller.playReplyCopyFeedback,
            onClose: { controller.dismiss(audible: true) }
        )
    }

    private var orbStatusCaption: String? {
        guard controller.phase.isVisible,
              presentation.frame.progress >= 0.85,
              !isTyping,
              presentation.workspace.payload == nil else { return nil }
        if controller.hasRunningOperation, let active = controller.activities.last(where: { $0.state == .running }) {
            return active.title
        }
        if awaitingReply { return "正在思考" }
        return nil
    }

    private func orbButton(materialization: CGFloat, backing: CGFloat, flightSquish: CGSize, settledVoiceOrb: Bool) -> some View {
        let composerVisible = controller.phase == .typing
        let isDark = presentation.backdropStyle.isDark
        let palette = CuetPalette.resolve(isDark: isDark)
        let statusCaption = settledVoiceOrb ? orbStatusCaption : nil

        return ZStack(alignment: .topLeading) {
            orbArtwork(materialization: materialization, backing: backing, flightSquish: flightSquish)
                .overlay {
                    // The orb can move away from the pointer after mouse-down. One
                    // gesture keeps the press across the entire visual handoff.
                    Color.clear
                        .contentShape(Circle())
                        .gesture(orbGesture)
                        .accessibilityHidden(true)
                }
                .overlay(alignment: .bottom) {
                    if let statusCaption {
                        CuetOrbStatusCapsule(text: statusCaption, isDark: isDark)
                            .offset(y: 12)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -4)))
                    }
                }
                .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.24), value: statusCaption)
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(composerVisible ? "切换到语音" : "向 Cuet 键入")
                .accessibilityAction {
                    if composerVisible { controller.returnToOrbVoice() }
                    else { controller.switchToTyping() }
                }
                .accessibilityActions {
                    if composerVisible {
                        Button(draftVoiceLabel) { controller.toggleDraftVoice() }
                    }
                }
                .help(composerVisible ? "轻点切换语音，长按听写" : "轻点键入，拖动光球可移动位置")
                .onDrop(of: PiriDroppedAttachments.types, isTargeted: $dropTargeted) { providers in
                    controller.importDrop(providers)
                }

            if controller.screenShare.callActive {
                Button { controller.toggleScreenContext() } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(palette.clayDeep, in: Circle())
                        .overlay(Circle().strokeBorder(palette.raised, lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.16), radius: 4, y: 1.5)
                }
                .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
                .accessibilityLabel("停止共享屏幕")
                .help("停止共享屏幕")
                .offset(x: max(0, orbSize - 21), y: 1)
            }

            if hoveringOrb && settledVoiceOrb && !isTyping && controller.phase.isVisible && presentation.frame.progress >= 0.92 {
                Button {
                    controller.dismiss(audible: true)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 20, height: 20)
                        .background(palette.raised, in: Circle())
                        .overlay(Circle().strokeBorder(palette.controlBorder, lineWidth: 0.75))
                        .shadow(color: .black.opacity(isDark ? 0.28 : 0.10), radius: 5, y: 2)
                }
                .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
                .offset(x: 0, y: 0)
                .accessibilityLabel("收起 Cuet")
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.84)))
            }
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let location):
                if !hoveringOrb {
                    withAnimation(reduceMotion ? nil : CuetMotion.out(duration: 0.22)) { hoveringOrb = true }
                    controller.playInterfaceCue(.orbHover, scale: 0.85)
                }
                let nx = min(1, max(-1, (location.x / max(1, orbSize) - 0.5) * 2))
                let ny = min(1, max(-1, (location.y / max(1, orbSize) - 0.5) * 2))
                orbPointerTilt = CGPoint(x: nx, y: ny)
            case .ended:
                withAnimation(reduceMotion ? nil : CuetMotion.out(duration: 0.24)) { hoveringOrb = false }
                orbPointerTilt = .zero
            }
        }
        .onChange(of: orbPressed) { _, pressed in
            guard !pressed else { return }
            DispatchQueue.main.async {
                // A GestureState reset also occurs before some normal mouse-up callbacks.
                // Defer cancellation so the gesture can deliver that mouse-up first.
                if !orbPressed { finishOrbPress(activateTap: false) }
            }
        }
        .onChange(of: composerVisible) { _, visible in
            if !visible { finishOrbPress(activateTap: false) }
        }
        .contextMenu {
            if let point = controller.pointAtScreen { Button("指向屏幕", action: point) }
            Button(controller.screenShare.callActive ? "停止共享" : "共享屏幕") { controller.toggleScreenContext() }
            Button("键盘输入") { controller.switchToTyping() }
                .disabled(composerVisible)
            Button("收起") { controller.dismiss(audible: true) }
        }
    }

    private func orbArtwork(materialization: CGFloat, backing: CGFloat, flightSquish: CGSize) -> some View {
        let isDark = presentation.backdropStyle.isDark
        let pressSquish = (!reduceMotion && orbPressed)
            ? CGSize(width: flightSquish.width + 0.11, height: flightSquish.height - 0.09)
            : flightSquish
        let interactiveScale: CGFloat = reduceMotion ? 1.0 : (orbPressed ? 0.945 : (hoveringOrb && !isTyping ? 1.03 : 1.0))

        return SiriOrb(
            mood: orbMood,
            softGlow: settings.orbGlowEnabled && backing > 0.15,
            levels: controller.levels,
            size: orbSize,
            summonSerial: controller.summonCount,
            ripple: controller.orbRipple,
            pointerTilt: orbPointerTilt,
            dragSquish: pressSquish,
            paused: presentation.frame.progress == 0,
            hasGlassBacking: true,
            isDarkBackdrop: isDark,
            materialization: Float(materialization),
            motionRate: Float(settings.orbResponsiveness)
        )
        .scaleEffect(interactiveScale)
        .animation(reduceMotion ? nil : (orbPressed ? CuetMotion.press : CuetMotion.out(duration: 0.28)), value: orbPressed)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.26), value: hoveringOrb)
        .frame(width: orbSize, height: orbSize)
    }

    private var orbGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("piriPanel"))
            .updating($orbPressed) { _, pressed, _ in pressed = true }
            .onChanged { value in
                let pointer = NSEvent.mouseLocation
                if orbPress == .idle {
                    orbPress = .pending
                    // SwiftUI's coordinates move with the window. Keep the gesture in AppKit screen space.
                    orbPressOrigin = CGPoint(x: pointer.x - value.translation.width, y: pointer.y + value.translation.height)
                    pressBeganInComposer = controller.phase == .typing
                    if pressBeganInComposer { beginOrbHoldTimer() }
                }
                if orbPress == .pending && movedBeyondOrb(to: pointer) {
                    orbHoldTask?.cancel()
                    orbPress = pressBeganInComposer ? .cancelled : .moving
                    if orbPress == .moving {
                        controller.playInterfaceCue(.orbTouch, scale: 0.56)
                    }
                }
                if orbPress == .moving { moveOrb(.moved(from: orbPressOrigin, to: pointer)) }
            }
            .onEnded { _ in
                let pointer = NSEvent.mouseLocation
                if orbPress == .moving { moveOrb(.moved(from: orbPressOrigin, to: pointer)) }
                finishOrbPress(activateTap: !movedBeyondOrb(to: pointer))
            }
    }

    private func beginOrbHoldTimer() {
        orbHoldTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
            guard controller.phase == .typing, orbPress == .pending else { return }
            orbPress = .holding
            controller.beginHeldDraftVoice()
        }
    }

    private func movedBeyondOrb(to pointer: CGPoint) -> Bool {
        hypot(pointer.x - orbPressOrigin.x, pointer.y - orbPressOrigin.y) > (pressBeganInComposer ? 12 : 6)
    }

    private func finishOrbPress(activateTap: Bool) {
        guard orbPress != .idle else { return }
        let previous = orbPress
        orbHoldTask?.cancel()
        orbHoldTask = nil
        orbPress = .idle
        if previous == .holding { controller.releaseHeldDraftVoice() }
        if previous == .moving {
            moveOrb(.ended)
            controller.playInterfaceCue(.orbSpring, scale: 0.72)
        }
        if previous == .pending, activateTap, controller.phase.isVisible {
            if let preview = controller.voiceWriteback {
                if preview.stage == .recording { controller.finishVoiceWriteback() }
            } else if controller.minimized { controller.minimize(false) }
            else if pressBeganInComposer { controller.returnToOrbVoice() }
            else { controller.switchToTyping() }
        }
    }

    // MARK: - Claude Duet "Ask Cuet" Paper Capsule (`.ph-box`)

    private func typeToPiriField(_ draft: PiriWorkspacePayload.Draft, live: Bool,
                                 textReveal: CGFloat, buttonReveal: CGFloat) -> some View {
        let canSubmit = live && controller.canSubmitTyped
        let placeholder = draft.isListening ? (draft.isVoiceReady ? "说话…" : "准备麦克风…") : "向 Cuet 发消息…"
        let text = Binding(get: { live && controller.phase == .typing ? controller.typed : draft.text },
                           set: { if live && controller.phase == .typing { controller.updateTypedDraft($0) } })
        let isDarkBackdrop = presentation.backdropStyle.isDark
        let palette = CuetPalette.resolve(isDark: isDarkBackdrop)
        let now = CACurrentMediaTime()
        let dictation = draftReveal.presenting(draftInput, at: now)
        let showsDictation = live && !dictation.input.text.isEmpty && (draftInput.animates || dictation.hasActiveMarks(at: now))
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField(
                    "",
                    text: text,
                    prompt: Text(placeholder).foregroundStyle(palette.placeholder)
                )
                    .textFieldStyle(.plain)
                    .font(CuetFont.sans(14.5))
                    .foregroundStyle(palette.ink)
                    .tint(palette.clay)
                    .focused($typingFocused)
                    .onSubmit { if canSubmit, controller.phase == .typing { controller.submitTyped() } }
                    .onExitCommand { controller.dismiss(audible: true) }
                    .opacity(showsDictation ? 0.01 : 1)
                    .overlay(alignment: .leading) {
                        if showsDictation {
                            // Keep the native editor mounted and focused during the visual reveal.
                            PiriSpeechRevealText(reveal: dictation)
                                .font(CuetFont.sans(14.5))
                                .foregroundStyle(palette.ink)
                                .lineLimit(1)
                                .truncationMode(.head)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .opacity(textReveal)
                    .offset(x: -8 * (1 - textReveal))

                Button { controller.toggleDraftVoice() } label: {
                    Image(systemName: draft.isListening ? "stop.fill" : "mic")
                        .font(.system(size: draft.isListening ? 11 : 15, weight: .medium))
                        .foregroundStyle(draft.isListening ? palette.primaryPillInk : palette.ink)
                        .frame(width: 28, height: 28)
                        .background(draft.isListening ? palette.primaryPillFill : Color.clear, in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.96))
                .disabled(!live || !controller.microphoneAvailable || controller.finalizingDraft)
                .accessibilityLabel(draftVoiceLabel).help(draftVoiceLabel)
                .opacity(buttonReveal)

                Button {
                    if controller.phase == .typing { controller.submitTyped() }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(canSubmit ? palette.primaryPillInk : palette.inkMuted)
                        .frame(width: 28, height: 28)
                        .background(
                            canSubmit ? palette.primaryPillFill : palette.subtleFill,
                            in: Circle()
                        )
                        .contentShape(Circle())
                        .scaleEffect(canSubmit ? 1.0 : 0.92)
                }
                .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
                .disabled(!canSubmit)
                .opacity(buttonReveal)
                .scaleEffect(0.76 + 0.24 * buttonReveal)
                .offset(x: -10 * (1 - buttonReveal))
                .accessibilityLabel("发送")
            }
            .padding(.leading, composerOrbInset + composerOrbSize + 8)
            .padding(.trailing, 10)
            .frame(height: composerRowHeight)
            .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.28), value: canSubmit)

            if draft.attachment != nil || draft.notice != nil {
                Rectangle().fill(palette.divider)
                    .frame(height: 0.5)
                    .padding(.horizontal, 14)
                    .opacity(textReveal)
            }
            if let notice = draft.notice {
                Text(notice)
                    .font(CuetFont.sans(11.5))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .opacity(textReveal)
            }
            if live, controller.canUsePresets {
                HStack(spacing: 3) {
                    ForEach(Array(["修正", "缩短", "友好", "专业", "翻译"].enumerated()), id: \.offset) { index, title in
                        Button { controller.previewPreset(index) } label: {
                            Text(title).font(CuetFont.sans(11.5, weight: .medium)).frame(maxWidth: .infinity).frame(height: 24)
                        }.buttonStyle(CuetPillButtonStyle(primary: false, isDark: isDarkBackdrop))
                            .help(title + "  ⌘" + String(index + 1))
                    }
                }.padding(.horizontal, 9).padding(.bottom, 6)
                    .transition(.piriCardReveal(reduceMotion: reduceMotion))
            }
            if let attachment = draft.attachment {
                HStack(spacing: 2) {
                    PiriGestureAttachmentBar(controller: controller, settings: settings, attachment: attachment)
                    if case .quote = attachment, live {
                        PiriVoiceRewriteIconButton(action: controller.beginVoiceWritebackFromQuote)
                            .padding(.trailing, 8)
                    }
                }
                .opacity(textReveal)
                .transition(.piriCardReveal(reduceMotion: reduceMotion))
            }
        }
    }
}

/// Icon-only tactile mic trigger placed cleanly inside the quote attachment bar.
private struct PiriVoiceRewriteIconButton: View {
    let action: () -> Void

    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovered = false

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        Button(action: action) {
            Image(systemName: "mic.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hovered ? palette.ink : palette.inkMuted)
                .frame(width: 24, height: 24)
                .background(hovered ? palette.selected : palette.subtleFill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
        .onHover { over in
            withAnimation(reduceMotion ? nil : CuetMotion.hover) { hovered = over }
        }
        .help("语音改写")
        .accessibilityLabel("语音改写")
    }
}

/// Minimal Claude Duet paper voice rewrite / dictation card.
private struct PiriVoiceWritebackCard: View {
    let preview: PiriVoiceWriteback.Preview
    let isDark: Bool
    let heightLimit: CGFloat
    let onFinish: () -> Void
    let onChooseTarget: () -> Void
    let onInsert: () -> Void
    let onUndo: () -> Void
    let onCopyFeedback: (Bool) -> Void
    let onClose: () -> Void

    @CuetReducedMotion private var reduceMotion
    @ViewState private var hoveredButton: String? = nil
    @ViewState private var reveal = PiriSpeechReveal()

    private var text: String { preview.text }

    private var revealInput: PiriSpeechReveal.Input {
        .init(text: text, confirmedPrefix: "", animates: preview.stage == .recording && !reduceMotion)
    }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: isDark)
        let currentReveal = reveal.presenting(revealInput, at: CACurrentMediaTime())
        VStack(alignment: .leading, spacing: 9) {
            headerRow

            if !text.isEmpty {
                CuetReplyScroll(turn: preview.app) {
                    Group {
                        if !reduceMotion && (preview.stage == .recording || currentReveal.hasActiveMarks(at: CACurrentMediaTime())) {
                            PiriSpeechRevealText(reveal: currentReveal)
                        } else {
                            Text(verbatim: text)
                        }
                    }
                    .font(CuetFont.sans(14, weight: .regular))
                    .lineSpacing(3.8)
                    .foregroundStyle(palette.ink)
                    .plaudeSelectableText()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .piriScrollEdges()
                .frame(maxHeight: min(176, max(40, heightLimit - 110)))
                .fixedSize(horizontal: false, vertical: true)
            }

            if let notice = preview.notice {
                Text(notice)
                    .font(CuetFont.sans(11.5))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(2)
            }

            if preview.stage == .review, !text.isEmpty {
                reviewFooter
            } else if preview.stage == .inserted, preview.canUndo {
                Button(action: onUndo) {
                    Label("撤销写入", systemImage: "arrow.uturn.backward")
                        .font(CuetFont.sans(11.5, weight: .medium)).padding(.horizontal, 10).frame(height: 26)
                }
                .buttonStyle(CuetPillButtonStyle(primary: false, isDark: isDark))
                .help("只恢复刚才写入的原输入框")
            }
        }
        .padding(.horizontal, PiriWorkspaceMotion.conversationHorizontalPadding)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: revealInput, initial: true) { _, input in
            reveal.update(input, at: CACurrentMediaTime())
        }
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.30), value: preview.stage)
    }

    private var headerRow: some View {
        let palette = CuetPalette.resolve(isDark: isDark)

        return HStack(spacing: 7) {
            switch preview.stage {
            case .recording:
                Image(systemName: "waveform")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.clay)
                    .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
                Text(preview.hasSource ? "说出改写要求…" : "正在听…")
                    .font(CuetFont.sans(13, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
            case .processing, .inserting, .undoing:
                CuetSpinner(size: 12, lineWidth: 1.5, tint: palette.inkMuted)
                Text(preview.stage == .processing ? "整理中…" : preview.stage == .undoing ? "正在撤销…" : "写入中…")
                    .font(CuetFont.sans(13, weight: .medium))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            case .review:
                Text(preview.hasSource ? "改写结果" : "听写结果")
                    .font(CuetFont.sans(12.5, weight: .semibold))
                    .foregroundStyle(palette.inkSecondary)
                    .lineLimit(1)
            case .inserted, .undone:
                Image(systemName: preview.stage == .undone ? "arrow.uturn.backward.circle" : "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.positive)
                Text(preview.stage == .undone ? "已撤销写入" : preview.app.isEmpty ? "已写入" : "已写入 \(preview.app)")
                    .font(CuetFont.sans(13, weight: .semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
            }

            if !preview.app.isEmpty, preview.stage != .inserted, preview.stage != .undone {
                Text(preview.app)
                    .font(CuetFont.sans(10.5, weight: .medium))
                    .foregroundStyle(palette.inkMuted)
                    .padding(.horizontal, 7)
                    .frame(height: 19)
                    .background(palette.selected, in: Capsule(style: .continuous))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if preview.stage == .recording {
                Button(action: onFinish) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(palette.primaryPillInk)
                        .frame(width: 24, height: 24)
                        .background(palette.primaryPillFill, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
                .help("完成")
                .accessibilityLabel("完成")
            }

            if preview.stage != .inserted {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(hoveredButton == "close" ? palette.ink : palette.inkMuted)
                        .frame(width: 24, height: 24)
                        .background(hoveredButton == "close" ? palette.selected : .clear, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
                .onHover { over in
                    withAnimation(reduceMotion ? nil : CuetMotion.hover) {
                        hoveredButton = over ? "close" : (hoveredButton == "close" ? nil : hoveredButton)
                    }
                }
                .help("关闭")
                .accessibilityLabel("关闭")
            }
        }
        .frame(minHeight: 24)
    }

    private var reviewFooter: some View {
        HStack(spacing: 6) {
            PiriReplyCopyButton(text: text, label: "拷贝", showsTitle: true, onCopy: onCopyFeedback)

            Spacer(minLength: 4)

            if preview.canChooseTarget && !preview.canInsert {
                Button(action: onChooseTarget) {
                    HStack(spacing: 4) {
                        Image(systemName: "scope")
                            .font(.system(size: 10, weight: .semibold))
                        Text("绑定位置")
                            .font(CuetFont.sans(11.5, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                }
                .buttonStyle(CuetPillButtonStyle(primary: false, isDark: isDark))
                .help("绑定当前光标所在输入框")
            }

            if preview.canInsert {
                Button(action: onInsert) {
                    Text(preview.replacesSelection ? "替换" : "插入")
                        .font(CuetFont.sans(11.5, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                }
                .buttonStyle(CuetPillButtonStyle(primary: true, isDark: isDark))
            }
        }
        .padding(.top, 2)
    }
}


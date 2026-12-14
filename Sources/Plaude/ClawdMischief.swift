import SwiftUI
import AppKit
import PiKit
import OSLog

enum CodeClawdScene: String, CaseIterable {
    case patrol, project, model, effort, prompt
}

/// Only participating components observe animation frames. The editor's text,
/// model choice and permission values are never modified by a scene.
@MainActor final class ClawdComponentState: ObservableObject {
    @Published var motion = ClawdComponentMotion(action: .carry, progress: 0)
    var wipeWidth: CGFloat = 0
}
@MainActor final class ClawdPlayState {
    private(set) var sessionID: UUID?
    private(set) var progress: CGFloat = 0
    private(set) var action = ClawdComponentAction.carry
    private(set) var primaryID: String?
    private(set) var partnerID: String?
    private var travel = CGSize.zero
    private var wipeWidth: CGFloat = 0
    private var components: [String: ClawdComponentState] = [:]
    func component(for id: String) -> ClawdComponentState {
        if let existing = components[id] { return existing }
        let component = ClawdComponentState(); components[id] = component
        return component
    }
    /// A new scene invalidates every previous writer and restores all touched
    /// components before acquiring targets. Delayed frames cannot reapply it.
    @discardableResult func begin(primary: String, partner: String? = nil, action: ClawdComponentAction, travel: CGSize = .zero, wipeWidth: CGFloat = 0) -> UUID {
        reset()
        let id = UUID(); sessionID = id
        primaryID = primary; partnerID = partner == primary ? nil : partner
        self.action = action; self.travel = travel; self.wipeWidth = max(0, wipeWidth)
        update(0, session: id)
        return id
    }
    func renew(session: UUID) -> UUID? {
        guard sessionID == session else { return nil }
        let id = UUID(); sessionID = id; return id
    }
    @discardableResult func update(_ value: CGFloat, session: UUID) -> Bool {
        guard sessionID == session, value.isFinite else { return false }
        progress = min(1, max(0, value))
        for id in [primaryID, partnerID].compactMap({ $0 }) {
            let state = component(for: id)
            state.wipeWidth = wipeWidth
            state.motion = ClawdComponentMotion(action: action, progress: progress, travel: travel, partner: id == partnerID)
        }
        return true
    }
    func participates(_ id: String) -> Bool { primaryID == id || partnerID == id }
    func reset() {
        sessionID = nil; progress = 0
        for state in components.values {
            state.wipeWidth = 0
            state.motion = ClawdComponentMotion(action: .carry, progress: 0)
        }
        primaryID = nil; partnerID = nil; travel = .zero; wipeWidth = 0
    }
}
struct ClawdPlayTarget {
    let id: String
    let scene: CodeClawdScene
    let anchor: Anchor<CGRect>
    let contentWidth: CGFloat?
}
struct ClawdPlayTargetKey: PreferenceKey {
    static let defaultValue: [String: ClawdPlayTarget] = [:]
    static func reduce(value: inout [String: ClawdPlayTarget], nextValue: () -> [String: ClawdPlayTarget]) { value.merge(nextValue(), uniquingKeysWith: { _, next in next }) }
}
extension View {
    func codeClawdTarget(_ id: String, scene: CodeClawdScene, contentWidth: CGFloat? = nil) -> some View { modifier(CodeClawdSurface(id: id, scene: scene, contentWidth: contentWidth)) }
}
private struct CodeClawdSurface: ViewModifier {
    @EnvironmentObject var store: AppStore
    let id: String
    let scene: CodeClawdScene
    let contentWidth: CGFloat?
    func body(content: Content) -> some View {
        content.modifier(CodeClawdComponentInteraction(state: store.clawdPlay.component(for: id)))
        .background {
            // Measure the stationary layout slot, not the animated component.
            // Compression must not look like a window resize and cancel itself.
            Color.clear.anchorPreference(key: ClawdPlayTargetKey.self, value: .bounds) {
                store.clawdAllowed ? [id: ClawdPlayTarget(id: id, scene: scene, anchor: $0, contentWidth: contentWidth)] : [:]
            }
        }
        .onHover { inside in
            if inside { store.clawdHoveredTargets.insert(id); if store.clawdTrickID == id || store.clawdPlay.partnerID == id { store.catchClawd() } }
            else { store.clawdHoveredTargets.remove(id) }
        }
        .onDisappear {
            store.clawdHoveredTargets.remove(id)
            if store.clawdPlay.participates(id) { store.cancelClawdMischief() }
        }
    }
}
private struct CodeClawdComponentInteraction: ViewModifier {
    @ObservedObject var state: ClawdComponentState
    func body(content: Content) -> some View {
        let motion = state.motion
        content
            .mask {
                GeometryReader { geometry in
                    Rectangle().frame(width: max(0, geometry.size.width - state.wipeWidth * (1 - motion.visible)))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .scaleEffect(x: motion.scale.width, y: motion.scale.height, anchor: .bottom)
            .rotationEffect(.degrees(motion.rotation), anchor: .bottomLeading)
            .offset(motion.offset)
    }
}

/// One actor owns both the perched and roaming states. Every trip leaves from,
/// interacts with, and returns to the Code input's actual geometry.
struct ClawdMischiefLayer: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var preferences: InterfacePreferences
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Environment(\.plaudeSidebarWidth) private var sidebarWidth
    let targets: [String: ClawdPlayTarget]
    @ViewState private var position = CGPoint.zero
    @ViewState private var role: ClawdRole = .walking
    @ViewState private var facesLeft = false
    @ViewState private var readyRole: ClawdRole?
    @ViewState private var mounted = false
    @ViewState private var idleSince = Date()
    @ViewState private var recent: [CodeClawdScene] = []
    @ViewState private var trip: Task<Void, Never>?
    @ViewState private var token = UUID()
    @ViewState private var interactionOrigin = CGPoint.zero
    @ViewState private var actorTravel = CGSize.zero
    @ViewState private var retreating = false
    private struct Schedule: Equatable { let allowed: Bool; let rim: CGRect; let size: CGSize }
    private var eligible: Bool {
        preferences.desktopClawdEnabled && store.clawdAllowed && store.conversationVoice == nil && !preferences.desktopClawdDetached && !store.clawdHandDragging && !store.clawdInteractionHeld && !reduceMotion && scenePhase == .active && store.isConnected && !store.busy && !store.companionHasActiveWork && !store.isDictating && store.draft.isEmpty && store.permissions.isEmpty && !store.showModelPicker && !store.showEffortPicker && !store.showApprovalPicker && !store.sidebarPreview && store.nativeMenuDepth == 0 && !store.showInspector && !store.showCodeChanges && !store.showCodeTerminal && !store.showCodeSubagents && store.previewFile == nil
    }
    var body: some View {
        GeometryReader { geometry in
            if let input = targets["code.input"] {
                let rim = geometry[input.anchor]
                let workbench = CodeCompanionRoute(rim: rim, bounds: CGRect(x: store.sidebarVisible ? sidebarWidth + 1 : 0, y: 0, width: geometry.size.width - (store.sidebarVisible ? sidebarWidth + 1 : 0), height: geometry.size.height))
                let dock = workbench.dock
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    let pose = store.clawdVisiting ? role : CodeCompanionPose.role(store: store, idleSince: idleSince, at: timeline.date, active: scenePhase == .active)
                    Group {
                        if preferences.desktopClawdEnabled {
                            ClawdDockAnchor(role: pose, mischievous: store.clawdVisiting, mirrored: store.clawdVisiting && facesLeft, onReady: {
                                if role == pose && store.clawdVisiting { readyRole = pose }
                            }).frame(width: 96, height: 76)
                        }
                    }
                        .opacity(mounted ? 1 : 0)
                        .offset(y: mounted || reduceMotion ? 0 : 15)
                        .position(store.clawdVisiting ? position : dock)
                }.animation(reduceMotion ? nil : AppMotion.panel, value: dock)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .onAppear { withAnimation(reduceMotion ? nil : .smooth(duration: 0.32)) { mounted = true } }
                    .onChange(of: rim) { _, _ in reset() }
                    .onChange(of: workbench.bounds) { _, _ in reset() }
                    .onChange(of: eligible) { _, allowed in
                        // A drag, task, overlay or page change gives up the actor
                        // immediately. It must never run a second return trip.
                        if !allowed { reset() }
                    }
                    .onChange(of: store.clawdCaught) { _, caught in
                        if caught { if eligible { returnHome(workbench: workbench) } else { reset() } }
                    }
                    .onChange(of: store.clawdVisiting) { _, visiting in
                        if !visiting { trip?.cancel(); trip = nil; retreating = false; idleSince = .now }
                    }
                    .onChange(of: store.draft) { _, _ in idleSince = .now }
                    .onChange(of: store.isRunning) { _, _ in idleSince = .now }
                    .background(ClawdAttentionMonitor(active: store.clawdVisiting, position: position) { interrupted in
                        if interrupted { reset() } else { store.catchClawd() }
                    }.allowsHitTesting(false))
                    .task(id: Schedule(allowed: eligible, rim: rim, size: geometry.size)) {
                        Logger(subsystem: "local.plaude", category: "CodeCompanion").debug("Ready=\(eligible, privacy: .public) connected=\(store.isConnected, privacy: .public) busy=\(store.busy, privacy: .public) active=\(scenePhase == .active, privacy: .public) reduced=\(reduceMotion, privacy: .public) menu=\(store.nativeMenuDepth, privacy: .public)")
                        guard eligible else { return }
                        var first = true
                        while !Task.isCancelled {
                            do { try await pause(first ? UInt64.random(in: 12_000...18_000) : UInt64.random(in: 48_000...80_000)) } catch { return }
                            first = false
                            if eligible && !store.clawdVisiting { start(in: geometry, workbench: workbench) }
                        }
                    }
                    .onDisappear { reset() }
            }
        }.allowsHitTesting(false)
    }
    private func start(in geometry: GeometryProxy, workbench: CodeCompanionRoute) {
        guard eligible, !store.clawdVisiting else { return }
        let candidates = targets.values.filter { target in
            let rect = geometry[target.anchor]
            return !store.clawdHoveredTargets.contains(target.id) && rect.width >= 24 && rect.minY > 30 && rect.maxY < geometry.size.height && (target.scene == .patrol || abs(rect.minY - workbench.rim.minY) < 100)
        }
        let fresh = candidates.filter { !recent.contains($0.scene) }
        guard let target = (fresh.isEmpty ? candidates : fresh).randomElement() else { return }
        Logger(subsystem: "local.plaude", category: "CodeCompanion").info("Scene \(target.scene.rawValue, privacy: .public)")
        recent = Array((recent + [target.scene]).suffix(2))
        var rect = geometry[target.anchor]
        if let width = target.contentWidth { rect.size.width = min(rect.width, width) }
        var action: ClawdComponentAction
        switch target.scene {
        case .patrol: action = .compress
        case .prompt: action = .wipe
        case .project: action = [.carry, .peel, .nudge].randomElement()!
        case .model: action = [.carry, .swap, .nudge].randomElement()!
        case .effort: action = [.squeeze, .swap].randomElement()!
        }
        let partnerID = target.scene == .model ? "code.effort" : "code.model"
        let partner = action == .swap && !store.clawdHoveredTargets.contains(partnerID) ? targets[partnerID] : nil
        if action == .swap && partner == nil { action = .squeeze }
        var movement = CGSize(width: -42, height: -20)
        if let partner {
            let other = geometry[partner.anchor]
            movement = CGSize(width: other.midX - rect.midX, height: other.midY - rect.midY)
        }
        let destination = action == .wipe
            ? CGPoint(x: rect.minX + 14, y: rect.minY - 21)
            : workbench.destination(target: rect, patrol: target.scene == .patrol)
        let identity = store.clawdPlay.begin(primary: target.id, partner: partner?.id, action: action, travel: movement, wipeWidth: rect.width)
        token = identity; retreating = false
        interactionOrigin = destination
        switch action {
        case .carry, .swap: actorTravel = movement
        case .wipe: actorTravel = CGSize(width: rect.width - 28, height: 0)
        case .nudge: actorTravel = CGSize(width: 24, height: 0)
        case .peel: actorTravel = CGSize(width: -18, height: -12)
        case .squeeze, .compress: actorTravel = CGSize(width: 0, height: 8)
        }
        position = workbench.dock; role = .walking; readyRole = nil
        store.clawdVisiting = true; store.clawdCaught = false; store.clawdTrickID = nil
        trip = Task { @MainActor in
            do {
                // Lean out of the same perch, walk a real edge, then do one job.
                try await pose(.peeking, session: identity); try await pause(480)
                try await travel(workbench.route(from: position, to: destination), session: identity)
                try check(identity)
                store.clawdTrickID = target.id
                try await pose(action == .wipe ? .sweeping : action == .carry || action == .swap ? .carrying : .dragging, session: identity)
                try await animate(duration: action == .wipe ? 2.6 : 1.8, session: identity) { t in
                    applyInteraction(t * t * (3 - 2 * t), session: identity)
                }
                try await pause(650)
                try await tidy(session: identity)
                try await pose(.happy, session: identity); try await pause(450)
                try await travel(workbench.route(from: position, to: workbench.dock), session: identity)
                try await pose(.resting, session: identity); try await pause(180)
                if token == identity { reset() }
            } catch { if token == identity { reset() } }
        }
    }
    private func returnHome(workbench: CodeCompanionRoute) {
        guard store.clawdVisiting, !retreating, eligible,
              let identity = store.clawdPlay.renew(session: token) else { return }
        trip?.cancel(); token = identity; retreating = true
        trip = Task { @MainActor in
            do {
                // Restore real components before returning to the perch; input takes priority.
                try await tidy(duration: 0.18, session: identity)
                try await pose(.shy, session: identity)
                try await travel(workbench.route(from: position, to: workbench.dock), hurried: true, session: identity)
                if token == identity { reset() }
            } catch { if token == identity { reset() } }
        }
    }
    private func tidy(duration: Double = 0.45, session: UUID) async throws {
        try check(session)
        let initial = store.clawdTrickProgress
        if initial > 0 {
            try await animate(duration: duration, session: session) { t in applyInteraction(initial * (1 - t * t * (3 - 2 * t)), session: session) }
        }
        try check(session)
        store.clawdTrickID = nil
    }
    private func applyInteraction(_ progress: CGFloat, session: UUID) {
        guard store.clawdPlay.update(progress, session: session) else { return }
        let action = store.clawdPlay.action
        let arc = action == .swap ? -sin(progress * .pi) * 18 : 0
        position = CGPoint(x: interactionOrigin.x + actorTravel.width * progress,
                           y: interactionOrigin.y + actorTravel.height * progress + arc)
    }
    private func travel(_ points: [CGPoint], hurried: Bool = false, session: UUID) async throws {
        for point in points.dropFirst() {
            try check(session)
            let start = position, distance = hypot(point.x - start.x, point.y - start.y)
            guard distance > 0.5 else { continue }
            facesLeft = point.x < start.x
            let hop = abs(point.y - start.y) > 12
            try await pose(hop ? .hopping : .walking, session: session)
            try await animate(duration: hurried ? max(0.1, distance / 600) : max(0.18, distance / 100), session: session) { t in
                let p = t * t * (3 - 2 * t)
                position = CGPoint(x: start.x + (point.x - start.x) * p, y: start.y + (point.y - start.y) * p - (hop ? sin(t * .pi) * 9 : 0))
            }
        }
    }
    private func pose(_ next: ClawdRole, session: UUID) async throws {
        try check(session)
        if role == next && readyRole == next { return }
        role = next; readyRole = nil
        // Keep the current position until the native SVG is ready. A failed
        // asset load ends the scene instead of sliding a standing character.
        for _ in 0..<125 {
            try check(session)
            if readyRole == next { return }
            try await pause(16)
        }
        throw CancellationError()
    }
    private func check(_ session: UUID) throws {
        try Task.checkCancellation()
        guard token == session, store.clawdPlay.sessionID == session, store.clawdVisiting, eligible else { throw CancellationError() }
    }
    private func animate(duration: Double, session: UUID, frame: (CGFloat) -> Void) async throws {
        let began = ProcessInfo.processInfo.systemUptime
        while true {
            try check(session)
            let p = min(1, (ProcessInfo.processInfo.systemUptime - began) / duration)
            frame(CGFloat(p)); if p >= 1 { return }; try await pause(16)
        }
    }
    private func pause(_ ms: UInt64) async throws { try await Task.sleep(nanoseconds: ms * 1_000_000) }
    private func reset() {
        let previous = token
        token = UUID(); trip?.cancel(); trip = nil
        store.cancelClawdMischief(session: previous)
        retreating = false; facesLeft = false; readyRole = nil; idleSince = .now
    }
}

private struct ClawdAttentionMonitor: NSViewRepresentable {
    let active: Bool
    let position: CGPoint
    let noticed: (Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> AttentionView {
        let view = AttentionView(); context.coordinator.view = view
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel]) { [weak coordinator = context.coordinator] event in
            if let coordinator, coordinator.active, let view = coordinator.view, view.window == event.window {
                let point = view.convert(event.locationInWindow, from: nil)
                if event.type != .mouseMoved { coordinator.noticed?(true) }
                else if CGRect(x: coordinator.position.x - 42, y: coordinator.position.y - 32, width: 84, height: 64).contains(point) { coordinator.noticed?(false) }
            }
            return event
        }
        return view
    }
    func updateNSView(_ view: AttentionView, context: Context) { context.coordinator.active = active; context.coordinator.position = position; context.coordinator.noticed = noticed }
    static func dismantleNSView(_ nsView: AttentionView, coordinator: Coordinator) { if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) } }
    final class AttentionView: NSView { override var isFlipped: Bool { true } }
    final class Coordinator { weak var view: AttentionView?; var monitor: Any?; var active = false; var position = CGPoint.zero; var noticed: ((Bool) -> Void)? }
}

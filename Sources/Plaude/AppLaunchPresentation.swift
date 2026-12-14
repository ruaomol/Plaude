import SwiftUI

enum AppStartupStage: Int, Equatable {
    case preparing = 0, connecting = 1, restoringHistory = 2, ready = 3

    var label: String {
        switch self {
        case .preparing: "正在启动"
        case .connecting: "正在连接 Pi"
        case .restoringHistory: "正在载入会话…"
        case .ready: ""
        }
    }
}

/// The welcome mark reports its actual bounds, including any sidebar or scroll
/// offsets. Only the launch overlay paints it until the flight has finished.
private struct WelcomeTarget: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

private enum LaunchPhase: EnvironmentKey {
    case covered, arriving, complete
    static let defaultValue = LaunchPhase.complete
}

private struct WelcomeLanding: ViewModifier {
    @Environment(\.launchPhase) private var phase
    func body(content: Content) -> some View {
        content
            .opacity(phase == .complete ? 1 : 0)
            .anchorPreference(key: WelcomeTarget.self, value: .bounds) { phase == .complete ? nil : $0 }
    }
}

private extension EnvironmentValues {
    var launchPhase: LaunchPhase {
        get { self[LaunchPhase.self] }
        set { self[LaunchPhase.self] = newValue }
    }
}

enum LaunchPart {
    case greeting, composer, details, sidebar
    var delay: Double {
        switch self {
        case .greeting: 0.14
        case .composer: 0.20
        case .details: 0.28
        case .sidebar: 0.10
        }
    }
}

private struct LaunchReveal: ViewModifier {
    @Environment(\.launchPhase) private var phase
    let part: LaunchPart

    func body(content: Content) -> some View {
        let waiting = phase == .covered
        content
            .compositingGroup()
            .opacity(waiting ? 0 : 1)
            .offset(x: waiting && part == .sidebar ? -9 : 0,
                    y: waiting && part != .sidebar ? (part == .greeting ? 9 : 13) : 0)
            .animation(phase == .arriving
                ? .timingCurve(0.25, 1, 0.5, 1, duration: 0.34).delay(part.delay)
                : nil, value: waiting)
    }
}

extension View {
    func launchDestination() -> some View { modifier(WelcomeLanding()) }
    func launchReveal(_ part: LaunchPart) -> some View { modifier(LaunchReveal(part: part)) }
}

struct AppLaunchPresentation<Workspace: View>: View {
    let stage: AppStartupStage
    var playSound: (ClaudeUICue) -> Void = { _ in }
    @ViewBuilder var workspace: () -> Workspace
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @ViewState private var lastStage = AppStartupStage.preparing
    @ViewState private var mounted = false
    private var starting: Bool { stage != .ready }
    private var reduced: Bool { reduceMotion || systemReduceMotion }
    private var phase: LaunchPhase { starting ? .covered : mounted && !reduced ? .arriving : .complete }

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
            if stage != .preparing {
                workspace()
                    .environment(\.launchPhase, phase)
                    .disabled(starting)
                    .allowsHitTesting(!starting)
                    .accessibilityHidden(starting)
            }
        }
        .overlayPreferenceValue(WelcomeTarget.self) { anchor in
            if phase != .complete {
                GeometryReader { proxy in
                    LaunchScene(stage: starting ? stage : lastStage, leaving: !starting, reduced: reduced,
                                target: anchor.map { proxy[$0] }.flatMap { rect in
                                    CGRect(origin: .zero, size: proxy.size).contains(rect) ? rect : nil
                                }) {
                        mounted = false
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .accessibilityIdentifier("app.launch")
                .accessibilityHidden(!starting)
                .allowsHitTesting(starting)
                .transition(.identity)
            }
        }
        .onChange(of: stage, initial: true) { _, next in
            AppLaunchMetrics.mark(next == .ready ? .workspaceAvailable : .launchPresented)
            if next != .ready {
                // One brush at animation admission, not once per Pi progress label.
                if !mounted, !reduced { playSound(.launch) }
                lastStage = next
                mounted = true
            } else if reduced {
                mounted = false
            } else if mounted {
                // Acknowledge actual handoff, not the network or a scheduled delay.
                playSound(.launchLanding)
            }
        }
        .onChange(of: phase, initial: true) { _, current in
            if current == .complete { AppLaunchMetrics.mark(.launchSettled) }
        }
        .onChange(of: reduced) { _, value in
            if value && !starting { mounted = false }
        }
    }
}

private struct LaunchScene: View {
    let stage: AppStartupStage
    let leaving: Bool
    let reduced: Bool
    let target: CGRect?
    let finish: () -> Void
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Theme.canvas.ignoresSafeArea()
                .overlay { WindowDragArea(preservesResizeEdges: true).ignoresSafeArea() }
                .opacity(leaving ? 0 : 1)
                .animation(.easeInOut(duration: 0.26).delay(0.085), value: leaving)
            LaunchFlower(target: target, reduced: reduced, leaving: leaving, dark: scheme == .dark, finish: finish)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Plaude"))
        .accessibilityValue(Text(InterfaceLanguage.text(stage.label, locale: locale.identifier)))
        .overlay(alignment: .bottom) {
            Text(InterfaceLanguage.text(stage.label, locale: locale.identifier))
                .font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                .contentTransition(.opacity)
                .animation(reduced ? nil : .easeOut(duration: 0.14), value: stage)
                .opacity(leaving ? 0 : 0.82)
                .animation(.easeOut(duration: 0.14), value: leaving)
                .padding(.bottom, 32)
        }
    }
}

private struct LaunchFlower: NSViewRepresentable {
    let target: CGRect?
    let reduced: Bool
    let leaving: Bool
    let dark: Bool
    let finish: () -> Void

    func makeNSView(context: Context) -> LaunchArtwork { LaunchArtwork() }
    func updateNSView(_ view: LaunchArtwork, context: Context) {
        view.update(target: target, reduced: reduced, leaving: leaving, dark: dark, finish: finish)
    }
}

/// Commit the entire stroke and petal cycle to the compositor before the first
/// Pi connection mounts WebKit. No display timer or per-frame layout on main.
final class LaunchArtwork: NSView {
    private let mark = CALayer(), petals = CALayer(), seed = CALayer(), ink = CAShapeLayer()
    private let title = CATextLayer()
    private var isDark: Bool?
    private var staticMode: Bool?
    private var destination: CGRect?
    private var flying = false
    private var revision = 0
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        title.contentsScale = 3
        title.alignmentMode = .center
        title.actions = ["contents": NSNull()]
        layer?.addSublayer(mark)
        layer?.addSublayer(title)
        mark.bounds = CGRect(x: 0, y: 0, width: 52, height: 52)
        petals.frame = mark.bounds
        var raster = CGRect(x: 0, y: 0, width: 156, height: 156)
        petals.contents = OfficialSparkCache.idle?.cgImage(forProposedRect: &raster, context: nil, hints: nil)
        petals.contentsGravity = .resizeAspect
        mark.addSublayer(petals)
        seed.bounds = CGRect(x: 0, y: 0, width: 37, height: 37)
        seed.position = CGPoint(x: 26, y: 26)
        seed.cornerRadius = 18.5
        seed.backgroundColor = NSColor(Theme.activity).cgColor
        mark.addSublayer(seed)
        ink.frame = mark.bounds
        ink.path = Self.stroke.cgPath
        ink.fillColor = nil
        ink.lineCap = .round
        ink.lineWidth = 2.2
        ink.contentsScale = 3
        mark.addSublayer(ink)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        alignArtwork()
        CATransaction.commit()
    }

    private func alignArtwork() {
        guard !flying else { return }
        let left = bounds.midX - (title.bounds.width + 13 + mark.bounds.width) / 2
        mark.position = CGPoint(x: left + mark.bounds.midX, y: bounds.midY)
        title.position = CGPoint(x: left + mark.bounds.width + 13 + title.bounds.midX, y: bounds.midY)
    }

    func update(target: CGRect?, reduced: Bool, leaving: Bool, dark: Bool, finish: @escaping () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if dark != isDark {
            isDark = dark
            let tone = NSColor(Color(hex: dark ? 0xf0efec : 0x141413))
            ink.strokeColor = tone.cgColor
            let text = NSAttributedString(string: "Plaude", attributes: [
                .font: Theme.nsSerif(60), .kern: -1.9, .foregroundColor: tone
            ])
            title.string = text
            title.bounds = CGRect(origin: .zero, size: text.size()).integral
            alignArtwork()
        }
        if leaving {
            guard !flying || target != destination else { return }
            fly(to: target, finish: finish)
            return
        }
        guard staticMode != reduced || flying else { return }
        staticMode = reduced
        flying = false
        alignArtwork()
        revision += 1
        for part in [title, mark, petals, seed, ink] { part.removeAllAnimations() }
        mark.transform = CATransform3DIdentity
        mark.opacity = 1
        title.opacity = 1
        seed.opacity = 0
        seed.transform = CATransform3DIdentity
        ink.opacity = 1
        ink.strokeEnd = 1
        ink.strokeStart = 1
        guard !reduced else { return }
        let now = mark.convertTime(CACurrentMediaTime(), from: nil)
        func animate(_ layer: CALayer, _ property: String, _ from: Double, _ to: Double,
                     _ delay: Double, _ duration: Double, loop: Bool = false) {
            let animation = CABasicAnimation(keyPath: property)
            animation.fromValue = from
            animation.toValue = to
            animation.beginTime = now + delay
            animation.duration = duration
            animation.timingFunction = layer === title
                ? CAMediaTimingFunction(controlPoints: 0.25, 1, 0.5, 1)
                : CAMediaTimingFunction(name: .easeInEaseOut)
            if loop {
                animation.repeatCount = .infinity
                animation.autoreverses = true
            } else { animation.fillMode = .backwards }
            layer.add(animation, forKey: property + (loop ? ".breath" : ".open"))
        }
        animate(title, "opacity", 0, 1, 0.10, 0.62)
        animate(title, "transform.translation.y", 14, 0, 0.10, 0.62)
        animate(ink, "strokeEnd", 0, 1, 0, 0.32)
        animate(ink, "strokeStart", 0, 1, 0.28, 0.25)
        animate(seed, "opacity", 1, 0, 0.44, 0.17)
        animate(seed, "transform.scale", 1, 0.15, 0.32, 0.29)
        animate(petals, "transform.scale", 0.32, 1, 0.30, 0.37)
        animate(petals, "transform.rotation", -0.27, 0, 0.30, 0.41)
        animate(petals, "transform.scale", 1, 0.68, 0.70, 0.69, loop: true)
        animate(petals, "transform.rotation", 0, -0.09, 0.70, 0.69, loop: true)
    }

    private func fly(to rect: CGRect?, finish: @escaping () -> Void) {
        let visible = mark.presentation() ?? mark
        let start = visible.position
        let end = rect.map { CGPoint(x: $0.midX, y: $0.midY) } ?? start
        let bend = flying ? 0 : min(36, hypot(end.x - start.x, end.y - start.y) * 0.16)
        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2 - bend, y: (start.y + end.y) / 2 - 2 * bend))
        let travel = CAKeyframeAnimation(keyPath: "position")
        travel.path = path
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = visible.value(forKeyPath: "transform.scale")
        scale.toValue = (rect?.width ?? 7) / 52
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = visible.opacity
        opacity.toValue = rect == nil ? 0 : 1
        let flight = CAAnimationGroup()
        flight.animations = [travel, scale, opacity]
        flight.duration = flying ? 0.16 : rect == nil ? 0.34 : 0.54
        flight.timingFunction = CAMediaTimingFunction(controlPoints: 0.48, 0, 0.22, 1)
        revision += 1
        let ticket = revision
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.flying, self.revision == ticket else { return }
            finish()
        }
        if !flying {
            // Continue from the visible pose, including very fast connections
            // where the pen has not lifted yet.
            let visibleTitle = title.presentation() ?? title
            let lift = CABasicAnimation(keyPath: "transform.translation.y")
            lift.fromValue = visibleTitle.transform.m42
            lift.toValue = -7
            let dissolve = CABasicAnimation(keyPath: "opacity")
            dissolve.fromValue = visibleTitle.opacity
            dissolve.toValue = 0
            let fade = CAAnimationGroup()
            fade.animations = [lift, dissolve]
            fade.duration = 0.16
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            title.removeAllAnimations()
            title.opacity = 0
            title.add(fade, forKey: "depart")
            let settle = CABasicAnimation(keyPath: "transform")
            settle.fromValue = (petals.presentation() ?? petals).transform
            settle.toValue = CATransform3DIdentity
            settle.duration = 0.29
            settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
            petals.removeAllAnimations()
            petals.add(settle, forKey: "settle")
            for part in [seed, ink] {
                let pose = part.presentation() ?? part
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = pose.opacity
                fade.toValue = 0
                fade.duration = 0.13
                part.transform = pose.transform
                if let line = pose as? CAShapeLayer {
                    ink.strokeStart = line.strokeStart
                    ink.strokeEnd = line.strokeEnd
                }
                part.removeAllAnimations()
                part.opacity = 0
                part.add(fade, forKey: "lift")
            }
        }
        destination = rect
        flying = true
        mark.position = end
        mark.setValue(scale.toValue, forKeyPath: "transform.scale")
        mark.opacity = rect == nil ? 0 : 1
        mark.add(flight, forKey: "flight")
    }

    // A short, asymmetric pen stroke travels through the seed only once.
    private static let stroke: Path = {
        var ink = Path()
        ink.move(to: .init(x: -5, y: 30))
        ink.addCurve(to: .init(x: 22, y: 20), control1: .init(x: 6, y: 38), control2: .init(x: 26, y: 30))
        ink.addCurve(to: .init(x: 30, y: 32), control1: .init(x: 17, y: 9), control2: .init(x: 9, y: 30))
        ink.addCurve(to: .init(x: 33, y: 20), control1: .init(x: 42, y: 34), control2: .init(x: 41, y: 15))
        ink.addCurve(to: .init(x: 56, y: 25), control1: .init(x: 25, y: 28), control2: .init(x: 40, y: 39))
        return ink
    }()
}

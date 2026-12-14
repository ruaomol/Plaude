import AppKit
import SwiftUI

/// Hit-test-transparent behind-window frosted glass view (`NSVisualEffectView`) with continuous rounded corners.
@MainActor
final class PiriFrostedNSView: NSVisualEffectView {
    var cornerRadius: CGFloat = 24 {
        didSet {
            if abs(oldValue - cornerRadius) > 0.1 { updateCornerMask() }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        blendingMode = .behindWindow
        state = .active
        material = .hudWindow
    }

    required init?(coder: NSCoder) { nil }

    override var mouseDownCanMoveWindow: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        updateCornerMask()
    }

    private func updateCornerMask() {
        guard let layer else { return }
        let clamped = max(0, min(cornerRadius, min(bounds.width, bounds.height) * 0.5))
        if abs(layer.cornerRadius - clamped) > 0.1 || layer.cornerCurve != .continuous || !layer.masksToBounds {
            layer.cornerRadius = clamped
            layer.cornerCurve = .continuous
            layer.masksToBounds = true
        }
    }
}

/// SwiftUI bridge for `PiriFrostedNSView`, driving behind-window frosted glass alpha & appearance per-frame.
struct PiriFrostedBackdropView: NSViewRepresentable {
    var cornerRadius: CGFloat
    var alpha: CGFloat
    var isDark: Bool
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> PiriFrostedNSView {
        let view = PiriFrostedNSView()
        view.material = material
        view.cornerRadius = cornerRadius
        view.alphaValue = alpha
        view.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        return view
    }

    func updateNSView(_ view: PiriFrostedNSView, context: Context) {
        if view.material != material { view.material = material }
        if view.state != .active { view.state = .active }
        view.cornerRadius = cornerRadius
        let targetAlpha = min(1, max(0, alpha))
        if abs(view.alphaValue - targetAlpha) > 0.0005 {
            view.alphaValue = targetAlpha
        }
        let targetName: NSAppearance.Name = isDark ? .darkAqua : .aqua
        if view.appearance?.name != targetName {
            view.appearance = NSAppearance(named: targetName)
        }
    }
}

/// Continuously animatable optical surface that morphs seamlessly between pure Clear Liquid Glass (`frost = 0`)
/// and silky macOS Frosted Glass (`frost = 1`), as well as Light (`darkAmount = 0`) and Dark (`darkAmount = 1`) polarity,
/// without snapping, flickering, or leaving a hollow backdrop dip mid-flight.
struct PiriAdaptiveGlassSurface: View, Animatable {
    var frost: CGFloat
    var darkAmount: CGFloat
    var cornerRadius: CGFloat
    var interactive: Bool = false
    var shellOpacity: CGFloat = 1
    /// Border strength in Clear mode (1.0 for portrait workspace window, 0.0 for floating orb/selection cards
    /// whose Clear Liquid Glass supplies its own optical rim, smoothly fading in a crisp rim as frost increases).
    var clearBorderOpacity: CGFloat = 0
    var hitTestFloor: Bool = false
    var sheenOpacity: CGFloat = 0
    var sheenProgress: CGFloat = 1

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(frost, darkAmount) }
        set {
            frost = newValue.first
            darkAmount = newValue.second
        }
    }

    init(
        style: PiriBackdropStyle,
        cornerRadius: CGFloat,
        interactive: Bool = false,
        shellOpacity: CGFloat = 1,
        clearBorderOpacity: CGFloat = 0,
        hitTestFloor: Bool = false,
        sheenOpacity: CGFloat = 0,
        sheenProgress: CGFloat = 1
    ) {
        self.frost = style.frostLevel
        self.darkAmount = style.isDark ? 1 : 0
        self.cornerRadius = cornerRadius
        self.interactive = interactive
        self.shellOpacity = shellOpacity
        self.clearBorderOpacity = clearBorderOpacity
        self.hitTestFloor = hitTestFloor
        self.sheenOpacity = sheenOpacity
        self.sheenProgress = sheenProgress
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let dark = Double(min(1, max(0, darkAmount)))
        // Smoothly interpolate between Duet's warm paper `.phone` (#F7F6F2) / `.ph-box` (#FBFBF9)
        // and Duet dark mode (#1A1A18 / #262624).
        let lightR = interactive ? 0.984 : 0.969
        let lightG = interactive ? 0.984 : 0.965
        let lightB = interactive ? 0.976 : 0.949
        let darkR = interactive ? 0.149 : 0.102
        let darkG = interactive ? 0.149 : 0.102
        let darkB = interactive ? 0.141 : 0.094
        let paper = Color(
            red: lightR + (darkR - lightR) * dark,
            green: lightG + (darkG - lightG) * dark,
            blue: lightB + (darkB - lightB) * dark
        )
        let solid = reduceTransparency || contrast == .increased
        let borderOpacity = solid ? 0.24 : (interactive ? (0.125 + 0.035 * dark) : (0.085 + 0.03 * dark))
        let borderColor = Color(
            red: 0.078 + (0.980 - 0.078) * dark,
            green: 0.078 + (0.976 - 0.078) * dark,
            blue: 0.075 + (0.961 - 0.075) * dark
        ).opacity(borderOpacity)

        shape.fill(paper.opacity(solid ? 1 : 0.985 + 0.015 * Double(frost)))
            .overlay(shape.strokeBorder(borderColor, lineWidth: 0.75))
            // Duet two-layer editorial shadow: crisp contact + soft ambient float.
            .shadow(color: Color(hex: 0x141413).opacity(0.055 + 0.08 * dark), radius: 5, y: 2)
            .shadow(color: Color(hex: 0x141413).opacity(0.11 + 0.16 * dark), radius: 22, y: 10)
            .opacity(shellOpacity)
            .allowsHitTesting(hitTestFloor || interactive)
    }
}

/// Tactile Claude Duet paper press style (`scale(0.96)` on `140ms easeOut`, matching `.pill.press` & `CallPaperButton`).
struct PiriTactileButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.96
    @CuetReducedMotion private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let scale = max(0.93, min(0.985, pressedScale))
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(
                reduceMotion ? nil : (configuration.isPressed ? CuetMotion.press : CuetMotion.out(duration: 0.26)),
                value: configuration.isPressed
            )
    }
}

/// Calm Claude Duet terracotta accent border for active dictation / running tool cards (replaces rainbow meniscus rim).
struct PiriMeniscusRimOverlay<S: InsettableShape>: View {
    let shape: S
    let active: Bool
    var isDark: Bool = true
    var intensity: Double = 1.0
    var lineWidth: CGFloat = 0.9

    @CuetReducedMotion private var reduceMotion

    var body: some View {
        if active {
            if reduceMotion {
                shape.strokeBorder(Color(hex: 0xD97757).opacity(0.42 * intensity), lineWidth: lineWidth)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: false)) { timeline in
                    let wave = 0.5 + 0.5 * sin(timeline.date.timeIntervalSinceReferenceDate * 3.2)
                    let alpha = (0.24 + 0.28 * wave) * intensity
                    shape.strokeBorder(Color(hex: 0xD97757).opacity(alpha), lineWidth: lineWidth)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    /// Applies subtle legibility shadow only when needed (pure Clear Liquid Glass in dark polarity),
    /// avoiding unnecessary CoreAnimation offscreen shadow rasterization in frosted and light surfaces.
    @ViewBuilder
    func piriLegibilityShadow(opacity: Double, radius: CGFloat, y: CGFloat = 0.5) -> some View {
        if opacity > 0.09 {
            self.shadow(color: .black.opacity(opacity), radius: radius, y: y)
        } else {
            self
        }
    }
}

extension AnyTransition {
    /// Claude Duet `.m` -> `.m.in` upward settle (`translateY(10px) scale(0.97)` -> identity).
    static func piriCardReveal(reduceMotion: Bool) -> AnyTransition {
        .cuetBubbleArrival(anchor: .bottom, reduceMotion: reduceMotion)
    }
}

import AppKit
import SwiftUI

/// Character-true luminous atmospheric palettes tailored to each Oregairu heroine:
/// - Iroha: sunlit honey-apricot & warm champagne rose (never muddy brown)
/// - Yukino: winter moonlight periwinkle & crisp sapphire twilight
/// - Yui: sakura peach-blush & tender sunset coral-rose
struct ClawdCallStagePalette: Equatable {
    let skyTop: Color
    let skyMid: Color
    let deep: Color
    let glow: Color
    let bloom: Color
    let accent: Color

    static func forRole(_ role: CompanionCallCharacter) -> Self {
        switch role {
        case .iroha:
            return Self(
                skyTop: Color(red: 0.88, green: 0.67, blue: 0.60),
                skyMid: Color(red: 0.64, green: 0.41, blue: 0.43),
                deep: Color(red: 0.27, green: 0.14, blue: 0.19),
                glow: Color(red: 0.99, green: 0.78, blue: 0.63),
                bloom: Color(red: 1.00, green: 0.91, blue: 0.83),
                accent: Color(red: 0.97, green: 0.61, blue: 0.47)
            )
        case .yukino:
            return Self(
                skyTop: Color(red: 0.52, green: 0.64, blue: 0.86),
                skyMid: Color(red: 0.28, green: 0.38, blue: 0.61),
                deep: Color(red: 0.10, green: 0.14, blue: 0.27),
                glow: Color(red: 0.64, green: 0.77, blue: 1.00),
                bloom: Color(red: 0.88, green: 0.93, blue: 1.00),
                accent: Color(red: 0.56, green: 0.70, blue: 1.00)
            )
        case .yui:
            return Self(
                skyTop: Color(red: 0.88, green: 0.61, blue: 0.70),
                skyMid: Color(red: 0.62, green: 0.34, blue: 0.45),
                deep: Color(red: 0.26, green: 0.11, blue: 0.19),
                glow: Color(red: 0.99, green: 0.69, blue: 0.79),
                bloom: Color(red: 1.00, green: 0.89, blue: 0.93),
                accent: Color(red: 0.96, green: 0.54, blue: 0.67)
            )
        }
    }
}

/// AppKit sibling `NSHostingView` wrapper that guarantees SwiftUI chrome (scrim, headers,
/// subtitle cards, docks, Camera PiP pills) ALWAYS composites strictly ABOVE `WKWebView`
/// on macOS — preventing WebGL Live2D canvases from ever overlapping bottom controls.
struct ClawdCallOverlayHost<Content: View>: NSViewRepresentable {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    func makeNSView(context: Context) -> NSHostingView<Content> {
        let host = NSHostingView(rootView: content)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        return host
    }

    func updateNSView(_ nsView: NSHostingView<Content>, context: Context) {
        nsView.rootView = content
    }
}

/// Persistent full-bleed Live2D portrait stage shared seamlessly across iPhone Call Mode
/// and Camera PiP Mode so switching views never tears down WebGL or replays frames.
@MainActor
struct ClawdCallLiveStage: View {
    @ObservedObject var call: ClawdCallController
    @ObservedObject var music: ClawdCallMusic
    @ObservedObject private var preferences: InterfacePreferences
    let role: CompanionCallCharacter
    let reduced: Bool
    var framing: ClawdCallStageFraming = .iphone
    var musicMode: Bool = false
    var portraitBottomInset: CGFloat = 0
    var dimmed: Bool = false

    @ViewState private var hasPresentedAny = false
    @ViewState private var presentedOutfit: ClawdCallOutfit?
    @ViewState private var presentedRole: CompanionCallCharacter?
    @ViewState private var failureKey: String?
    @ViewState private var retry = 0

    init(
        call: ClawdCallController,
        role: CompanionCallCharacter,
        reduced: Bool,
        framing: ClawdCallStageFraming = .iphone,
        musicMode: Bool = false,
        portraitBottomInset: CGFloat = 0,
        dimmed: Bool = false
    ) {
        self.call = call
        self.music = call.music
        self.preferences = call.preferences
        self.role = role
        self.reduced = reduced
        self.framing = framing
        self.musicMode = musicMode
        self.portraitBottomInset = portraitBottomInset
        self.dimmed = dimmed
    }

    private var outfit: ClawdCallOutfit { preferences.callOutfit(for: role) }
    private var selectionKey: String { "\(role.rawValue):\(outfit.rawValue)" }
    private var palette: ClawdCallStagePalette { ClawdCallStagePalette.forRole(role) }
    private var wearingEarphones: Bool { musicMode || music.audible }
    private var musicPlaying: Bool { music.audible }
    private var speakingLevel: Double {
        guard call.speaking, !call.speakerControlMuted, !reduced else { return 0 }
        return min(1, max(0, Double(call.outputLevel) * 2.6))
    }

    var body: some View {
        let key = selectionKey
        let isCamera = framing == .camera
        ZStack {
            // Layer 0: Character-true luminous atmospheric sky & bokeh.
            ClawdCallStageBackdrop(
                palette: palette,
                speakingLevel: speakingLevel,
                musicPlaying: wearingEarphones && musicPlaying,
                compact: isCamera,
                reduced: reduced
            )
            .animation(reduced ? nil : .easeInOut(duration: 0.45), value: role)

            // Layer 1: Persistent Live2D WebGL canvas (shrinks cleanly at bottom when sub-drawers open).
            VStack(spacing: 0) {
                ClawdCallStageWeb(
                    frame: .init(
                        role: role,
                        outfit: outfit,
                        speaking: call.speaking && !call.speakerControlMuted,
                        level: call.outputLevel,
                        expression: call.expression,
                        reduced: reduced,
                        music: wearingEarphones,
                        musicPlaying: musicPlaying,
                        activity: call.activity.rawValue,
                        framing: framing
                    )
                ) { result in
                    guard key == selectionKey else { return }
                    switch result {
                    case .presented:
                        withAnimation(reduced ? nil : .easeOut(duration: 0.24)) {
                            hasPresentedAny = true
                            presentedRole = role
                            presentedOutfit = outfit
                            failureKey = nil
                        }
                    case .failed:
                        if presentedRole == role && presentedOutfit == outfit {
                            hasPresentedAny = false
                        }
                        failureKey = key
                    }
                }
                .id(retry)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(hasPresentedAny ? (dimmed ? 0.42 : 1) : 0)
                .animation(reduced ? nil : .easeInOut(duration: 0.28), value: dimmed)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                if portraitBottomInset > 0 {
                    Color.clear
                        .frame(height: portraitBottomInset)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .animation(reduced ? nil : AppMotion.layout, value: portraitBottomInset)

            // Cold-start placeholder only (never flashes back during live character/outfit crossfades).
            if !hasPresentedAny && failureKey != key {
                ClawdWebPortraitImage(
                    url: ClawdCallPortrait.artwork(role),
                    viewport: ClawdCallPortrait.stageViewport,
                    renderSize: ClawdCallPortrait.stageSize
                )
                .frame(width: isCamera ? 88 : 118, height: isCamera ? 58 : 76)
                .opacity(0.82)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
            }

            if failureKey == key {
                ClawdCallOverlayHost {
                    VStack {
                        Spacer()
                        Button {
                            failureKey = nil
                            hasPresentedAny = false
                            retry += 1
                        } label: {
                            Label(InterfaceLanguage.text("重试加载立绘"), systemImage: "arrow.clockwise")
                                .font(Theme.sans(12, weight: .medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background(Color.black.opacity(0.36), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("clawd.call.stage-retry")
                        .padding(.bottom, isCamera ? 50 : 112)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(InterfaceLanguage.text("角色立绘"))
    }
}

/// Luminous character-colored sky + voice-reactive shoulder halo + dreamy bokeh motes.
struct ClawdCallStageBackdrop: View {
    let palette: ClawdCallStagePalette
    let speakingLevel: Double
    let musicPlaying: Bool
    let compact: Bool
    let reduced: Bool

    var body: some View {
        ZStack {
            // Radiant anime character atmosphere (luminous pastel-tinted sky -> velvety tinted base).
            LinearGradient(
                stops: [
                    .init(color: palette.skyTop, location: 0.0),
                    .init(color: palette.skyMid, location: 0.44),
                    .init(color: palette.deep, location: 0.88),
                    .init(color: palette.deep, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Soft backlit halo behind head & hair (gently breathes when she speaks).
            RadialGradient(
                colors: [
                    palette.bloom.opacity(0.56 + speakingLevel * 0.16),
                    palette.glow.opacity(0.42 + speakingLevel * 0.12),
                    palette.glow.opacity(0.10),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: compact ? 0.34 : 0.27),
                startRadius: compact ? 10 : 20,
                endRadius: compact ? 150 : 295 + speakingLevel * 32
            )
            .animation(reduced ? nil : .easeOut(duration: 0.18), value: speakingLevel)

            // Subtle chromatic shimmer when listening to music together.
            if musicPlaying {
                RadialGradient(
                    colors: [palette.accent.opacity(0.30), .clear],
                    center: UnitPoint(x: 0.5, y: 0.52),
                    startRadius: 16,
                    endRadius: compact ? 130 : 250
                )
                .transition(.opacity)
            }

            // Whisper-soft drifting light bokeh motes.
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduced)) { timeline in
                let t = reduced ? 0 : timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, size in
                    let motes: [(x: Double, y: Double, r: Double, speed: Double, phase: Double, alpha: Double)] = [
                        (0.15, 0.18, 46, 0.22, 0.0, 0.16),
                        (0.84, 0.22, 54, 0.18, 1.3, 0.14),
                        (0.24, 0.46, 32, 0.26, 2.1, 0.11),
                        (0.78, 0.49, 36, 0.20, 3.5, 0.12),
                        (0.50, 0.12, 66, 0.14, 4.2, 0.14),
                        (0.14, 0.68, 26, 0.24, 5.1, 0.08),
                        (0.86, 0.66, 28, 0.21, 0.9, 0.08)
                    ]
                    let scale = compact ? 0.55 : 1.0
                    for m in motes {
                        let dx = sin(t * m.speed + m.phase) * 9 * scale
                        let dy = cos(t * m.speed * 0.8 + m.phase) * 7 * scale
                        let pulse = 0.84 + 0.16 * sin(t * 0.9 + m.phase)
                        let cx = size.width * m.x + dx
                        let cy = size.height * m.y + dy
                        let radius = m.r * scale
                        let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .radialGradient(
                                Gradient(colors: [
                                    palette.bloom.opacity(m.alpha * pulse),
                                    palette.glow.opacity(m.alpha * 0.35 * pulse),
                                    .clear
                                ]),
                                center: CGPoint(x: cx, y: cy),
                                startRadius: 0,
                                endRadius: radius
                            )
                        )
                    }
                }
            }
            .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
    }
}

/// Borderless liquid-glass wardrobe switcher (`私服` | `校服`) using true `Capsule()` (zero squircle artifacts).
@MainActor
struct ClawdCallGlassWardrobePill: View {
    @ObservedObject var preferences: InterfacePreferences
    let role: CompanionCallCharacter
    let reduced: Bool
    var compact: Bool = false
    @Namespace private var pillSpace

    private var activeOutfit: ClawdCallOutfit { preferences.callOutfit(for: role) }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ClawdCallOutfit.allCases, id: \.self) { outfit in
                let active = activeOutfit == outfit
                Button {
                    guard !active else { return }
                    withAnimation(reduced ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                        preferences.setCallOutfit(outfit, for: role)
                    }
                } label: {
                    Text(outfit.title)
                        .font(Theme.sans(compact ? 10 : 10.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.black.opacity(0.86) : Color.white.opacity(0.88))
                        .padding(.horizontal, compact ? 6.5 : 7.5)
                        .frame(height: compact ? 19 : 21)
                        .background {
                            if active {
                                Capsule()
                                    .fill(Color.white.opacity(0.94))
                                    .matchedGeometryEffect(id: "wardrobe.active", in: pillSpace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("clawd.call.outfit.\(outfit.identifier)")
            }
        }
        .padding(2)
        .background(Color.black.opacity(0.24), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(InterfaceLanguage.text("服装"))
    }
}

/// Clean borderless liquid-glass button using exact `Circle()` or `Capsule()` geometry
/// (eliminates all macOS `RoundedRectangle(cornerRadius: 999)` ghost bounding-box artifacts).
struct ClawdCallGlassButtonStyle: ButtonStyle {
    enum ShapeKind { case circle, capsule }
    var shape: ShapeKind = .circle
    var pressedWhite = false
    var accent: Color? = nil
    var subtle = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = {
            if let accent {
                return configuration.isPressed ? accent.opacity(0.82) : hovered ? accent.opacity(0.94) : accent
            }
            if pressedWhite {
                return configuration.isPressed ? Color.white.opacity(0.84) : Color.white.opacity(0.95)
            }
            if subtle {
                return Color.white.opacity(configuration.isPressed ? 0.24 : hovered ? 0.16 : 0.0)
            }
            return Color.black.opacity(configuration.isPressed ? 0.36 : hovered ? 0.30 : 0.20)
        }()
        let fg: Color = accent != nil ? .white : pressedWhite ? Color.black.opacity(0.88) : Color.white.opacity(0.95)

        configuration.label
            .foregroundStyle(fg)
            .background {
                switch shape {
                case .circle:
                    Circle().fill(fill)
                case .capsule:
                    Capsule().fill(fill)
                }
            }
            .overlay {
                if !subtle && accent == nil && !pressedWhite {
                    switch shape {
                    case .circle:
                        Circle().strokeBorder(Color.white.opacity(hovered ? 0.24 : 0.14), lineWidth: 0.5)
                    case .capsule:
                        Capsule().strokeBorder(Color.white.opacity(hovered ? 0.24 : 0.14), lineWidth: 0.5)
                    }
                }
            }
            .scaleEffect(!reduced && configuration.isPressed ? 0.92 : 1)
            .opacity(enabled ? 1 : 0.38)
            .contentShape(shape == .capsule ? AnyShape(Capsule()) : AnyShape(Circle()))
            .onHover { hovered = $0 }
            .animation(reduced ? nil : .easeOut(duration: 0.14), value: hovered)
            .animation(reduced ? nil : .spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

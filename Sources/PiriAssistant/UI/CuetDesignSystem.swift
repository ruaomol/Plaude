import PiKit
import AppKit
import CoreText
import SwiftUI

// SwiftUI applies its own selection opacity to the tint of selectable text.
// Scope the tint to the text so controls keep their existing accent colors.
package struct PlaudeSelectableText: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    package init() {}

    package func body(content: Content) -> some View {
        content.textSelection(.enabled)
            .tint(Color(hex: scheme == .dark ? 0xD97757 : 0xE3B39F))
    }
}

extension View {
    func plaudeSelectableText() -> some View { modifier(PlaudeSelectableText()) }
}

// MARK: - Claude Duet Color System (from claude.com/product/claude-duet & CallPaper)

/// Semantic warm-paper palette for Cuet, calibrated to Claude Duet's light & dark surfaces.
struct CuetPalette: Equatable {
    let isDark: Bool

    static let light = Self(isDark: false)
    static let dark = Self(isDark: true)

    static func resolve(isDark: Bool) -> Self { isDark ? .dark : .light }

    /// Outer floating shell background (`.phone` `#F7F6F2` / `CallPaper.panel`).
    var page: Color { isDark ? Color(hex: 0x1A1A18) : Color(hex: 0xF7F6F2) }
    /// Raised paper pill/disc background (`.ph-box`, `.dot`, `CallPaper.raised`).
    var raised: Color { isDark ? Color(hex: 0x262624) : Color(hex: 0xFBFBF9) }
    /// Elevated structured card background (`.card`, `CallPaper.card`).
    var card: Color { isDark ? Color(hex: 0x222220) : Color(hex: 0xFFFFFF) }
    /// Warm stone inner detail well inside white editorial cards.
    var cardWell: Color { isDark ? Color(hex: 0x2B2A28) : Color(hex: 0xF3F2EE) }
    /// Assistant reply bubble & typing pill (`.duet`, `CallPaper.reply`).
    var replyBubble: Color { isDark ? Color(hex: 0x30302E) : Color(hex: 0xECEAE4) }
    /// User prompt bubble (`.you` `#F6C7B2`, `CallPaper.input`).
    var userBubble: Color { isDark ? Color(hex: 0x5C3B2E) : Color(hex: 0xF6C7B2) }
    /// User prompt bubble ink (`CallPaper.inputInk`).
    var userBubbleInk: Color { isDark ? Color(hex: 0xF2E4DC) : Color(hex: 0x3D2E27) }
    /// Warm rounded-square icon tile backing inside cards.
    var iconTile: Color { isDark ? Color(hex: 0x353430) : Color(hex: 0xF1EFEA) }
    /// Hover / selected neutral surface (`.ph-tabs span.on`, `.ph-drawer p.on`).
    var selected: Color { isDark ? Color(hex: 0x3A3937) : Color(hex: 0xEDEDEB) }
    var hoverFill: Color { isDark ? Color(hex: 0xFAF9F5).opacity(0.075) : Color(hex: 0x141413).opacity(0.052) }
    var subtleFill: Color { isDark ? Color(hex: 0xFAF9F5).opacity(0.045) : Color(hex: 0x141413).opacity(0.032) }

    /// Primary ink (`--ink`).
    var ink: Color { isDark ? Color(hex: 0xFAF9F5) : Color(hex: 0x141413) }
    /// Secondary body ink (`--text-2`).
    var inkSecondary: Color { isDark ? Color(hex: 0xC2C0B6) : Color(hex: 0x3D3D3A) }
    /// Quiet metadata ink (`--text-4`).
    var inkMuted: Color { isDark ? Color(hex: 0x9C9A92) : Color(hex: 0x73726C) }
    /// Placeholder ink.
    var placeholder: Color { isDark ? Color(hex: 0x9C9A92).opacity(0.76) : Color(hex: 0x87867F) }

    /// Crisp warm hairline border (`--wb` / `0 0 0 1px #1414130f`).
    var hairline: Color { isDark ? Color(hex: 0xFAF9F5).opacity(0.11) : Color(hex: 0x141413).opacity(0.095) }
    /// Crisp capsule/control outline border (matches Claude Duet `.pill` secondary button).
    var controlBorder: Color { isDark ? Color(hex: 0xFAF9F5).opacity(0.20) : Color(hex: 0x141413).opacity(0.16) }
    /// Subtle internal divider (`--wb`).
    var divider: Color { isDark ? Color(hex: 0x3D3D3A).opacity(0.85) : Color(hex: 0xE5E1DB) }

    /// Claude terracotta brand accents.
    var clay: Color { Color(hex: 0xD97757) }
    var clayDeep: Color { Color(hex: 0xC6613F) }
    /// Claude botanical sage for confirmed completion checkmarks.
    var positive: Color { isDark ? Color(hex: 0x9BAE8C) : Color(hex: 0x527850) }
    var positiveSoft: Color { isDark ? Color(hex: 0x9BAE8C).opacity(0.18) : Color(hex: 0x527850).opacity(0.12) }
    /// Warm terracotta-crimson for recoverable errors (matches `--cds-text-danger`).
    var danger: Color { isDark ? Color(hex: 0xE0866B) : Color(hex: 0xB96049) }

    /// Solid ink primary pill fill (`.pill.go` / `.ph-box i`).
    var primaryPillFill: Color { isDark ? Color(hex: 0xFAF9F5) : Color(hex: 0x141413) }
    var primaryPillHover: Color { isDark ? Color(hex: 0xE1E0D9) : Color(hex: 0x2F2F2C) }
    var primaryPillInk: Color { isDark ? Color(hex: 0x141413) : Color(hex: 0xFFFFFF) }
}

extension Color {
    init(hex: UInt, opacity: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

// MARK: - Bundled Anthropic Typography (matches Plaude Theme.swift)

enum CuetFont {
    private static let fontsReady: Bool = {
        let candidates: [URL] = [
            Bundle.main.resourceURL?.appendingPathComponent("ChatReference/native/Typography"),
            PlaudeEdition.resourceRoot // Repo root
                .appendingPathComponent("Resources/Reference/ClaudeUI/runtime/native/Typography")
        ].compactMap { $0 }

        for root in candidates where FileManager.default.fileExists(atPath: root.path) {
            let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            for file in files where ["woff2", "ttf"].contains(file.pathExtension.lowercased()) {
                CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
            }
            if NSFont(name: "AnthropicSansVariable-TextRegular", size: 14) != nil {
                return true
            }
        }
        return NSFont(name: "AnthropicSansVariable-TextRegular", size: 14) != nil
    }()

    private static let fontCache = NSCache<NSString, NSFont>()

    static func sans(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        font(size, family: "Sans", weight: weight).map { Font($0) }
            ?? .system(size: size, weight: weight)
    }

    static func serif(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        font(size, family: "Serif", weight: weight).map { Font($0) }
            ?? .system(size: size, weight: weight, design: .serif)
    }

    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func nsSans(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let swiftWeight: Font.Weight = weight == .bold ? .bold
            : weight == .semibold ? .semibold
            : weight == .medium ? .medium : .regular
        return (font(size, family: "Sans", weight: swiftWeight) as NSFont?)
            ?? .systemFont(ofSize: size, weight: weight)
    }

    private static func font(_ size: CGFloat, family: String, weight: Font.Weight) -> CTFont? {
        _ = fontsReady
        let w: Double = switch weight {
        case .bold, .heavy, .black: 700
        case .semibold: 600
        case .medium: 500
        case .light, .thin, .ultraLight: 350
        default: 400
        }
        let key = "\(family)-\(size)-\(w)" as NSString
        if let cached = fontCache.object(forKey: key) { return cached as CTFont }
        guard let base = NSFont(name: "Anthropic\(family)Variable-TextRegular", size: size) else { return nil }
        let variations: [NSNumber: Double] = [
            NSNumber(value: 2003265652): w,          // 'wght'
            NSNumber(value: 1869640570): Double(size) // 'opsz'
        ]
        let cjkWeight = w >= 600 ? "Semibold" : w >= 500 ? "Medium" : "Regular"
        let fallback = CTFontDescriptorCreateWithNameAndSize("PingFangSC-\(cjkWeight)" as CFString, size)
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(
            CTFontCopyFontDescriptor(base),
            [
                kCTFontVariationAttribute: variations,
                kCTFontCascadeListAttribute: [fallback]
            ] as CFDictionary
        )
        let result = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        fontCache.setObject(result as NSFont, forKey: key)
        return result
    }
}

// MARK: - Claude Duet Motion Language (`--out`, `--travel`, `.m`, `.dots`, `.spin`, `.rip`)

@propertyWrapper
struct CuetReducedMotion: DynamicProperty {
    @Environment(\.accessibilityReduceMotion) private var system
    @AppStorage("motion") private var mode = "system"
    var wrappedValue: Bool { system || mode == "reduced" }
}

enum CuetMotion {
    @MainActor static var reduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || UserDefaults.standard.string(forKey: "motion") == "reduced"
    }

    /// Duet's signature velocity curve: `cubic-bezier(0.23, 1, 0.32, 1)`.
    static func out(duration: Double = 0.45) -> Animation {
        .timingCurve(0.23, 1.0, 0.32, 1.0, duration: duration)
    }

    /// Duet's smooth S-curve for spatial travel: `cubic-bezier(0.77, 0, 0.175, 1)`.
    static func travel(duration: Double = 0.55) -> Animation {
        .timingCurve(0.77, 0.0, 0.175, 1.0, duration: duration)
    }

    /// Crisp tactile paper press (`140ms easeOut`, matching `.pill.press` & `CallPaperButton`).
    static let press = out(duration: 0.14)
    /// Quiet hover tint transition.
    static let hover = Animation.easeOut(duration: 0.12)

    // Invert the x component of --out, then sample y. Cache at sub-frame
    // resolution so every glyph in a run follows the same curve as the bubble.
    private static let outSamples: [CGFloat] = (0...256).map { i in
        var low = 0.0, high = 1.0
        for _ in 0..<14 {
            let u = (low + high) / 2
            let v = 1 - u
            let x = 0.69 * v * v * u + 0.96 * v * u * u + u * u * u
            if x < Double(i) / 256 { low = u } else { high = u }
        }
        return CGFloat(1 - pow(1 - low, 3))
    }

    static func easeOutExpoCurve(_ t: CGFloat) -> CGFloat {
        if t >= 1 { return 1 }
        if t <= 0 { return 0 }
        return outSamples[Int((256 * t).rounded())]
    }
}

extension AnyTransition {
    /// Duet `.m` -> `.m.in` arrival: `translateY(10px) scale(0.97)` -> identity on `--out`.
    static func cuetBubbleArrival(anchor: UnitPoint = .bottomLeading, reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.97, anchor: anchor))
                .combined(with: .offset(y: 10)),
            removal: .opacity
                .combined(with: .scale(scale: 0.985, anchor: anchor))
        )
    }

}

// MARK: - Authentic Duet Micro-Components

/// Duet `.m.typing` three-dot pill (`7px` dots, 1.0s smooth wave, 0/150/300ms stagger).
struct CuetTypingDots: View {
    @Environment(\.colorScheme) private var colorScheme
    @CuetReducedMotion private var reduceMotion

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let now = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    let phase = ((now - Double(index) * 0.15).truncatingRemainder(dividingBy: 1.0) + 1.0)
                        .truncatingRemainder(dividingBy: 1.0)
                    let wave: Double = reduceMotion ? 0.55 : dotOpacity(phase: phase)
                    let lift: CGFloat = reduceMotion ? 0 : CGFloat((wave - 0.3) / 0.7) * -1.4
                    Circle()
                        .fill(palette.inkMuted.opacity(wave))
                        .frame(width: 6.5, height: 6.5)
                        .offset(y: lift)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(palette.replyBubble, in: Capsule())
        .accessibilityLabel("正在思考")
    }

    /// Mirrors `@keyframes ucd-dot { 0%, 60%, 100% { opacity: .3 } 30% { opacity: 1 } }`.
    private func dotOpacity(phase: Double) -> Double {
        if phase < 0.30 {
            let t = phase / 0.30
            let s = t * t * (3 - 2 * t)
            return 0.30 + 0.70 * s
        } else if phase < 0.60 {
            let t = (phase - 0.30) / 0.30
            let s = t * t * (3 - 2 * t)
            return 1.0 - 0.70 * s
        } else {
            return 0.30
        }
    }
}

/// Duet `.pill .spin` minimal rotating arc spinner (0.7s linear).
struct CuetSpinner: View {
    var size: CGFloat = 14
    var lineWidth: CGFloat = 1.7
    var tint: Color? = nil

    @Environment(\.colorScheme) private var colorScheme
    @CuetReducedMotion private var reduceMotion

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let color = tint ?? palette.inkSecondary
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { timeline in
            let angle = reduceMotion
                ? 0.0
                : (timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.72) / 0.72) * 360.0
            ZStack {
                Circle()
                    .stroke(color.opacity(0.22), lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(angle - 90))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Duet warm rounded-square icon tile (matches `Start with the 10 am review` card badge).
struct CuetIconTile: View {
    let symbol: String
    var size: CGFloat = 32
    var iconSize: CGFloat = 14
    var cornerRadius: CGFloat = 9
    var tint: Color? = nil
    var active: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @CuetReducedMotion private var reduceMotion

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let foreground = tint ?? (active ? palette.ink : palette.inkSecondary)

        Image(systemName: symbol)
            .font(.system(size: iconSize, weight: .medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(foreground)
            .frame(width: size, height: size)
            .background(palette.iconTile, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.24), value: active)
            .accessibilityHidden(true)
    }
}

/// Duet `.pill.rip` one-shot expanding ink ring when a card action confirms.
struct CuetConfirmationRipple: View {
    let trigger: Bool
    var color: Color? = nil

    @Environment(\.colorScheme) private var colorScheme
    @CuetReducedMotion private var reduceMotion
    @ViewState private var animating = false

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let ringColor = color ?? palette.positive
        Circle()
            .stroke(ringColor.opacity(animating ? 0 : 0.34), lineWidth: animating ? 0.5 : 1.6)
            .scaleEffect(animating ? 1.85 : 0.92)
            .opacity(animating ? 0 : (trigger && !reduceMotion ? 1 : 0))
            .allowsHitTesting(false)
            .onAppear { fireIfNeeded() }
            .onChange(of: trigger) { _, newValue in
                if newValue { fireIfNeeded() }
            }
    }

    private func fireIfNeeded() {
        guard trigger, !reduceMotion else { return }
        animating = false
        withAnimation(CuetMotion.out(duration: 0.58)) {
            animating = true
        }
    }
}

/// Duet floating status capsule anchored softly below the mascot orb while working (`.dot.mascot` caption).
struct CuetOrbStatusCapsule: View {
    let text: String
    let isDark: Bool

    var body: some View {
        let palette = CuetPalette.resolve(isDark: isDark)
        Text(text)
            .font(CuetFont.sans(10.5, weight: .medium))
            .foregroundStyle(palette.ink)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(palette.card, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(palette.hairline, lineWidth: 0.65)
            }
            .shadow(color: .black.opacity(isDark ? 0.26 : 0.08), radius: 5, y: 2)
            .fixedSize()
            .allowsHitTesting(false)
    }
}

/// Tactile Duet pill button style (`.pill` and `.pill.go`), calm paper feel with `scale(0.96)`.
struct CuetPillButtonStyle: ButtonStyle {
    var primary: Bool = false
    var isDark: Bool? = nil

    @Environment(\.colorScheme) private var colorScheme
    @CuetReducedMotion private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        BodyView(
            configuration: configuration,
            primary: primary,
            palette: CuetPalette.resolve(isDark: isDark ?? (colorScheme == .dark)),
            reduceMotion: reduceMotion,
            isEnabled: isEnabled
        )
    }

    private struct BodyView: View {
        let configuration: Configuration
        let primary: Bool
        let palette: CuetPalette
        let reduceMotion: Bool
        let isEnabled: Bool
        @ViewState private var hovering = false

        var body: some View {
            let fill: Color = primary
                ? (hovering ? palette.primaryPillHover : palette.primaryPillFill)
                : (hovering ? palette.selected : palette.card)
            let foreground: Color = primary ? palette.primaryPillInk : palette.ink

            configuration.label
                .foregroundStyle(foreground)
                .background(fill, in: Capsule())
                .overlay {
                    if !primary {
                        Capsule()
                            .strokeBorder(palette.controlBorder, lineWidth: 0.75)
                    }
                }
                .contentShape(Capsule())
                .opacity(isEnabled ? (configuration.isPressed ? 0.84 : 1.0) : 0.42)
                .scaleEffect(!reduceMotion && configuration.isPressed ? 0.96 : 1.0)
                .onHover { hovering = $0 }
                .animation(reduceMotion ? nil : CuetMotion.press, value: configuration.isPressed)
                .animation(reduceMotion ? nil : CuetMotion.hover, value: hovering)
        }
    }
}

// MARK: - Authentic Claude Duet Editorial Phone Card Primitives (from 72542b93eefb54a5.css)

/// Warm stone inner content well inside a white Duet `.card` (e.g., message preview, detail quote, structured well).
/// One heading per result. Titles and optional action metadata share a baseline.
struct CuetCardHeading: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = CuetPalette.resolve(isDark: scheme == .dark)
        HStack(spacing: 9) {
            CuetIconTile(symbol: symbol, size: 31, iconSize: 14, cornerRadius: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(CuetFont.sans(14.5, weight: .semibold))
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(detail).font(CuetFont.sans(12)).foregroundStyle(palette.inkMuted)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The white action surface already separates these items from chat.
struct CuetCardRows<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CuetLivePulseDot: View {
    var size: CGFloat = 7.5
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        if reduceMotion {
            Circle()
                .fill(palette.clay)
                .frame(width: size, height: size)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: false)) { timeline in
                let wave = 0.5 + 0.5 * sin(timeline.date.timeIntervalSinceReferenceDate * (.pi / 0.55))
                let scale = 0.94 + 0.22 * wave
                ZStack {
                    Circle()
                        .fill(palette.clay.opacity(0.24 * wave))
                        .frame(width: size * 1.9, height: size * 1.9)
                    Circle()
                        .fill(palette.clay)
                        .frame(width: size, height: size)
                        .scaleEffect(scale)
                }
                .frame(width: size * 1.9, height: size * 1.9)
            }
        }
    }
}

/// Crisp Duet card header icon: uses the real macOS application icon when targeting a `.app` bundle
/// (mirroring Duet's crisp brand icon in `.card`), or a refined monochrome/terracotta symbol otherwise.
struct CuetAppGlyph: View {
    let symbol: String
    var destination: URL? = nil
    var bundleID: String? = nil
    var size: CGFloat = 22
    var tint: Color? = nil

    @Environment(\.colorScheme) private var colorScheme

    private var appIcon: NSImage? {
        if let destination, destination.isFileURL, destination.pathExtension.lowercased() == "app" {
            return NSWorkspace.shared.icon(forFile: destination.path)
        }
        if let bundleID, let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }
        return nil
    }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        if let icon = appIcon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
                .accessibilityHidden(true)
        } else {
            Image(systemName: symbol)
                .font(.system(size: size * 0.70, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(tint ?? palette.inkSecondary)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

/// Native SwiftUI port of Claude Duet's `.pill` / `.pill.go` interactive action button with:
/// - `idle` -> `busy` (`CuetSpinner`) -> `done` (animated checkmark `scale 0.6 -> 1.0`)
/// - `.pill.press` (`scale 0.96` on `140ms --out`)
/// - `.pill.rip` (`@keyframes ucd-rip`: expanding outer ink ring `0 -> 14pt` over `0.6s --out`)
struct CuetDuetActionPill: View {
    enum Phase: Equatable { case idle, busy, done }

    let title: String
    var primary: Bool = true
    var phase: Phase = .idle
    var dimmed: Bool = false
    var height: CGFloat = 34
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @CuetReducedMotion private var reduceMotion
    @ViewState private var rippleToken = 0
    @ViewState private var rippleProgress: CGFloat = 0
    @ViewState private var rippleActive = false

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        Button {
            fireRipple()
            action()
        } label: {
            ZStack {
                Text(title)
                    .font(CuetFont.sans(14, weight: .semibold))
                    .opacity(phase == .idle ? 1 : 0)
                if phase == .busy {
                    CuetSpinner(
                        size: 14,
                        lineWidth: 1.8,
                        tint: primary ? palette.primaryPillInk : palette.ink
                    )
                    .transition(.opacity)
                } else if phase == .done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(primary ? palette.primaryPillInk : palette.positive)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                if rippleActive && !reduceMotion {
                    Capsule()
                        .stroke(
                            palette.ink.opacity(0.24 * Double(1 - rippleProgress)),
                            lineWidth: max(0.5, 1.5 + 10 * rippleProgress)
                        )
                        .scaleEffect(1 + 0.06 * rippleProgress)
                        .allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(CuetPillButtonStyle(primary: primary))
        .opacity(dimmed ? 0.36 : 1.0)
        .disabled(phase == .busy)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.32), value: phase)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.28), value: dimmed)
        .task(id: rippleToken) {
            guard rippleToken > 0, !reduceMotion else { return }
            rippleActive = true
            rippleProgress = 0
            withAnimation(CuetMotion.out(duration: 0.58)) {
                rippleProgress = 1
            }
            try? await Task.sleep(for: .milliseconds(600))
            rippleActive = false
        }
    }

    private func fireRipple() {
        guard !reduceMotion else { return }
        rippleToken &+= 1
    }
}

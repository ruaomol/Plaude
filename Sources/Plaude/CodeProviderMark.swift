import SwiftUI

/// Shared provider mark for Code and Bot selectors. Drawn on an optical grid
/// aligned with the bundled Anthropicons glyphs, keeping quiet ink at rest and
/// responding cleanly to hover/focus without shifting adjacent labels.
struct CodeProviderMark: View {
    enum Kind: Equatable { case pi, codex, antigravity }
    let kind: Kind
    var size: CGFloat = 16
    var accent = false
    var hero = false
    var tint: Color? = nil
    @Environment(\.cdsIconHovered) private var hovered
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var localHovered = false

    private var activeHover: Bool { (hovered || localHovered) && !reduced }

    var body: some View {
        Group {
            if kind == .pi {
                OfficialSpark(size: size)
                    .rotationEffect(.degrees(activeHover ? 12 : 0))
                    .animation(reduced ? nil : .spring(response: 0.32, dampingFraction: 0.76), value: activeHover)
            } else if kind == .antigravity {
                AntigravityEmblem(progress: activeHover ? 1 : 0, colorful: hero || accent, hero: hero, tint: tint)
                    .animation(reduced ? nil : .spring(response: 0.30, dampingFraction: 0.74), value: activeHover)
                    .onHover { localHovered = $0 }
            } else {
                CodexCloudEmblem(progress: activeHover ? 1 : 0, colorful: hero || accent, hero: hero, tint: tint)
                    .animation(reduced ? nil : .spring(response: 0.30, dampingFraction: 0.76), value: activeHover)
                    .onHover { localHovered = $0 }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Provider-specific inline loading animation:
/// - pi (Plaude): authentic Claude SparkLoadingView
/// - codex: breathing OpenAI Codex cloud-blossom with rhythmic cursor pulse
/// - antigravity: levitating Antigravity arch with orbiting prism shimmer
struct ProviderLoadingView: View {
    let kind: CodeProviderMark.Kind
    var active = true
    var label = "正在加载"
    var size: CGFloat = 15
    var tint: Color? = nil
    var delay: Double = 0
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var visible = false

    private var shown: Bool { active && (delay <= 0 || visible) }

    var body: some View {
        Group {
            if kind == .pi {
                SparkLoadingView(active: active, label: label, size: size, tint: tint, delay: delay, variant: .inline)
            } else if shown {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced)) { context in
                    let t = reduced ? 0 : context.date.timeIntervalSinceReferenceDate
                    if kind == .codex {
                        codexLoader(t: t)
                    } else {
                        antigravityLoader(t: t)
                    }
                }
                .frame(width: size, height: size)
                .transition(.opacity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(InterfaceLanguage.text(label))
            }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .task(id: active) {
            if active {
                if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                guard !Task.isCancelled else { return }
                withAnimation(reduced ? nil : .easeOut(duration: 0.14)) { visible = true }
            } else {
                withAnimation(reduced ? nil : .easeOut(duration: 0.12)) { visible = false }
            }
        }
    }

    private func codexLoader(t: Double) -> some View {
        let breath = reduced ? 1.0 : 1.0 + 0.055 * sin(t * 3.4)
        let cursorAlpha = reduced ? 1.0 : 0.28 + 0.72 * (sin(t * 5.2) * 0.5 + 0.5)
        let chevronShift = reduced ? 0.0 : 0.55 * sin(t * 3.4)
        return Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            let cx = canvasSize.width * 0.5
            let cy = canvasSize.height * 0.5
            context.translateBy(x: cx, y: cy)
            context.scaleBy(x: breath, y: breath)
            context.translateBy(x: -cx, y: -cy)

            let ox = (canvasSize.width - 24.0 * s) * 0.5
            let oy = (canvasSize.height - 24.0 * s) * 0.5
            let cloud = CodexCloudEmblem.cloudPath(ox: ox, oy: oy, scale: s)
            let topColor = tint ?? Color(hex: colorScheme == .dark ? 0xACB4FF : 0x9CA6FC)
            let bottomColor = tint?.opacity(0.82) ?? Color(hex: colorScheme == .dark ? 0x6274FA : 0x465AF4)
            context.fill(
                cloud,
                with: .linearGradient(
                    Gradient(colors: [topColor, bottomColor]),
                    startPoint: CGPoint(x: ox + 11 * s, y: oy + 2 * s),
                    endPoint: CGPoint(x: ox + 13 * s, y: oy + 22 * s)
                )
            )
            let stroke = StrokeStyle(lineWidth: max(1.3, 2.05 * s), lineCap: .round, lineJoin: .round)
            var chevron = Path()
            chevron.move(to: CGPoint(x: ox + (7.6 + chevronShift) * s, y: oy + 9.2 * s))
            chevron.addLine(to: CGPoint(x: ox + (10.7 + chevronShift) * s, y: oy + 12.1 * s))
            chevron.addLine(to: CGPoint(x: ox + (7.6 + chevronShift) * s, y: oy + 15.0 * s))
            context.stroke(chevron, with: .color(.white.opacity(0.96)), style: stroke)

            var cursor = Path()
            cursor.move(to: CGPoint(x: ox + 12.4 * s, y: oy + 15.1 * s))
            cursor.addLine(to: CGPoint(x: ox + 16.5 * s, y: oy + 15.1 * s))
            context.stroke(cursor, with: .color(.white.opacity(cursorAlpha)), style: stroke)
        }
    }

    private func antigravityLoader(t: Double) -> some View {
        let lift = reduced ? 0.0 : -1.35 * sin(t * 3.1)
        let angle = reduced ? 0.0 : t * 2.2
        return Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            let ox = (canvasSize.width - 24.0 * s) * 0.5
            let oy = (canvasSize.height - 24.0 * s) * 0.5 + lift * s
            let arch = AntigravityEmblem.archPath(ox: ox, oy: oy, scale: s)

            context.drawLayer { layer in
                layer.clip(to: arch)
                let rect = CGRect(x: ox, y: oy, width: 24.0 * s, height: 24.0 * s)
                let baseBlue = colorScheme == .dark ? Color(hex: 0x62A0FF) : Color(hex: 0x3E82F6)
                let footViolet = colorScheme == .dark ? Color(hex: 0x9C7CFF) : Color(hex: 0x6D5CF6)
                layer.fill(
                    Path(rect),
                    with: .linearGradient(
                        Gradient(colors: [baseBlue, footViolet]),
                        startPoint: CGPoint(x: ox + 12 * s, y: oy + 7 * s),
                        endPoint: CGPoint(x: ox + 12 * s, y: oy + 22 * s)
                    )
                )
                let gx = 12.0 + 4.2 * cos(angle)
                let gy = 8.2 + 2.8 * sin(angle)
                layer.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(colors: [Color(hex: 0x34A853).opacity(0.92), .clear]),
                        center: CGPoint(x: ox + gx * s, y: oy + gy * s),
                        startRadius: 0.4 * s,
                        endRadius: 8.5 * s
                    )
                )
                let rx = 12.0 + 4.2 * cos(angle + 2.1)
                let ry = 8.2 + 2.8 * sin(angle + 2.1)
                layer.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(colors: [Color(hex: 0xEA4335).opacity(0.92), .clear]),
                        center: CGPoint(x: ox + rx * s, y: oy + ry * s),
                        startRadius: 0.4 * s,
                        endRadius: 8.2 * s
                    )
                )
                let yx = 12.0 + 3.6 * cos(angle + 4.2)
                let yy = 5.4 + 2.2 * sin(angle + 4.2)
                layer.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(colors: [Color(hex: 0xFBBC05).opacity(0.95), .clear]),
                        center: CGPoint(x: ox + yx * s, y: oy + yy * s),
                        startRadius: 0.3 * s,
                        endRadius: 6.8 * s
                    )
                )
            }
        }
    }
}

/// Official OpenAI Codex cloud-blossom emblem with rounded `>_` prompt inside.
/// Renders the signature periwinkle-to-cobalt gradient when active/hero, and
/// crisp monochrome silhouette with clean prompt knockout at rest.
private struct CodexCloudEmblem: View, Animatable {
    var progress: CGFloat
    let colorful: Bool
    let hero: Bool
    let tint: Color?
    @Environment(\.colorScheme) private var colorScheme

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            let ox = (canvasSize.width - 24.0 * s) * 0.5
            let oy = (canvasSize.height - 24.0 * s) * 0.5
            let cloud = Self.cloudPath(ox: ox, oy: oy, scale: s)

            if colorful && tint == nil {
                let top = colorScheme == .dark ? Color(hex: 0xB3BAFF) : Color(hex: 0xA2ACFD)
                let mid = colorScheme == .dark ? Color(hex: 0x7A88FC) : Color(hex: 0x6F7DF8)
                let bottom = colorScheme == .dark ? Color(hex: 0x5265F5) : Color(hex: 0x4154F0)
                context.fill(
                    cloud,
                    with: .linearGradient(
                        Gradient(colors: [top, mid, bottom]),
                        startPoint: CGPoint(x: ox + 10.5 * s, y: oy + 2.0 * s),
                        endPoint: CGPoint(x: ox + 13.5 * s, y: oy + 22.0 * s)
                    )
                )
            } else {
                let fill = tint ?? (colorScheme == .dark ? Color.white.opacity(0.76) : Color(hex: 0x52514E).opacity(0.88))
                context.fill(cloud, with: .color(fill))
            }

            let promptColor: Color = (colorful && tint == nil)
                ? .white
                : (colorScheme == .dark ? Color(hex: 0x1A1A1A) : Color.white)
            let stroke = StrokeStyle(
                lineWidth: max(1.25, (hero ? 2.15 : 2.05) * s),
                lineCap: .round,
                lineJoin: .round
            )
            let shift = 0.7 * progress
            var chevron = Path()
            chevron.move(to: CGPoint(x: ox + (7.5 + shift) * s, y: oy + 9.0 * s))
            chevron.addLine(to: CGPoint(x: ox + (10.55 + shift) * s, y: oy + 12.0 * s))
            chevron.addLine(to: CGPoint(x: ox + (7.5 + shift) * s, y: oy + 15.0 * s))
            context.stroke(chevron, with: .color(promptColor), style: stroke)

            var cursor = Path()
            cursor.move(to: CGPoint(x: ox + 12.25 * s, y: oy + 15.05 * s))
            cursor.addLine(to: CGPoint(x: ox + (16.45 + 0.35 * progress) * s, y: oy + 15.05 * s))
            context.stroke(cursor, with: .color(promptColor), style: stroke)
        }
    }

    static func cloudPath(ox: CGFloat, oy: CGFloat, scale s: CGFloat) -> Path {
        // 7-lobe puffy cloud-rosette matching the official OpenAI Codex icon.
        let lobes: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
            (11.3, 6.2, 4.55),
            (16.0, 8.1, 4.15),
            (17.95, 13.0, 4.25),
            (14.1, 17.55, 4.45),
            (8.4, 16.95, 4.25),
            (5.85, 11.95, 4.15),
            (7.45, 7.65, 3.85),
            (12.0, 12.1, 6.1)
        ]
        var path = Path()
        for lobe in lobes {
            let rect = CGRect(
                x: ox + (lobe.x - lobe.r) * s,
                y: oy + (lobe.y - lobe.r) * s,
                width: lobe.r * 2 * s,
                height: lobe.r * 2 * s
            )
            path.addEllipse(in: rect)
        }
        return path
    }
}

/// Sculpted Antigravity arch emblem matching the official smooth delta-arch silhouette.
/// Renders the luminous prism gradient when active or hero, and calm monochrome ink at rest.
private struct AntigravityEmblem: View, Animatable {
    var progress: CGFloat
    let colorful: Bool
    let hero: Bool
    let tint: Color?
    @Environment(\.colorScheme) private var colorScheme

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            let ox = (canvasSize.width - 24.0 * s) * 0.5
            let oy = (canvasSize.height - 24.0 * s) * 0.5 - (hero ? 0.9 : 0.6) * progress * s
            let arch = Self.archPath(ox: ox, oy: oy, scale: s)

            if colorful && tint == nil {
                context.drawLayer { layer in
                    layer.clip(to: arch)
                    let fullRect = CGRect(x: ox, y: oy, width: 24.0 * s, height: 24.0 * s)
                    let baseBlue = colorScheme == .dark ? Color(hex: 0x5B9BFF) : Color(hex: 0x3C82F6)
                    let footBlue = colorScheme == .dark ? Color(hex: 0x76B2FF) : Color(hex: 0x4EA1FF)
                    layer.fill(
                        Path(fullRect),
                        with: .linearGradient(
                            Gradient(colors: [baseBlue, footBlue]),
                            startPoint: CGPoint(x: ox + 12 * s, y: oy + 9 * s),
                            endPoint: CGPoint(x: ox + 12 * s, y: oy + 22 * s)
                        )
                    )
                    layer.fill(
                        Path(fullRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                Color(hex: colorScheme == .dark ? 0x4BD070 : 0x34A853).opacity(0.95),
                                Color(hex: 0x34A853).opacity(0.0)
                            ]),
                            center: CGPoint(x: ox + 7.9 * s, y: oy + 8.1 * s),
                            startRadius: 0.4 * s,
                            endRadius: 8.6 * s
                        )
                    )
                    layer.fill(
                        Path(fullRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                Color(hex: colorScheme == .dark ? 0xFF6455 : 0xEA4335).opacity(0.96),
                                Color(hex: 0xEA4335).opacity(0.0)
                            ]),
                            center: CGPoint(x: ox + 15.6 * s, y: oy + 7.8 * s),
                            startRadius: 0.5 * s,
                            endRadius: 8.2 * s
                        )
                    )
                    layer.fill(
                        Path(fullRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                Color(hex: colorScheme == .dark ? 0xFFD24C : 0xFBBC05).opacity(0.98),
                                Color(hex: 0xFBBC05).opacity(0.0)
                            ]),
                            center: CGPoint(x: ox + 11.4 * s, y: oy + 4.3 * s),
                            startRadius: 0.3 * s,
                            endRadius: 6.4 * s
                        )
                    )
                    layer.stroke(
                        arch,
                        with: .color(.white.opacity(colorScheme == .dark ? 0.16 : 0.12)),
                        lineWidth: max(0.5, 0.65 * s)
                    )
                }
            } else {
                let fill = tint ?? (colorScheme == .dark ? Color.white.opacity(0.78) : Color(hex: 0x52514E))
                context.fill(
                    arch,
                    with: .linearGradient(
                        Gradient(colors: [fill, fill.opacity(0.76)]),
                        startPoint: CGPoint(x: ox + 12 * s, y: oy + 2.5 * s),
                        endPoint: CGPoint(x: ox + 12 * s, y: oy + 21.5 * s)
                    )
                )
            }
        }
    }

    static func archPath(ox: CGFloat, oy: CGFloat, scale s: CGFloat) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        var p = Path()
        p.move(to: pt(12.0, 2.5))
        p.addCurve(to: pt(16.6, 13.4), control1: pt(14.55, 2.5), control2: pt(15.65, 9.2))
        p.addCurve(to: pt(20.7, 20.3), control1: pt(17.7, 17.3), control2: pt(19.65, 19.25))
        p.addCurve(to: pt(19.35, 21.35), control1: pt(21.25, 20.88), control2: pt(20.45, 21.65))
        p.addCurve(to: pt(12.0, 14.1), control1: pt(16.9, 20.55), control2: pt(15.05, 14.1))
        p.addCurve(to: pt(4.65, 21.35), control1: pt(8.95, 14.1), control2: pt(7.1, 20.55))
        p.addCurve(to: pt(3.3, 20.3), control1: pt(3.55, 21.65), control2: pt(2.75, 20.88))
        p.addCurve(to: pt(7.4, 13.4), control1: pt(4.35, 19.25), control2: pt(6.3, 17.3))
        p.addCurve(to: pt(12.0, 2.5), control1: pt(8.35, 9.2), control2: pt(9.45, 2.5))
        p.closeSubpath()
        return p
    }
}

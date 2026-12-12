import SwiftUI

/// Provider-aware peak reasoning visual theme:
/// - Plaude: warm terracotta-amber flame
/// - Codex: white-dragon frost-cobalt to champagne-gold aura
/// - Antigravity: Obsidian Prism deep-indigo to electric-violet starlight
enum EffortPeakTheme: Equatable {
    case plaude, codex, antigravity

    init(provider: CodeProvider) {
        switch provider {
        case .pi: self = .plaude
        case .codex: self = .codex
        case .antigravity: self = .antigravity
        }
    }

    var accentColor: Color {
        switch self {
        case .plaude: return Theme.clay
        case .codex: return Theme.adaptive(0x465AF4, 0x9CA6FC)
        case .antigravity: return Theme.adaptive(0x6D28D9, 0xC4B5FD)
        }
    }

    var gradientColors: [Color] {
        switch self {
        case .plaude:
            return [Theme.clay, Color(hex: 0xE88B50), Color(hex: 0xF5B56D), Theme.activity]
        case .codex:
            return [Color(hex: 0x3242C8), Color(hex: 0x576BF6), Color(hex: 0x99A4FE), Color(hex: 0xE7E9FF)]
        case .antigravity:
            return [Color(hex: 0x2F197C), Color(hex: 0x6D28D9), Color(hex: 0x9F48F6), Color(hex: 0xE1AEFF)]
        }
    }

    var glowColor: Color {
        switch self {
        case .plaude: return Theme.clay
        case .codex: return Color(hex: 0x6375F8)
        case .antigravity: return Color(hex: 0x8B5CF6)
        }
    }

    var trackFillColor: Color {
        switch self {
        case .plaude: return Theme.quiet.opacity(0.24)
        case .codex: return Color(hex: 0x576BF6).opacity(0.28)
        case .antigravity: return Color(hex: 0x7C3AED).opacity(0.28)
        }
    }

    var particleTint: Color {
        switch self {
        case .plaude: return .white
        case .codex: return Color(hex: 0xF5FBFF)
        case .antigravity: return Color(hex: 0xF5EEFF)
        }
    }
}

/// Provider-themed peak glow at the highest reasoning level. The control keeps the
/// same geometry, hit area and keyboard behavior across Pi, Codex, and Antigravity.
struct EffortTrack: View {
    let value: Double
    var count = 8
    var dragging = false
    var highlightsPeak = true
    var theme: EffortPeakTheme = .plaude
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    private var steps: Int { max(2, count) }
    private var maxIndex: Double { Double(steps - 1) }
    private var clamped: Double { min(maxIndex, max(0, value.isFinite ? value : 0)) }
    private var selected: Int { Int(clamped.rounded()) }
    private var ultimate: Bool { highlightsPeak && selected == steps - 1 }

    var body: some View {
        GeometryReader { geometry in
            let travel = max(1, geometry.size.width - 16)
            let progress = clamped / maxIndex
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.hover)
                if ultimate {
                    PeakEffortLight(theme: theme)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .shadow(color: theme.glowColor.opacity(theme == .antigravity ? 0.42 : 0.28), radius: theme == .antigravity ? 9 : 7, y: 1)
                        .transition(.opacity)
                } else {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.trackFillColor)
                        .frame(width: 8 + travel * progress)
                }
                ForEach(0..<steps, id: \.self) { index in
                    let active = selected == index
                    Circle()
                        .fill(ultimate ? .white.opacity(active ? 1 : 0.55) : Theme.quiet.opacity(active ? 0.85 : 0.48))
                        .frame(width: active ? 4 : 3, height: active ? 4 : 3)
                        .offset(x: 8 - (active ? 2 : 1.5) + travel * Double(index) / maxIndex)
                }
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(ultimate ? Color.white : Theme.surface)
                    .frame(width: 18, height: 20)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(ultimate ? theme.glowColor.opacity(0.45) : Theme.border.opacity(dragging ? 0.9 : 0.6), lineWidth: 0.6)
                    )
                    .shadow(color: (ultimate ? theme.glowColor : .black).opacity(dragging ? 0.35 : (ultimate ? 0.45 : 0.12)), radius: ultimate ? 5 : (dragging ? 3 : 2), y: ultimate ? 0 : 1)
                    .scaleEffect(dragging && !reduceMotion ? 1.06 : 1)
                    .offset(x: max(0, min(geometry.size.width - 18, travel * progress)))
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: ultimate)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: dragging)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: theme)
        }
        .accessibilityHidden(true)
    }
}

private struct PeakEffortLight: View {
    let theme: EffortPeakTheme
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { time in
            let phase = reduceMotion ? 0 : time.date.timeIntervalSinceReferenceDate
            ZStack {
                LinearGradient(colors: theme.gradientColors, startPoint: .leading, endPoint: .trailing)
                GeometryReader { geometry in
                    LinearGradient(colors: [.clear, .white.opacity(theme == .antigravity ? 0.28 : 0.22), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: geometry.size.width * 0.48)
                        .offset(x: geometry.size.width * (phase.truncatingRemainder(dividingBy: 3.4) / 3.4 * 1.7 - 0.5))
                }
                Canvas { context, size in
                    let count = theme == .antigravity ? 24 : 20
                    for index in 0..<count {
                        let seed = Double(index)
                        let x = (seed * 0.61803398875 + phase * (theme == .antigravity ? 0.042 : 0.035)).truncatingRemainder(dividingBy: 1) * size.width
                        let y = 3.5 + (sin(seed * 2.3 + phase * 0.65) * 0.5 + 0.5) * max(1, size.height - 7)
                        let opacity = 0.28 + 0.65 * (sin(phase * 1.9 + seed * 1.4) * 0.5 + 0.5)
                        if index % 4 == 0 {
                            // Crisp 4-point starlight sparkle matching Obsidian Prism / dragon shimmer
                            let arm: CGFloat = theme == .antigravity ? 2.4 : 1.9
                            var star = Path()
                            star.move(to: CGPoint(x: x, y: y - arm))
                            star.addQuadCurve(to: CGPoint(x: x + arm, y: y), control: CGPoint(x: x, y: y))
                            star.addQuadCurve(to: CGPoint(x: x, y: y + arm), control: CGPoint(x: x, y: y))
                            star.addQuadCurve(to: CGPoint(x: x - arm, y: y), control: CGPoint(x: x, y: y))
                            star.addQuadCurve(to: CGPoint(x: x, y: y - arm), control: CGPoint(x: x, y: y))
                            star.closeSubpath()
                            context.fill(star, with: .color(theme.particleTint.opacity(opacity)))
                        } else if index % 5 == 0 {
                            // Crisp pixel square mote
                            let side: CGFloat = 1.8
                            context.fill(Path(CGRect(x: x - side * 0.5, y: y - side * 0.5, width: side, height: side)), with: .color(theme.particleTint.opacity(opacity * 0.9)))
                        } else {
                            let radius: CGFloat = index % 3 == 0 ? 1.1 : 0.75
                            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(theme.particleTint.opacity(opacity * 0.8)))
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

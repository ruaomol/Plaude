import SwiftUI

/// Keep Text's shaping, ligatures, line breaks and accessibility. The renderer
/// moves its laid-out glyph slices locally; it never changes the ink or font.
struct HomeGreetingText: View {
    let text: String
    let font: Font
    var tracking: CGFloat = 0
    var maximumLines: Int? = 2
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var pointer = CGPoint.zero
    @ViewState private var strength: CGFloat = 0

    private var title: some View {
        Text(text).font(font).tracking(tracking).foregroundStyle(Theme.text)
            .lineLimit(maximumLines).fixedSize(horizontal: false, vertical: true)
    }
    var body: some View {
        Group {
            if #available(macOS 15, *) {
                title.textRenderer(HomeGreetingSweep(pointer: pointer, strength: reduced ? 0 : strength))
            } else {
                title.offset(y: reduced ? 0 : -1.2 * strength)
            }
        }
        .contentShape(Rectangle()).accessibilityAddTraits(.isHeader)
        .onContinuousHover { phase in
            guard !reduced else { return }
            switch phase {
            case .active(let point):
                if strength == 0 {
                    pointer = point
                    withAnimation(HomeSweepMotion.enter) { strength = 1 }
                } else {
                    withAnimation(HomeSweepMotion.follow) { pointer = point }
                }
            case .ended:
                withAnimation(HomeSweepMotion.exit) { strength = 0 }
            }
        }
        .onChange(of: reduced) { _, value in if value { strength = 0 } }
    }
}

/// A compact, smooth crest, shared by lettering and the activity grid. There
/// is no idle animation, recoloring, glow, blur or layout reflow.
enum HomeSweepMotion {
    static let enter = Animation.spring(response: 0.28, dampingFraction: 0.9)
    static let follow = Animation.interactiveSpring(response: 0.18, dampingFraction: 1)
    static let exit = Animation.spring(response: 0.42, dampingFraction: 0.9)
    static func lift(at point: CGPoint, pointer: CGPoint, radius: CGFloat, height: CGFloat, strength: CGFloat) -> CGFloat {
        let distance = hypot((point.x - pointer.x) / radius, (point.y - pointer.y) / (radius * 0.75))
        let proximity = max(0, 1 - distance)
        return height * max(0, min(1, strength)) * proximity * proximity * (3 - 2 * proximity)
    }
}

@available(macOS 15, *)
private struct HomeGreetingSweep: TextRenderer {
    var pointer: CGPoint
    var strength: CGFloat
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(strength, .init(pointer.x, pointer.y)) }
        set { strength = newValue.first; pointer = .init(x: newValue.second.first, y: newValue.second.second) }
    }
    var displayPadding: EdgeInsets { EdgeInsets(top: 3, leading: 0, bottom: 1, trailing: 0) }
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            if strength < 0.001 { context.draw(line); continue }
            for run in line {
                for glyph in run {
                    let bounds = glyph.typographicBounds.rect
                    let lift = HomeSweepMotion.lift(at: .init(x: bounds.midX, y: bounds.midY), pointer: pointer,
                        radius: max(42, bounds.height * 1.9), height: min(2.4, bounds.height * 0.065), strength: strength)
                    var drawing = context
                    drawing.translateBy(x: 0, y: -lift)
                    drawing.draw(glyph, options: .disablesSubpixelQuantization)
                }
            }
        }
    }
}

/// Small spatial feedback for metrics, tabs and model rows. Only the drawing
/// rises; the layout and pointer target stay in place. Existing colors remain.
struct HomeHoverSurface: ViewModifier {
    var radius: CGFloat = 5
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hovered = false
    func body(content: Content) -> some View {
        content.offset(y: hovered && enabled && !reduced ? -1.1 : 0)
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .onHover { hovered = $0 }
            .animation(reduced ? nil : hovered ? HomeSweepMotion.enter : HomeSweepMotion.exit, value: hovered)
    }
}

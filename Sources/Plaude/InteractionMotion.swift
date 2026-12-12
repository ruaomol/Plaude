import SwiftUI

/// A small shared vocabulary; streamed text and native editing have no implicit
/// animation transaction. Pointer feedback is faster than navigation and panels.
enum AppMotion {
    static let hover = Animation.easeOut(duration: 0.06)
    static let press = Animation.snappy(duration: 0.18, extraBounce: 0)
    static let panel = Animation.smooth(duration: 0.24)
    /// Shared with Bot's measured layout changes. Retargeting keeps velocity.
    static let layout = Animation.spring(response: 0.42, dampingFraction: 0.88)
    static let state = Animation.easeOut(duration: 0.18)
    static let navigation = Animation.spring(response: 0.30, dampingFraction: 0.90)
    /// List reflow only. Account and submenu popups do not use this curve.
    static let menu = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.12)
    /// Original popup open: 200ms ease-out, scale 0.95 to 1, opacity 0 to 1, origin at the trigger.
    static let popup = Animation.easeOut(duration: 0.2)
    static let page = AnyTransition.opacity.combined(with: .offset(y: 5))
    static func detail(reduced: Bool, forward: Bool = true) -> AnyTransition {
        reduced ? .identity : .asymmetric(
            insertion: .opacity.combined(with: .offset(y: forward ? 6 : -4))
                .animation(.timingCurve(0.22, 0.75, 0.25, 1, duration: 0.22).delay(0.03)),
            removal: .opacity.combined(with: .offset(y: forward ? -3 : 4))
                .animation(.easeOut(duration: 0.09)))
    }
    static func sidePanel(reduced: Bool) -> AnyTransition {
        reduced ? .identity : .opacity.combined(with: .offset(x: 10))
    }
    static func workspaceTransition(reduced: Bool) -> AnyTransition {
        // Fast departure clears the old workspace before the incoming mode
        // settles, avoiding double-exposure ghosting across Chat / Code / Bot.
        guard !reduced else { return .identity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 5)).combined(with: .scale(scale: 0.994))
                .animation(.timingCurve(0.22, 0.75, 0.25, 1, duration: 0.22).delay(0.05)),
            removal: .opacity.combined(with: .offset(y: -3))
                .animation(.easeOut(duration: 0.09))
        )
    }
    static func menuTransition(anchor: UnitPoint, reduced: Bool) -> AnyTransition {
        reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.95, anchor: anchor))
    }
}

/// Mount on first use, then keep the actual panel and its editors/scroll state.
/// Leading alignment inside a trailing-anchored container makes the panel glide
/// smoothly in from and out toward the right edge, rather than collapsing inward.
struct RetainedSidePanel<Content: View>: View {
    let presented: Bool
    let width: CGFloat
    var trailingInset: CGFloat = 0
    @ViewBuilder var content: () -> Content
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var visited = false
    private var totalWidth: CGFloat { width + trailingInset }
    var body: some View {
        ZStack(alignment: .leading) {
            if presented || visited {
                content()
                    .frame(width: width)
                    .padding(.trailing, trailingInset)
                    .opacity(presented ? 1 : 0)
            }
        }
        .frame(width: presented ? totalWidth : 0, alignment: .leading)
        .clipped()
        .allowsHitTesting(presented)
        .accessibilityHidden(!presented)
        .animation(reduced ? nil : AppMotion.layout, value: presented)
        .animation(reduced ? nil : AppMotion.layout, value: totalWidth)
        .onAppear { if presented { visited = true } }
        .onChange(of: presented) { _, open in if open { visited = true } }
    }
}

/// The departing surface is visual only, including during rapid navigation.
/// Its captured destination stays fixed while the store moves to the new one.
struct WorkspacePageInteraction: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let mode: WorkspaceMode
    let page: SidebarPage
    private var current: Bool { store.mode == mode && store.page == page }
    func body(content: Content) -> some View {
        content.allowsHitTesting(current).accessibilityHidden(!current)
    }
}

/// Read the live selection during an exit rather than a captured Boolean.
/// Outgoing settings/catalog pages become inert before their visual fade ends.
struct SelectionPageInteraction<Value: Equatable>: ViewModifier {
    @Binding var selection: Value
    let destination: Value
    func body(content: Content) -> some View {
        content.allowsHitTesting(selection == destination).accessibilityHidden(selection != destination)
    }
}

struct MotionFeedback: ViewModifier {
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    let pressed: Bool
    let hovered: Bool
    var scale: CGFloat = 0.98
    func body(content: Content) -> some View {
        content.modifier(ReferenceControlFeedback(pressed:pressed))
    }
}

/// Neutral feedback for controls that already draw their own surfaces.
struct MotionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ReferenceButtonStyle().makeBody(configuration:configuration)
    }
}

/// Applied to the panel surface, not its full-window dismissal hit area.
struct PopupEntrance: ViewModifier {
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var entered = false
    var anchor: UnitPoint = .bottomTrailing
    func body(content: Content) -> some View {
        content.opacity(entered ? 1 : 0)
            .scaleEffect(entered || reduced ? 1 : 0.975, anchor: anchor)
            .offset(y: entered || reduced ? 0 : 4)
            .onAppear { withAnimation(reduced ? .easeOut(duration: 0.12) : AppMotion.panel) { entered = true } }
    }
}

/// CDS animate-popover-in: 200ms ease-out, scale .95. Applied inside placement.
struct MenuSnapEntrance: ViewModifier {
    var anchor: UnitPoint = .bottomTrailing
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var shown = false
    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduced ? 1 : 0.95, anchor: anchor)
            .opacity(shown || reduced ? 1 : 0)
            .onAppear { withAnimation(reduced ? nil : AppMotion.popup) { shown = true } }
    }
}

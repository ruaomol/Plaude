import SwiftUI
import PiKit

/// Measures during layout instead of feeding height through PreferenceKey state.
/// Expansion and viewport changes reposition in the same layout pass.
private struct MeasuringPopoverKey: EnvironmentKey { static var defaultValue = false }
extension EnvironmentValues {
    var measuringPopover: Bool { get { self[MeasuringPopoverKey.self] } set { self[MeasuringPopoverKey.self] = newValue } }
}
struct AnchoredPopoverSurface<Content: View>: View {
    let anchor: CGRect
    var width: CGFloat = 360
    var radius: CGFloat = 10
    var beside = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        AnchoredPopoverLayout(anchor: anchor, width: width, beside: beside) {
            content().environment(\.measuringPopover, true).fixedSize(horizontal: false, vertical: true).hidden().accessibilityHidden(true).allowsHitTesting(false)
            ScrollView { content().fixedSize(horizontal: false, vertical: true) }
                .scrollBounceBehavior(.basedOnSize).scrollIndicators(.automatic)
                .background(RoundedRectangle(cornerRadius: radius).fill(Theme.surface))
                .clipShape(RoundedRectangle(cornerRadius: radius))
                // CDS popover: 1px 10% ring, then 0 2px 6px / 0 8px 24px. Not a tight drop shadow.
                .overlay(RoundedRectangle(cornerRadius: radius).stroke(Theme.text.opacity(0.10), lineWidth: 1))
                .shadow(color: .black.opacity(0.08), radius: 3, y: 2)
                .shadow(color: .black.opacity(0.12), radius: 12, y: 8)
                // Animate the card, never the full-window positioning Layout.
                .modifier(MenuSnapEntrance(anchor: beside ? .leading : .bottomTrailing))
        }
    }
}
private struct AnchoredPopoverLayout: Layout {
    let anchor: CGRect
    let width: CGFloat
    let beside: Bool
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let measuredWidth = min(width, max(1, bounds.width - 32))
        let ideal = subviews[0].sizeThatFits(ProposedViewSize(width: measuredWidth, height: nil))
        let measured = CGSize(width: measuredWidth, height: ideal.height)
        let rect = beside ? PopoverGeometry.sideFrame(window: bounds.size, anchor: anchor, ideal: measured) : PopoverGeometry.frame(window: bounds.size, anchor: anchor, ideal: measured)
        // The measure is hidden from hit testing and accessibility. Only the visible
        // scroll surface participates in hit testing and accessibility.
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: measuredWidth, height: ideal.height))
        subviews[1].place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY), anchor: .topLeading, proposal: ProposedViewSize(rect.size))
    }
}

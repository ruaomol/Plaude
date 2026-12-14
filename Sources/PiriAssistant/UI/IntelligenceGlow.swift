import SwiftUI

extension Color {
    static let assistantClay = Color(hex: 0xD97757)
}

extension View {
    @ViewBuilder func piriScrollEdges() -> some View {
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.soft, for: .vertical) }
        else { self }
    }

    func piriPaper<S: InsettableShape>(in shape: S) -> some View {
        modifier(CuetPaperSurfaceModifier(shape: shape))
    }

    func piriNativeGlassCard(cornerRadius: CGFloat = 24, interactive: Bool = false) -> some View {
        piriPaper(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    func piriNativeGlassCapsule(interactive: Bool = false) -> some View {
        piriPaper(in: Capsule(style: .continuous))
    }

    func piriNativeGlassCircle(interactive: Bool = false) -> some View {
        piriPaper(in: Circle())
    }
}

private struct CuetPaperSurfaceModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let border = contrast == .increased ? palette.inkSecondary.opacity(0.42) : palette.controlBorder
        content
            .background(palette.raised, in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: 0.75).allowsHitTesting(false))
            .shadow(color: .black.opacity(palette.isDark ? 0.28 : 0.08), radius: 7, y: 3)
    }
}

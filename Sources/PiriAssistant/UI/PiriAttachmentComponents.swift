import AppKit
import SwiftUI
import UniformTypeIdentifiers


struct PiriChatPalette: Equatable {
    let dark: Bool
    var frosted: Bool = false
    var accent: Color { .assistantClay }
    var textShadowOpacity: Double { dark ? (frosted ? 0.08 : 0.22) : 0 }
}

struct PiriWorkspaceComposerAction: View {
    enum Kind { case send, stop }

    let kind: Kind
    let isDark: Bool
    let action: () -> Void

    var body: some View {
        let stop = kind == .stop
        let palette = CuetPalette.resolve(isDark: isDark)
        return Button(action: action) {
            Image(systemName: stop ? "stop.fill" : "arrow.up")
                .font(.system(size: stop ? 10 : 12, weight: .semibold))
                .foregroundStyle(palette.primaryPillInk)
                .frame(width: 28, height: 28)
                .background(palette.primaryPillFill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
        .help(stop ? "停止生成（Esc）" : "发送（Return）")
        .accessibilityLabel(stop ? "停止生成" : "发送")
    }
}

private struct PiriWorkspaceFloatingLensModifier<S: InsettableShape>: ViewModifier, Animatable {
    let shape: S
    let isDark: Bool
    var frost: CGFloat
    let hovered: Bool
    let interactive: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var animatableData: CGFloat {
        get { frost }
        set { frost = newValue }
    }

    func body(content: Content) -> some View {
        let palette = CuetPalette.resolve(isDark: isDark)
        let fill = hovered ? palette.selected : palette.raised
        let border = contrast == .increased ? palette.inkSecondary.opacity(0.42) : palette.controlBorder

        content
            .background {
                shape.fill(fill)
                    .overlay(shape.strokeBorder(border, lineWidth: 0.75))
                    .shadow(color: Color(hex: 0x141413).opacity(isDark ? 0.24 : 0.065), radius: 6, y: 2)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    /// Adaptive floating lens for workspace header buttons, composer island, and scroll controls.
    /// Smoothly morphs between refractive Clear Liquid Glass and soft satin frosted islands in lockstep with the shell.
    func piriWorkspaceFloatingLens<S: InsettableShape>(
        in shape: S,
        isDark: Bool,
        frost: CGFloat = 0,
        hovered: Bool = false,
        interactive: Bool = false
    ) -> some View {
        modifier(
            PiriWorkspaceFloatingLensModifier(
                shape: shape,
                isDark: isDark,
                frost: frost,
                hovered: hovered,
                interactive: interactive
            )
        )
    }

    /// Warm Duet inset surface harmonized with `piriReplyInset`.
    func piriGlassInsetSurface(cornerRadius: CGFloat = 16, isDark: Bool, emphasized: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let palette = CuetPalette.resolve(isDark: isDark)
        return self
            .background {
                shape.fill(emphasized ? palette.selected : palette.card)
                    .overlay(shape.strokeBorder(emphasized ? palette.controlBorder : palette.hairline, lineWidth: 0.75))
                    .shadow(color: Color(hex: 0x141413).opacity(isDark ? 0.14 : 0.04), radius: 3, y: 1.5)
                    .allowsHitTesting(false)
            }
    }
}
struct PiriWorkspaceReplyError: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.danger)
                .padding(.top, 2)
            Text(text)
                .font(CuetFont.sans(13.5))
                .lineSpacing(3.5)
                .foregroundStyle(palette.inkSecondary)
                .plaudeSelectableText()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .piriReplyInset(cornerRadius: 14)
    }
}

struct PiriWorkspaceReplyBody: View {
    let reply: PiriReplyLinks
    let palette: PiriChatPalette
    var checkedTasks: [Int: Bool] = [:]
    var revealsTail = false
    var onToggleTask: ((Int, Bool) -> Void)? = nil
    var onCopy: (Bool) -> Void = { _ in }

    var body: some View {
        PiriChatComponents(reply: reply, checkedTasks: checkedTasks, revealsTail: revealsTail,
                           onToggleTask: onToggleTask, onCopy: onCopy)
            .piriLegibilityShadow(opacity: palette.textShadowOpacity * 0.68, radius: 1.6, y: 0.5)
    }
}

struct PiriMessageIconButton: View {
    let symbol: String
    let title: String
    var isActive = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovered = false

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? palette.clayDeep : (hovered ? palette.ink : palette.inkMuted))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .symbolEffect(.variableColor.iterative, isActive: isActive && !reduceMotion)
                .frame(width: 27, height: 27)
                .background(
                    isActive
                        ? palette.clay.opacity(palette.isDark ? 0.20 : 0.14)
                        : (hovered ? palette.selected : .clear),
                    in: Circle()
                )
                .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
        .onHover { over in
            withAnimation(reduceMotion ? nil : CuetMotion.hover) { hovered = over }
        }
        .help(title)
        .accessibilityLabel(title)
    }
}

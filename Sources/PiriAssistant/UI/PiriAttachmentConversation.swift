import SwiftUI

/// Clean, airy Apple Siri reading stage for the active attachment turn inside the floating Liquid Glass card.
@MainActor
struct PiriAttachmentActionResult: View {
    @ObservedObject var model: PiriAttachmentPreviewSession
    let turnIndex: Int
    let palette: PiriChatPalette
    let onApply: (UUID) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if model.turns.indices.contains(turnIndex) {
            let turn = model.turns[turnIndex]
            VStack(alignment: .leading, spacing: 8) {
                let cuet = CuetPalette.resolve(isDark: palette.dark)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(cuet.clay.opacity(0.7))
                        .frame(width: 2, height: 11)
                        .offset(y: 1)
                    Text(turn.prompt)
                        .font(CuetFont.sans(12.5, weight: .medium))
                        .foregroundStyle(cuet.inkSecondary)
                        .lineLimit(2)
                        .plaudeSelectableText()
                }
                .padding(.horizontal, 2)

                CuetReplyScroll(turn: turn.id) {
                    VStack(alignment: .leading, spacing: 8) {
                        response(turn)
                    }
                    .padding(.horizontal, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .piriScrollEdges()
                .frame(minHeight: 48, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func response(_ turn: PiriAttachmentPreviewSession.Turn) -> some View {
        switch turn.state {
        case .waiting:
            CuetTypingDots()
                .padding(.vertical, 2)
                .transition(.cuetBubbleArrival(anchor: .bottomLeading, reduceMotion: reduceMotion))
        case .streaming(let text):
            answer(text, revealsTail: true)
        case .answer(let text):
            VStack(alignment: .leading, spacing: 8) {
                answer(text)
                HStack {
                    Spacer(minLength: 4)
                    PiriReplyCopyButton(text: text, label: "拷贝回答", showsTitle: true)
                }
            }
        case .replacement(let text):
            proposedText(text, label: "建议修改", symbol: "wand.and.stars", applied: false) {
                if model.canApply(turn.id) {
                    Button {
                        onApply(turn.id)
                    } label: {
                        Text("应用")
                            .font(CuetFont.sans(11.5, weight: .semibold))
                            .padding(.horizontal, 12)
                            .frame(height: 25)
                    }
                    .buttonStyle(CuetPillButtonStyle(primary: true, isDark: palette.dark))
                }
            }
        case .applied(let text):
            proposedText(text, label: "已应用到草稿", symbol: "checkmark.circle.fill", applied: true) {
                EmptyView()
            }
        case .failed(let error):
            VStack(alignment: .leading, spacing: 6) {
                PiriWorkspaceReplyError(text: error)
                retry(turn)
            }
        case .stopped(let partial):
            VStack(alignment: .leading, spacing: 6) {
                if !partial.isEmpty { answer(partial) }
                HStack(spacing: 6) {
                    Text("已停止")
                        .font(CuetFont.sans(11.5, weight: .medium))
                        .foregroundStyle(CuetPalette.resolve(isDark: palette.dark).inkMuted)
                    retry(turn)
                }
            }
        }
    }

    private func answer(_ text: String, revealsTail: Bool = false) -> some View {
        PiriWorkspaceReplyBody(
            reply: PiriReplyLinks(text: text),
            palette: palette,
            revealsTail: revealsTail,
            onCopy: { succeeded in model.playCue(succeeded ? .copy : .failure, scale: 0.85) }
        )
        .fixedSize(horizontal: false, vertical: true)
    }

    private func proposedText<Trailing: View>(
        _ text: String,
        label: String,
        symbol: String,
        applied: Bool,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        let cuet = CuetPalette.resolve(isDark: palette.dark)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ZStack {
                    CuetConfirmationRipple(trigger: applied, color: cuet.positive)
                        .frame(width: 18, height: 18)
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(applied ? cuet.positive : cuet.inkMuted)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
                Text(label)
                    .font(CuetFont.sans(11.5, weight: .semibold))
                    .foregroundStyle(applied ? cuet.positive : cuet.ink)
                Spacer(minLength: 4)
                trailing()
            }
            Text(verbatim: text.isEmpty ? "删除所选内容" : text)
                .font(model.attachment.kind == .code ? CuetFont.mono(12.5) : CuetFont.sans(13))
                .foregroundStyle(cuet.ink)
                .lineSpacing(3.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .plaudeSelectableText()
        }
        .padding(11)
        .piriReplyInset(cornerRadius: 15)
    }

    @ViewBuilder
    private func retry(_ turn: PiriAttachmentPreviewSession.Turn) -> some View {
        if model.canRetry(turn.id) {
            PiriMessageIconButton(symbol: "arrow.clockwise", title: "重试") {
                model.playCue(.messageTap, scale: 0.54)
                model.retry(turn.id)
            }
        }
    }
}

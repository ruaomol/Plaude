import SwiftUI

@MainActor struct ClawdCallSelectionQuoteView: View {
    @ObservedObject var call: ClawdCallController
    @ObservedObject private var skinState = ClawdProviderSkinState.shared

    var body: some View {
        if !call.screenSelectionQuote.isEmpty {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 1).fill(skinState.active.bubbleAccent).frame(width: 2, height: 20)
                    .accessibilityHidden(true)
                Text(call.screenSelectionQuote)
                    .font(Theme.sans(11)).foregroundStyle(Theme.secondary).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("clawd.annotation.quote")
                Button(action: call.removeScreenSelectionQuote) {
                    CDSIcon(symbol: "X", size: 10).frame(width: 24, height: 24)
                }.buttonStyle(CallPaperButton())
                    .help(InterfaceLanguage.text("移除引用"))
                    .accessibilityLabel(InterfaceLanguage.text("移除引用"))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .callPaper(radius: 12, fill: CallPaper.page, lifted: false)
        }
    }
}

@MainActor struct ClawdCallSelectionTranslationView: View {
    @ObservedObject var call: ClawdCallController

    var body: some View {
        if let translation = call.screenSelectionTranslation {
            ClawdSelectionResult(translation: translation, dismiss: call.dismissScreenSelectionTranslation)
        }
    }
}

/// A translation is scoped to its original call. The running text updates
/// without remounting the scroll view or replaying an entrance on every delta.
struct ClawdSelectionResult: View {
    let translation: ClawdTranslation
    let dismiss: () -> Void
    @Environment(\.plaudeReduceMotion) private var reduced

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                CDSIcon(symbol: "Globe", size: 14).accessibilityHidden(true)
                Text(InterfaceLanguage.text("翻译")).font(Theme.sans(11.5, weight: .medium))
                if translation.running {
                    if reduced { Text(verbatim: "…").font(Theme.sans(12)).frame(width: 15, height: 15) }
                    else { ProgressView().controlSize(.small).frame(width: 15, height: 15) }
                }
                Spacer(minLength: 0)
                Button(action: dismiss) {
                    CDSIcon(symbol: "X", size: 11).frame(width: 24, height: 24)
                }
                .buttonStyle(CallPaperButton())
                .accessibilityLabel(InterfaceLanguage.text(translation.running ? "停止翻译" : "关闭"))
            }.foregroundStyle(Theme.secondary)
            if let error = translation.error {
                Text(InterfaceLanguage.text(error)).font(Theme.sans(11.5)).foregroundStyle(Theme.secondary)
            } else if !translation.text.isEmpty {
                ViewThatFits(in: .vertical) {
                    result.fixedSize(horizontal: false, vertical: true)
                    ScrollView(.vertical) { result }.frame(maxHeight: 78)
                }.frame(maxHeight: 82, alignment: .topLeading)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .callPaper(radius: 14, fill: CallPaper.raised, lifted: false)
        .accessibilityIdentifier("clawd.selection.translation")
    }

    private var result: some View {
        Text(translation.text).font(Theme.sans(12.5)).lineSpacing(2)
            .foregroundStyle(Theme.text).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

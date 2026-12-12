import SwiftUI

/// Preserve the sidebar's normal dismissal and focus route without a pairing client.
struct MobileLANPairingSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @FocusState private var closeFocused: Bool
    let maximumHeight: CGFloat

    private var status: String {
        switch store.interfaceLocale {
        case "en-US": "Coming soon"
        case "ja-JP": "近日公開"
        default: "敬请期待"
        }
    }

    var body: some View {
        let title = InterfaceLanguage.text("手机远程", locale: store.interfaceLocale)
        let close = InterfaceLanguage.text("关闭", locale: store.interfaceLocale)
        VStack(spacing: 6) {
            CallDuetInk(activity: .listening, reduced: reduced || systemReduced)
                .frame(width: 94, height: 66)
            Text(title).font(Theme.serif(22)).foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text(status).font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                .accessibilityIdentifier("mobileLAN.status")
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20).padding(.top, 23).padding(.bottom, 29)
        .frame(maxWidth: 288, maxHeight: min(maximumHeight, 180))
        .background {
            RoundedRectangle(cornerRadius: 20).fill(CallPaper.card)
                .shadow(color: .black.opacity(0.12), radius: 22, y: 7)
        }
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(CallPaper.outline, lineWidth: 0.5) }
        .overlay(alignment: .topTrailing) {
            Button { store.dismissMobileRemote() } label: {
                CDSIcon(symbol: "X", size: 15).frame(width: 34, height: 34)
            }
            .buttonStyle(ReferenceButtonStyle(radius: 10))
            .foregroundStyle(Theme.secondary)
            .help(close)
            .accessibilityLabel(close)
            .accessibilityIdentifier("mobileLAN.close")
            .focused($closeFocused)
            .padding(9)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("mobileLAN.sheet")
        .onAppear { closeFocused = true }
    }
}

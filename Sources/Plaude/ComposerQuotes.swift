import SwiftUI
import PiKit

struct ComposerQuotes: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        if !store.composerQuotes.isEmpty {
            VStack(spacing: 6) {
                ForEach(store.composerQuotes) { quote in
                    HStack(alignment: .top, spacing: 9) {
                        CDSIcon(symbol: "Quote", size: 15).foregroundStyle(Theme.quiet).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(InterfaceLanguage.text(quote.source)).font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                            Text(quote.text).font(Theme.sans(13)).foregroundStyle(Theme.secondary).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button { store.removeComposerQuote(quote.id) } label: { CDSIcon(symbol: "X", size: 12).frame(width: 20, height: 20) }
                            .buttonStyle(MotionButtonStyle()).accessibilityLabel(InterfaceLanguage.text("移除引用"))
                    }.padding(9).background(Theme.hover, in: RoundedRectangle(cornerRadius: 8))
                }
            }.padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
        }
    }
}

extension AppStore {
    var composerQuoteKey: String {
        if let room = botRoomID { return "room:" + profile + ":" + room }
        return sessionID ?? ["pending", profile, mode.rawValue, pendingComposerRevision].joined(separator: ":")
    }
    var composerQuotes: [SelectionQuote] { quoteDrafts[composerQuoteKey] }
    @discardableResult func addComposerQuote(_ text: String, source: String) -> Bool {
        guard quoteDrafts.add(text, source: source, session: composerQuoteKey) else { return false }
        composerFocusRevision += 1
        playInterfaceCue(.shared)
        return true
    }
    func removeComposerQuote(_ id: UUID) {
        quoteDrafts.remove(id, session: composerQuoteKey)
        playInterfaceCue(.attachmentRemove)
    }
}

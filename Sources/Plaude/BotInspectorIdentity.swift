import SwiftUI
import PiKit

struct BotInspectorIdentity: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var editing: BotInspectorEditingState
    let bot: BotCoworker
    init(bot: BotCoworker, editing: BotInspectorEditingState) { self.bot = bot; self.editing = editing }
    private var active: Bool { editing.owns(store.profile, bot.id) && store.botInspectedCoworker?.id == bot.id && store.botInspectorVisible && store.mode == .bot && store.page == .conversation }
    var body: some View {
        let owner = store.profile, token = editing.token
        VStack(spacing: 4) {
            BotAppearanceButton(
                shape: Binding(get: { editing.owns(owner, bot.id) ? editing.shape : bot.avatarShape }, set: { value in guard active, editing.token == token else { return }; editing.shape = value; store.queueBotInspectorAppearance(bot, token: token) }),
                presented: $editing.appearancePresented, size: 96, state: store.botAvatarState(bot), ambient: true, enabled: active && !store.botWorking && !bot.clearing,
                resetShape: editing.paletteResetShape,
                context: owner + "|" + bot.id, isActive: { store.profile == owner && active }, onPresent: { editing.beginPalette() },
                pickerArrow: .bottom, pickerCompact: false, pickerSize: .init(width: 360, height: 278))
                .accessibilityIdentifier("bot.inspector.appearance")
            Text(bot.name).font(Theme.sans(18, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center).contentTransition(.opacity)
            if let error = editing.appearanceError, editing.owns(owner, bot.id) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(error).font(Theme.sans(10)).foregroundStyle(Theme.clay).lineLimit(2)
                    Button("重试") { Task { await store.retryBotInspectorAppearance(bot) } }.font(Theme.sans(11)).buttonStyle(ReferenceButtonStyle()).disabled(editing.appearanceSaving)
                }.padding(.horizontal, 14)
            }
        }.frame(maxWidth: .infinity)
            .onChange(of: bot.revision) { _, _ in if store.botInspectorVisible,store.botInspectedCoworker?.id==bot.id { editing.bind(owner: owner, bot: bot) } }
    }
}

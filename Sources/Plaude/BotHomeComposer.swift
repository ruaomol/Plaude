import SwiftUI
import PiKit

enum BotHomeTarget: Equatable {
    case automatic, coworker(String), room(String)
    var menuID: String {
        switch self { case .automatic: "automatic"; case .coworker(let id): "coworker:" + id; case .room(let id): "room:" + id }
    }
}

/// The main window's native editor, attachment tiles, CDS send action and paint.
/// It projects AppStore's setup draft; no preview messages or second chat engine.
struct BotHomeComposer: View {
    @EnvironmentObject private var store: AppStore
    @Binding var focused: Bool
    @ViewState private var editorHeight: CGFloat = 50
    private var active: Bool { store.botHomeVisible && store.botHomeStep == .welcome && !store.botSetupOpening && !store.botWorking }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            input
            if let error = store.botHomeInputError {
                Text(error).font(Theme.sans(12)).foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
    private var input: some View {
        let owner = store.profile
        return VStack(alignment: .leading, spacing: 0) {
            BotHomeAttachments(step: .welcome, top: 12, bottom: 8).disabled(!active)
            NativeComposer(text: Binding(get: { store.botSetup.goal }, set: { if store.profile == owner && store.botHomeStep == .welcome { store.botSetup.goal = $0 } }),
                height: $editorHeight, enabled: active,
                placeholder: InterfaceLanguage.text("说说要一起做的事…", locale: store.interfaceLocale),
                focusRevision: store.botHomeFocusRevision,
                shouldFocus: { store.profile == owner && active },
                editIdentity: "bot-home:" + owner,
                onPasteAttachments: store.pasteBotHomeAttachments, onFocusChange: { focused = $0 },
                onTextEdit: { before, after, range in
                    guard store.profile == owner, store.botHomeStep == .welcome else { return }
                    store.applyBotHomeComposerEdit(before: before, after: after, range: range)
                }, accessibilityID: "bot-home-input",
                onSubmit: { Task { await store.submitBotHome() } })
                .id("bot-home-input:" + owner)
                .frame(height: editorHeight).padding(.horizontal, 12).padding(.top, 8)
            HStack(spacing: 5) {
                IconButton(icon: "Add", label: "添加文件或照片…", action: store.attachBotHomeFiles)
                    .disabled(!active).accessibilityIdentifier("bot-home-attach")
                recipient
                Spacer(minLength: 6)
                ComposerPrimaryAction(running: false, submitting: store.botSetupOpening, stopping: false,
                    canSend: store.canSubmitBotHome) { Task { await store.submitBotHome() } }
            }.padding(.horizontal, 11).padding(.top, 3).padding(.bottom, 10)
        }.modifier(ComposerSurface(focused: focused))
    }
    private var recipient: some View {
        let profile = store.profile, bots = store.activeCoworkers, rooms = store.botRooms
        var items: [ReferenceMenuItem] = [
            .init(id: BotHomeTarget.automatic.menuID, title: "协作", symbol: "Shuffle", checked: store.botHomeTarget == .automatic)
        ]
        if !bots.isEmpty {
            items.append(.divider)
            items.append(.section("home-coworkers", title: "同事"))
            items += bots.map { bot in
                .init(id: BotHomeTarget.coworker(bot.id).menuID, title: bot.name, checked: store.botHomeTarget == .coworker(bot.id), avatar: .coworker(bot))
            }
        }
        if !rooms.isEmpty {
            if !items.isEmpty { items.append(.divider) }
            items.append(.section("home-rooms", title: "群聊"))
            items += rooms.map { room in
                .init(id: BotHomeTarget.room(room.id).menuID, title: room.name, checked: store.botHomeTarget == .room(room.id), avatar: .group(store.botRoomMembers(room)))
            }
        }
        let choices = Dictionary(uniqueKeysWithValues: [(BotHomeTarget.automatic.menuID, (BotHomeTarget.automatic, ""))] + bots.map { (BotHomeTarget.coworker($0.id).menuID, (BotHomeTarget.coworker($0.id), $0.revision)) } + rooms.map { (BotHomeTarget.room($0.id).menuID, (BotHomeTarget.room($0.id), $0.revision)) })
        return ReferenceMenuButton(accessibilityLabel: InterfaceLanguage.text("选择对话", locale: store.interfaceLocale), items: items, minimumWidth: 240, side: .top,
            onSelect: { id in
                guard store.profile == profile, let (target, revision) = choices[id] else { return }
                store.selectBotHomeRecipient(target, revision: revision)
            }) {
                HStack(spacing: 5) {
                    if store.botHomeTarget == .automatic {
                        CDSIcon(symbol: "Shuffle", size: 17)
                        Text(InterfaceLanguage.text("协作", locale: store.interfaceLocale)).font(Theme.sans(12))
                    } else if let bot = store.botHomeRecipient {
                        BotFigure(bot: bot, size: 22)
                        Text(bot.name).font(Theme.sans(12)).lineLimit(1)
                    } else if let room = store.botHomeRoom {
                        BotGroupAvatarView(members: store.botRoomMembers(room)).frame(width: 28, height: 28)
                        Text(room.name).font(Theme.sans(12)).lineLimit(1)
                    } else { Text(InterfaceLanguage.text("选择对话", locale: store.interfaceLocale)).font(Theme.sans(12)) }
                    CDSIcon(symbol: "CaretUp", size: 10)
                }.padding(.horizontal, 6).frame(height: 32)
        }.disabled(store.botSetupOpening || store.botWorking).accessibilityIdentifier("bot-home-recipient")
    }
}

struct BotHomeAttachments: View {
    @EnvironmentObject private var store: AppStore
    let step: BotHomeStep
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    var afterVideoRemoval: (() -> Void)? = nil

    var body: some View {
        let owner = store.profile
        ComposerAttachmentStrip(files: store.botSetup.files, draft: store.botSetup.goal, previews: store.videoLinkPreviews,
            insets: .init(top: top, leading: 12, bottom: bottom, trailing: 12),
            removeFile: { item in store.botSetup.files.removeAll { $0.id == item.id } },
            removeVideo: { link in
                guard store.profile == owner, store.botHomeVisible, store.botHomeStep == step else { return }
                if store.removeBotHomeVideoLink(link) { afterVideoRemoval?() }
            })
    }
}

enum BotHomePreset: CaseIterable {
    case research, web, schedule
    var name: String { switch self { case .research: "研究搭档"; case .web: "网页搭档"; case .schedule: "日程助手" } }
    var role: String { switch self { case .research: "资料调研与整理"; case .web: "网页设计与开发"; case .schedule: "日程管理与提醒" } }
    var icon: String { switch self { case .research: "Search"; case .web: "Code"; case .schedule: "Clock" } }
    var shape: String { switch self { case .research: "flower"; case .web: "hard"; case .schedule: "beanie" } }
    var color: String { switch self { case .research: "sage"; case .web: "blue"; case .schedule: "clay" } }
}

/// Compact identity presets, confirmed through the existing creation form.
struct BotHomeSuggestions: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        WrappingChips(spacing: 8) {
            ForEach(Array(BotHomePreset.allCases.enumerated()), id: \.element) { index, preset in
                suggestion(preset).modifier(ChipEntrance(delay: Double(index) * 0.04))
            }
        }.frame(maxWidth: .infinity).disabled(store.botSetupOpening || store.botWorking)
    }
    private func suggestion(_ preset: BotHomePreset) -> some View {
        Button {
            guard store.botHomeVisible, store.botHomeStep == .welcome else { return }
            store.beginBotSetup(preset: preset)
        } label: {
            HStack(spacing: 7) {
                HoverAnimatedIcon(symbol: preset.icon, size: 17)
                Text(InterfaceLanguage.text(preset.name, locale: store.interfaceLocale))
            }.font(Theme.sans(12)).padding(.horizontal, 10).frame(height: 32)
        }.buttonStyle(PromptChipStyle()).accessibilityIdentifier("bot-home-preset-" + preset.icon.lowercased())
    }
}

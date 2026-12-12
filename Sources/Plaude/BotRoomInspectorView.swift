import SwiftUI
import PiKit

struct BotRoomInspectorSelection: Equatable {
    let profile:String
    let roomID:String
    let revision:String
    var memberID:String?
}

extension AppStore {
    var botInspectorRoomTarget:BotRoom? {
        guard let selection=botInspectorRoomSelection,selection.profile==profile,
              let room=activeBotRoom,room.id==selection.roomID,room.revision==selection.revision else { return nil }
        return room
    }
    var botInspectedCoworker:BotCoworker? {
        if activeBotRoom != nil {
            guard let room=botInspectorRoomTarget,let id=botInspectorRoomSelection?.memberID,
                  room.memberIDs.contains(id) else { return nil }
            return activeCoworkers.first{$0.id==id}
        }
        return activeBot
    }
    func toggleBotConversationInspector(presentation:UUID) {
        guard mode == .bot,page == .conversation,botInspectorPresentationID==presentation else { return }
        if let room=activeBotRoom {
            if botInspectorVisible,botInspectorRoomTarget?.id==room.id,botInspectorRoomSelection?.memberID==nil { botInspectorVisible=false }
            else { showBotRoomInspector(room) }
        } else if activeBot != nil { botInspectorRoomSelection=nil;botInspectorVisible.toggle() }
    }
    func openBotComposerModelSettings() {
        guard mode == .bot, page == .conversation, !hasBlockingDialog else { return }
        if let room = activeBotRoom {
            showBotRoomInspector(room)
        } else if let bot = activeBot {
            botInspectorVisible = true
            botInspectorEditing.bind(owner: profile, bot: bot)
            openBotInspectorField(.piModel, bot: bot)
        }
        botInspectorSection = "library"
    }
    func showBotRoomInspector(_ room:BotRoom,memberID:String?=nil,presentation:UUID?=nil) {
        guard mode == .bot,page == .conversation,activeBotRoom?.id==room.id,
              activeBotRoom?.revision==room.revision,
              presentation==nil || botInspectorVisible && botInspectorPresentationID==presentation else { return }
        if let memberID, !room.memberIDs.contains(memberID) || !activeCoworkers.contains(where: { $0.id == memberID }) { return }
        botInspectorEditing.close(owner:botInspectorEditing.owner,bot:botInspectorEditing.botID)
        botOperationExpanded=false
        botInspectorRoomSelection = .init(profile:profile,roomID:room.id,revision:room.revision,memberID:memberID)
        botInspectorVisible=true
        if let bot=botInspectedCoworker { botInspectorEditing.bind(owner:profile,bot:bot) }
    }
    func mentionBotRoomMember(_ id:String,room:BotRoom,presentation:UUID) {
        guard mode == .bot,page == .conversation,activeBotRoom?.id==room.id,activeBotRoom?.revision==room.revision,
              botInspectorVisible,botInspectorPresentationID==presentation,
              room.memberIDs.contains(id),let bot=activeCoworkers.first(where:{$0.id==id}) else { return }
        let named = botRoomMembers(room).filter { $0.name == bot.name }
        let mention = named.count == 1 ? bot.name : bot.id
        draft += (draft.isEmpty || draft.last?.isWhitespace == true ? "" : " ") + "@" + mention + " "
        composerFocusRevision += 1
    }
    func reconcileBotRoomInspector() {
        guard let selection=botInspectorRoomSelection else { return }
        guard selection.profile==profile,let room=activeBotRoom,room.id==selection.roomID else {
            botInspectorVisible=false;botInspectorRoomSelection=nil;return
        }
        var member=selection.memberID
        if let id=member,!room.memberIDs.contains(id) || !activeCoworkers.contains(where:{$0.id==id}) { member=nil }
        if selection.revision != room.revision || selection.memberID != member {
            botInspectorPresentationID=UUID()
            botInspectorEditing.close(owner:botInspectorEditing.owner,bot:botInspectorEditing.botID)
            botInspectorRoomSelection = .init(profile:profile,roomID:room.id,revision:room.revision,memberID:member)
            if botInspectorVisible,let bot=botInspectedCoworker { botInspectorEditing.bind(owner:profile,bot:bot) }
        }
    }
}

/// The same retained right-hand inspector used by an individual coworker.
/// Its member drill-in never selects another conversation or touches its draft.
struct BotRoomInspectorView:View {
    @EnvironmentObject private var store:AppStore
    let room:BotRoom
    private var active:Bool { store.botInspectorVisible && store.botInspectorRoomTarget?.id==room.id && store.botInspectorRoomTarget?.revision==room.revision && store.botInspectorRoomSelection?.memberID==nil }
    var body:some View {
        let owner=store.profile,presentation=store.botInspectorPresentationID,work=store.botRoomWorkIdentity(room)
        let statuses = Dictionary(uniqueKeysWithValues: BotRoomCollaboration.entries(
            room: room, tasks: store.botTasks,
            pendingActions: store.botRoomStates[room.id]["driver_status"]["pending_actions"].array,
            events: store.botRoomLogs[room.id]["events"].array
        ).map { ($0.memberID, $0.status) })
        VStack(spacing:0) {
            HStack(spacing:2) {
                Spacer(minLength:0)
                ReferenceMenuButton(accessibilityLabel:"更多选项",items:store.botMenuItems(room.id,room:true),minimumWidth:190,onSelect:{ action in
                    guard active,store.profile==owner,store.botInspectorPresentationID==presentation,
                          action != "stop" || store.botRoomWorkIdentity(room)==work else { return };store.performBotMenu(action,id:room.id,room:true)
                }) { CDSIcon(symbol:"DotsHorizontal",size:15).frame(width:26,height:26) }
                IconButton(icon:"X",label:"关闭") { if active,store.botInspectorPresentationID==presentation { store.botInspectorVisible=false } }
                    .accessibilityIdentifier("bot.room.inspector.close")
            }.padding(.horizontal,10).padding(.top,8)
            BotGroupAvatarView(members: store.botRoomMembers(room), working: store.botRoomIsWorking(room), maxMembers: 6)
                .frame(width: 96, height: 90).padding(.top, -8)
            Text(room.name).font(Theme.sans(18,weight:.semibold)).multilineTextAlignment(.center).lineLimit(2).padding(.horizontal,14).padding(.top,5).padding(.bottom,22)
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    Text(InterfaceLanguage.text("群聊成员"))
                        .font(Theme.sans(12, weight: .medium)).foregroundStyle(Theme.quiet)
                        .padding(.horizontal, 7)
                    ForEach(store.botRoomMembers(room)) { bot in
                        BotRoomMemberRow(bot: bot, status: statuses[bot.id]) {
                            guard active else { return }
                            store.showBotRoomInspector(room, memberID: bot.id, presentation: presentation)
                        } mention: {
                            guard active else { return }
                            store.mentionBotRoomMember(bot.id, room: room, presentation: presentation)
                        }
                    }
                }.padding(.horizontal, 12).padding(.bottom, 20)
            }.scrollIndicators(.hidden)
        }.background(Theme.sidebar)
            .allowsHitTesting(active).accessibilityHidden(!active)
    }
}

private struct BotRoomMemberRow: View {
    let bot: BotCoworker
    let status: BotRoomCollaboration.Status?
    let open: () -> Void
    let mention: () -> Void

    var body: some View {
        let statusText = status.map { InterfaceLanguage.text($0.labelKey) }
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 7) {
                    BotFigure(bot: bot, state: status?.isWorking == true ? "working" : "idle", size: 38)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(bot.name).font(Theme.sans(13, weight: .medium)).lineLimit(1).layoutPriority(1)
                            Spacer(minLength: 2)
                            if let statusText {
                                Text(statusText).font(Theme.sans(10, weight: .medium))
                                    .foregroundStyle(status?.isFailure == true ? Theme.clay : Theme.quiet)
                                    .lineLimit(1).help(statusText).accessibilityHidden(true)
                            }
                        }
                        if !bot.role.isEmpty {
                            Text(bot.role).font(Theme.sans(10)).foregroundStyle(Theme.quiet).lineLimit(2)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    CDSIcon(symbol: "CaretRight", size: 10).foregroundStyle(Theme.quiet).accessibilityHidden(true)
                }.padding(.horizontal, 7).padding(.vertical, 4)
            }
            .buttonStyle(ReferenceButtonStyle(radius: 8))
            .accessibilityValue(statusText ?? "")
            .accessibilityIdentifier("bot.room.member." + bot.id)

            Button(action: mention) { Text("@").font(Theme.sans(13)).frame(width: 25, height: 28) }
                .buttonStyle(ReferenceButtonStyle(radius: 7)).help("提及同事")
                .accessibilityLabel(InterfaceLanguage.format("提及 %@", bot.name))
                .accessibilityIdentifier("bot.room.mention." + bot.id)
        }
    }
}

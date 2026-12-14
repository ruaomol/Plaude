import SwiftUI
import AppKit
import PiKit

/// A contacts/room workbench over AppStore's native Pi Bot projections.
struct BotWorkspaceView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeContentWidth) private var contentWidth
    @Environment(\.plaudeSidebarWidth) private var sidebarWidth
    @Environment(\.plaudeSidebarChromeWidth) private var sidebarChromeWidth
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var identityHovered = false
    @ViewState private var readySurfaceKey: String?
    @ViewState private var failedRoomSurfaceKey: String?
    @ViewState private var roomRendererAttempt = UUID()
    var body: some View {
        VStack(spacing: 0) {
            chrome
            if let error = workspaceError {
                HStack(alignment: .top, spacing: 8) {
                    CDSIcon(symbol: "Warning", size: 15)
                    Text(error).font(Theme.sans(12)).plaudeSelectableText().frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        if store.botGatewayBannerCanRetry { Task { await store.retryBotGatewayBanner() } }
                        else if store.botError != nil { store.botError = nil }
                        else if roomRendererFailed {
                            failedRoomSurfaceKey = nil
                            roomRendererAttempt = UUID()
                        }
                        else if store.botRoomReadFailed { store.retryBotRoomRead() }
                        else { Task { await store.refreshBotTeam() } }
                    } label: { Text(store.botError == nil || store.botGatewayBannerCanRetry ? "重试" : "关闭") }.buttonStyle(SidebarButtonStyle())
                }.foregroundStyle(Theme.clay).padding(12).background(Theme.softClay.opacity(0.3))
            }
            Group {
            if store.page == .botHome || store.page == .conversation && store.activeBot == nil && store.activeBotRoom == nil { BotHomeView() }
            else if store.page == .botTasks || store.page == .botTeam { BotDirectory { team } }
            else {
                HStack(spacing: 0) {
                    conversation.frame(maxWidth: .infinity)
                    Color.clear.frame(width: store.botInspectorVisible && (store.activeBot != nil || store.activeBotRoom != nil) && contentWidth >= 760 ? 292.5 : 0)
                }
            }
            }
            .overlay(alignment: .trailing) {
                if store.page == .conversation, store.activeBot != nil || store.activeBotRoom != nil {
                    let inline = contentWidth >= 760
                    ZStack(alignment: .trailing) {
                        if !inline && store.botInspectorVisible {
                            Color.black.opacity(0.12).onTapGesture { store.botInspectorVisible = false }.transition(.opacity)
                        }
                        RetainedSidePanel(presented: store.botInspectorVisible, width: min(292, max(240, contentWidth - 32))) {
                            inspectorContent
                                .disabled(!store.botInspectorVisible)
                                .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 0.5) }
                        }.id(store.profile + "|" + (store.activeBotRoom?.id ?? store.activeBot?.id ?? ""))
                    }
                }
            }
        }.background(Theme.canvas)
            .overlay(alignment: .top) {
                if let call = store.botVoice, call.active, store.page == .conversation {
                    BotCallIslandView(call: call, width: min(408, max(240, contentWidth - 32)))
                        .offset(x: identityCenter - contentWidth / 2)
                        .padding(.top, 61)
                        .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.94, anchor: .top)).combined(with: .offset(y: -6)))
                        .zIndex(3)
                }
            }
            .animation(reduced ? nil : BotMotion.layout, value: store.botVoice?.active == true)
            .accessibilityHidden(expandedScreen != nil)
            .overlay {
                if let bot = expandedScreen {
                    BotOperationExpandedView(bot: bot).transition(.opacity)
                }
            }
            .opacity(store.previewFile == nil ? 1 : 0)
            .allowsHitTesting(store.previewFile == nil)
            .accessibilityHidden(store.previewFile != nil)
            .overlay {
                if let file = store.previewFile { FilePreviewPanel(file: file).transition(.opacity) }
            }
            .animation(reduced ? nil : AppMotion.panel, value: store.previewFile?.id)
            .animation(reduced ? nil : BotMotion.layout, value: store.botInspectorVisible)
            .onChange(of: store.botInspectedCoworker?.id) { _, _ in store.botOperationExpanded = false }
            .task(id: operationObservationKey) {
                if let bot = store.botInspectedCoworker, store.page == .conversation,
                   store.botInspectorVisible && store.botInspectorSection == "activity" { await store.observeBotOperation(bot) }
            }
            .task(id: store.profile) { await store.refreshBotTeam() }
    }

    @ViewBuilder private var inspectorContent:some View {
        if let bot=store.botInspectedCoworker {
            VStack(spacing:0) {
                if let room=store.botInspectorRoomTarget {
                    let presentation=store.botInspectorPresentationID
                    Button { store.showBotRoomInspector(room,presentation:presentation) } label: {
                        HStack(spacing:6) { CDSIcon(symbol:"CaretLeft",size:11);Text(room.name).font(Theme.sans(12)).lineLimit(1);Spacer() }.padding(.horizontal,15).frame(height:32)
                    }.buttonStyle(ReferenceButtonStyle()).accessibilityIdentifier("bot.room.inspector.back")
                }
                BotInspectorView(bot:bot)
            }
        } else if let room=store.botInspectorRoomTarget { BotRoomInspectorView(room:room) }
    }
    private var surfaceKey: String {
        if let room = store.activeBotRoom { return [store.profile, room.id, roomRendererAttempt.uuidString].joined(separator: "|") }
        return [store.profile, store.activeBot?.id ?? "", store.sessionID ?? "pending"].joined(separator: "|")
    }
    private var roomRendererFailed: Bool { store.page == .conversation && failedRoomSurfaceKey == surfaceKey }
    private var workspaceError: String? {
        if let error = store.botError { return error }
        if roomRendererFailed { return InterfaceLanguage.text("群聊页面加载失败，请重试。", locale: store.interfaceLocale) }
        if store.botRoomReadFailed { return InterfaceLanguage.text("群聊暂时无法同步。", locale: store.interfaceLocale) }
        return store.botTeamReadError
    }
    private func receiveContentReady(for key: String) -> (Bool) -> Void {
        { ready in
            guard surfaceKey == key else { return }
            readySurfaceKey = ready ? key : nil
            if !ready, failedRoomSurfaceKey == key { failedRoomSurfaceKey = nil }
        }
    }
    private func receiveRoomRendererFailure(for key: String) -> () -> Void {
        {
            guard surfaceKey == key else { return }
            failedRoomSurfaceKey = key
        }
    }
    private var operationObservationKey: String {
        [store.profile, store.botInspectedCoworker?.id ?? "", store.botInspectedCoworker?.sessionID ?? "",
         String(describing: store.page), String(store.botInspectorVisible), store.botInspectorSection,
         String(store.isConnected)].joined(separator: "|")
    }
    private var expandedScreen: BotCoworker? {
        guard store.botOperationExpanded, store.botInspectorVisible, store.page == .conversation else { return nil }
        return store.botInspectedCoworker
    }
    private var chrome: some View {
        let presentation=store.botInspectorPresentationID
        return HStack(spacing: 10) {
            Color.clear.frame(width: max(0, sidebarChromeWidth - sidebarWidth - 10))
            Spacer(minLength: 6)
            if let room=store.activeBotRoom,store.page == .conversation,store.botRoomIsWorking(room) || store.botRoomIsStopping(room) {
                let work=store.botRoomWorkIdentity(room)
                IconButton(icon: "StopCircle", label: store.botRoomIsStopping(room) ? "正在停止群聊协作":"停止群聊协作") {
                    Task { await store.stopBotRoom(room.id,revision:room.revision,expectedWork:work) }
                }.disabled(!store.canStopBotRoom(room)).accessibilityIdentifier("bot.room.stop")
            }
            if let bot = store.activeBot, store.activeBotRoom == nil, store.page == .conversation {
                PotsScheduleButton(kind: "bot", target: bot.id).id(bot.sessionID)
            }
            if store.page == .conversation { IconButton(icon: "Add", label: "创建同事") { store.botEditor = "new" } }
        }.frame(height: 56).padding(.horizontal, 20).background(WindowDragArea())
            .overlay {
                if store.page == .conversation {
                    Button {
                        store.toggleBotConversationInspector(presentation:presentation)
                    } label: {
                        HStack(spacing: 5) {
                            if let bot = store.activeBot {
                                BotFigure(bot: bot, state: store.botAvatarState(bot), size: 34, hovered: identityHovered)
                                Text(bot.name).font(Theme.sans(13, weight: .medium)).lineLimit(1).contentTransition(.opacity)
                            }
                            else if let room = store.activeBotRoom { BotGroupAvatarView(members: store.botRoomMembers(room), working: store.botRoomIsWorking(room), expanded: identityHovered).frame(width: 31, height: 31); Text(room.name).font(Theme.sans(13, weight: .medium)).lineLimit(1) }
                        }.padding(.leading, 6).padding(.trailing, 13).padding(.vertical, 2)
                            .background { Capsule().fill(Theme.surface).shadow(color: .black.opacity(0.035), radius: 5, y: 2) }
                            .overlay(Capsule().stroke(Theme.border.opacity(0.75), lineWidth: 0.5))
                    }.buttonStyle(ReferenceButtonStyle(radius: 22)).onHover { identityHovered = $0 }
                        .help(InterfaceLanguage.text(store.activeBotRoom != nil ? "群聊详情":"同事详情"))
                        .accessibilityIdentifier("bot.conversation.inspector")
                        .frame(width: identityWidth)
                        .position(x: identityCenter, y: 28)
                }
            }
    }
    private var identityLeading: CGFloat { store.sidebarVisible ? sidebarChromeWidth - sidebarWidth + 12 : 126 }
    private var identityWidth: CGFloat { min(230, max(80, contentWidth - identityLeading - 68)) }
    private var identityCenter: CGFloat { min(max(contentWidth / 2, identityLeading + identityWidth / 2), contentWidth - 68 - identityWidth / 2) }
    private var team: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 7) {
                Text("同事")
                Text(verbatim: String(store.activeCoworkers.count)).foregroundStyle(Theme.quiet).monospacedDigit()
            }.font(Theme.sans(14, weight: .medium))
            LazyVGrid(columns: teamColumns, alignment: .leading, spacing: 12) {
                ForEach(store.activeCoworkers) { bot in
                    BotCoworkerCard(bot: bot).transition(reduced ? .identity : .opacity.combined(with: .offset(y: 5)))
                }
                if let name = store.botCreationName {
                    HStack(spacing: 9) {
                        BotAvatarView(shape: store.botCreationShape, state: "spawning").frame(width: 58, height: 55)
                        Text(name).font(Theme.sans(13, weight: .medium))
                        Spacer()
                        SparkLoadingView(size: 15, delay: 0, variant: .inline)
                    }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 86)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border.opacity(0.55), lineWidth: 0.5))
                }
            }.animation(reduced ? nil : BotMotion.layout, value: store.activeCoworkers.map(\.id))
            if !store.botRooms.isEmpty || store.botGroupCandidates.count >= 2 {
                HStack(spacing: 7) {
                    Text("群聊")
                    Text(verbatim: String(store.botRooms.count)).foregroundStyle(Theme.quiet).monospacedDigit()
                    Spacer()
                    Button { store.botEditor = "group" } label: {
                        CDSLabel(title: "创建群聊", symbol: "Add", size: 14)
                            .font(Theme.sans(13)).padding(.horizontal, 8).frame(height: 28)
                    }.buttonStyle(ReferenceButtonStyle(radius: 7))
                        .disabled(store.botGroupCandidates.count < 2 || !store.isConnected || store.botWorking)
                }.font(Theme.sans(14, weight: .medium)).padding(.top, 14)
                LazyVGrid(columns: teamColumns, alignment: .leading, spacing: 12) {
                    ForEach(store.botRooms) { room in BotRoomCard(room: room) }
                }.animation(reduced ? nil : BotMotion.layout, value: store.botRooms.map(\.id))
            }
            ForEach(store.botCoworkers.filter(\.archived)) { bot in
                HStack {
                    Text(bot.name).font(Theme.sans(13))
                    Spacer()
                    Button("恢复同事") { Task { _ = await store.saveBot(bot, name: bot.name, role: bot.role, instructions: bot.instructions, archived: false) } }
                }.foregroundStyle(Theme.secondary)
            }
        }.padding(.top, 26).padding(.bottom, 36)
    }
    private var teamColumns: [GridItem] { [GridItem(.adaptive(minimum: 255), spacing: 12, alignment: .leading)] }
    private var conversation: some View {
        VStack(spacing: 0) {
            BotLoadingRegion(active: readySurfaceKey != surfaceKey) {
            if store.activeBotRoom != nil {
                SidebarWebSurface(role: "botRoom", onContentReady: receiveContentReady(for: surfaceKey),
                                  onContentFailure: receiveRoomRendererFailure(for: surfaceKey))
                    .id(roomRendererAttempt)
            } else {
                ZStack {
                    ChatTranscriptSurface(botSurface: true, onContentReady: receiveContentReady(for: surfaceKey))
                    if store.showsConversationHome, let bot = store.activeBot {
                        VStack(spacing: 12) {
                            BotFigure(bot: bot, state: store.botAvatarState(bot), size: 144, framing: "stage")
                            Text(bot.name).font(Theme.serif(25))
                            Text(bot.role).font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            }
            VStack(spacing: 8) {
                if store.activeBotRoom != nil {
                    ForEach(store.botRoomApprovalActions.map { store.botRoomApprovalKey($0) }, id: \.self) { key in
                        BotRoomApproval(key: key)
                    }
                } else {
                    if let permission = store.permissions.first { PermissionCard(request: permission) }
                    PlanReviewCard(); QuestionDockView()
                }
                if let error = store.error { Text(error).font(Theme.sans(12)).foregroundStyle(Theme.clay).plaudeSelectableText() }
                ComposerView()
            }.frame(maxWidth: 760).padding(.horizontal, 24).padding(.vertical, 14)
                .frame(maxWidth: .infinity).background(Theme.canvas)
        }
    }
}

struct BotFigure: View {
    let bot: BotCoworker
    var state = "idle"
    var size: CGFloat = 64
    var hovered = false
    var attention: CGPoint?
    var framing = "compact"
    var body: some View {
        BotAvatarView(shape: bot.avatarShape, state: state, hovered: hovered, attention: attention, framing: framing, tracksNativePointer: attention == nil)
            .frame(width: size, height: size * 0.94).accessibilityLabel(bot.name)
    }
}

struct BotConversationPeek: View {
    @EnvironmentObject var store: AppStore
    let bot: BotCoworker
    @ViewState private var readyKey: String?
    @ViewState private var openHovered = false
    @Environment(\.plaudeReduceMotion) private var reduced
    private var contentKey: String { [store.profile, bot.sessionID, bot.revision].joined(separator: "|") }
    private var isCurrent: Bool { store.botConversationPreview == bot }
    private var snapshot: CodeConversationSnapshot { store.codeConversationSnapshot(bot.sessionID) }
    private var showsEmpty: Bool {
        store.botPeekError == nil &&
        readyKey == contentKey &&
        !snapshot.isLoading &&
        !snapshot.isRunning &&
        snapshot.transcript.items.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.border.opacity(0.65)).frame(height: 0.5)
            bodyContent
            if !showsEmpty {
                Rectangle().fill(Theme.border.opacity(0.65)).frame(height: 0.5)
            }
            footer
        }
        .background(Theme.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .allowsHitTesting(isCurrent)
        .accessibilityHidden(!isCurrent)
        .disabled(!isCurrent)
        .task(id: contentKey) { if isCurrent { await store.loadBotConversation(bot) } }
    }

    private var header: some View {
        HStack(spacing: 10) {
            BotFigure(bot: bot, state: store.botAvatarState(bot), size: 32)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(verbatim: bot.name)
                    .font(Theme.sans(14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                if !bot.role.isEmpty {
                    Text(verbatim: bot.role)
                        .font(Theme.sans(11.5))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)
            IconButton(icon: "X", label: "关闭聊天") { if isCurrent { store.dismissBotConversationPreview() } }
                .accessibilityIdentifier("bot.preview.close")
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(Theme.canvas)
    }

    @ViewBuilder private var bodyContent: some View {
        if let error = store.botPeekError {
            VStack(spacing: 12) {
                CDSIcon(symbol: "WarningCircle", size: 22).foregroundStyle(Theme.clay.opacity(0.85))
                Text(error)
                    .font(Theme.sans(12.5))
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 340)
                Button {
                    guard isCurrent else { return }
                    store.botPeekError = nil
                    Task { await store.loadBotConversation(bot) }
                } label: {
                    Text("重试")
                        .font(Theme.sans(12.5, weight: .medium))
                        .padding(.horizontal, 16)
                        .frame(height: 31)
                }
                .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 9))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
            .background(Theme.canvas)
        } else {
            ZStack {
                BotLoadingRegion(active: readyKey != contentKey || snapshot.isLoading) {
                    ChatTranscriptSurface(conversationID: bot.sessionID, botSurface: true, onContentReady: receiveContentReady(for: contentKey))
                }
                if showsEmpty {
                    VStack(spacing: 10) {
                        BotFigure(bot: bot, state: store.botAvatarState(bot), size: 68, framing: "stage")
                            .accessibilityHidden(true)
                        Text("暂无发言")
                            .font(Theme.sans(12.5))
                            .foregroundStyle(Theme.quiet)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(28)
                    .background(Theme.canvas)
                    .transition(.opacity)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Spacer(minLength: 10)
            Button {
                guard isCurrent else { return }
                store.playInterfaceCue(.softTap)
                store.dismissBotConversationPreview()
                Task { await store.openBot(bot.id) }
            } label: {
                HStack(spacing: 5) {
                    Text("打开同事对话")
                        .foregroundStyle(Theme.text)
                    CDSIcon(symbol: "ArrowUpRight", size: 12)
                        .foregroundStyle(openHovered ? Theme.text : Theme.secondary)
                        .offset(x: openHovered && !reduced ? 1.5 : 0, y: openHovered && !reduced ? -1.5 : 0)
                        .animation(reduced ? nil : AppMotion.hover, value: openHovered)
                }
                .font(Theme.sans(12.5, weight: .medium))
                .padding(.horizontal, 13)
                .frame(height: 32)
            }
            .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 10))
            .onHover { openHovered = $0 }
            .accessibilityIdentifier("bot.preview.open")
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(Theme.canvas)
    }

    private func receiveContentReady(for key: String) -> (Bool) -> Void {
        { ready in if isCurrent, key == contentKey { readyKey = ready ? key : nil } }
    }
}

private struct BotCoworkerCard: View {
    @EnvironmentObject var store: AppStore
    let bot: BotCoworker
    @ViewState private var hover = false
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.plaudeReduceMotion) private var reduced
    var body: some View {
        Button { Task { await store.openBot(bot.id, userInitiated: true) } } label: {
            HStack(spacing: 9) {
                BotFigure(bot: bot, state: store.botAvatarState(bot), size: 58, hovered: enabled && hover, attention: enabled && (hover || focused) && !reduced ? CGPoint(x: 0.18, y: -0.12) : .zero)
                VStack(alignment: .leading, spacing: 4) {
                    Text(bot.name).font(Theme.sans(13, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(bot.role.isEmpty ? "同事" : bot.role).font(Theme.sans(11)).foregroundStyle(Theme.secondary).lineLimit(1)
                    if let peer = store.botCollaborationName(bot) { Text(InterfaceLanguage.format("与 %@ 协作", peer)).font(Theme.sans(10)).foregroundStyle(Theme.clay).lineLimit(1) }
                }
                Spacer(minLength: 0)
                CDSIcon(symbol: "CaretRight", size: 11).foregroundStyle(Theme.quiet)
                    .opacity(hover || focused ? 0.9 : 0).offset(x: hover && !reduced ? 1.5 : 0)
            }.padding(.horizontal, 12).padding(.vertical, 11).frame(maxWidth: .infinity, minHeight: 86)
        }.buttonStyle(BotContactButtonStyle()).onHover { hover = $0 }
            .focused($focused).focusEffectDisabled()
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.clay.opacity(focused ? 0.55 : 0), lineWidth: 1).allowsHitTesting(false))
            .animation(reduced ? nil : BotMotion.state, value: hover || focused)
            .accessibilityLabel(bot.name + " · " + bot.role)
            .accessibilityIdentifier("bot-card-" + bot.id)
    }
}

private struct BotRoomCard: View {
    @EnvironmentObject var store: AppStore
    let room: BotRoom
    @ViewState private var hovered = false
    @FocusState private var focused: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.plaudeReduceMotion) private var reduced
    var body: some View {
        Button { store.openBotRoom(room.id, userInitiated: true) } label: {
            HStack(spacing: 9) {
                BotGroupAvatarView(members: store.botRoomMembers(room), working: store.botRoomIsWorking(room), expanded: enabled && (hovered || focused))
                    .frame(width: 44, height: 44).frame(width: 58, height: 55)
                VStack(alignment: .leading, spacing: 3) {
                    Text(room.name).font(Theme.sans(13, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    Text(store.botRoomMembers(room).map(\.name).joined(separator: " · ")).font(Theme.sans(11)).foregroundStyle(Theme.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("\(room.memberIDs.count)").font(Theme.sans(11)).monospacedDigit().foregroundStyle(Theme.quiet)
                CDSIcon(symbol: "CaretRight", size: 11).foregroundStyle(Theme.quiet)
                    .opacity(hovered || focused ? 0.9 : 0).offset(x: hovered && !reduced ? 1.5 : 0)
            }.padding(.horizontal, 12).padding(.vertical, 11).frame(maxWidth: .infinity, minHeight: 86)
        }.buttonStyle(BotContactButtonStyle()).onHover { hovered = $0 }
            .focused($focused).focusEffectDisabled()
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.clay.opacity(focused ? 0.55 : 0), lineWidth: 1).allowsHitTesting(false))
            .animation(reduced ? nil : BotMotion.state, value: hovered || focused)
            .accessibilityLabel(room.name + " · " + store.botRoomMembers(room).map(\.name).joined(separator: "、"))
            .accessibilityIdentifier("bot-room-card-" + room.id)
    }
}

private struct BotRoomApproval: View {
    @EnvironmentObject var store: AppStore
    let key: String
    @ViewState private var height: CGFloat = 44
    var body: some View {
        SidebarWebSurface(role: "botPermission", filter: key, permissionSession: store.botRoomID, onHeight: { height = $0 })
            .frame(height: height)
    }
}


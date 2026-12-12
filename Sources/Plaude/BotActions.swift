import SwiftUI
import AppKit
import PiKit

extension AppStore {
    var botGroupCandidates: [BotCoworker] {
        activeCoworkers.filter { !$0.creating && !$0.clearing }
    }
    var botConversationPreview: BotCoworker? {
        guard mode == .bot, let id = botPeekID else { return nil }
        return botGroupCandidates.first { $0.id == id && !$0.sessionID.isEmpty }
    }
    func showBotConversationPreview(_ id: String) {
        guard mode == .bot, !hasBlockingDialog,
              botGroupCandidates.contains(where: { $0.id == id && !$0.sessionID.isEmpty }) else { return }
        botPeekError = nil
        if botPeekID != id { ClaudeUIAudio.shared.play(.panelOpen) }
        botPeekID = id
    }
    func dismissBotConversationPreview() {
        if botPeekID != nil { ClaudeUIAudio.shared.play(.panelClose) }
        botPeekID = nil
        botPeekError = nil
    }
    private func botRailMenuItems(_ kind: String) -> [ReferenceMenuItem] {
        if kind == "create" {
            let writable = isConnected && !botWorking && !hasBlockingDialog
            return [.init(id: "colleague", title: "创建同事", symbol: "Add", enabled: writable),
                    .init(id: "group", title: "创建群聊", symbol: "Chats", enabled: writable && botGroupCandidates.count >= 2)]
        }
        return [.init(id: "home", title: "开始", symbol: "Home"),
                .init(id: "search", title: "搜索", symbol: "Search"),
                .divider, .init(id: "team", title: "我的团队", symbol: "Grid"),
                .init(id: "activity", title: "协作动态", symbol: "Checklist"),
                .init(id: "scheduled", title: "定时任务", symbol: "Clock")]
    }
    func openBotRailMenu(_ kind: String, anchor: CGRect, source: NSView) {
        guard mode == .bot, !hasBlockingDialog, ["create", "browse"].contains(kind), let window = source.window else { return }
        let owner = profile
        let menu = ReferenceMenuRequest(kind: "custom", screenAnchor: window.convertToScreen(source.convert(anchor, to: nil)), rowID: "bot-rail:" + kind, sourceView: source, returnResponder: window.firstResponder)
        menu.items = botRailMenuItems(kind); menu.minimumWidth = 180
        menu.onSelect = { [weak self] action in
            guard let self, self.mode == .bot, self.profile == owner, !self.hasBlockingDialog,
                  self.botRailMenuItems(kind).contains(where: { $0.id == action && $0.enabled && !$0.separator }) else { return }
            switch action {
            case "colleague": self.botEditor = "new"
            case "group": self.botEditor = "group"
            case "home": self.page = .botHome
            case "search": self.showSearch = true
            case "team": self.page = .botTeam
            case "activity": self.page = .botTasks
            case "scheduled": self.page = .scheduled
            default: break
            }
        }
        referenceMenu = menu; nativeMenuDepth += 1
    }
    func botMenuItems(_ id: String, room: Bool = false) -> [ReferenceMenuItem] {
        if room {
            guard let room = botRooms.first(where: { $0.id == id }) else { return [] }
            return [.init(id: "open", title: "打开群聊", symbol: "Chat"),
                    .init(id: "rename", title: "重命名", symbol: "Edit", enabled: isConnected, shortcut: "R"),
                    .init(id: "stop", title: botRoomIsStopping(room) ? "正在停止":"停止协作", symbol: "StopCircle", enabled: canStopBotRoom(room)),
                    .divider, .init(id: "disband", title: "解散群聊", symbol: "Trash", enabled: isConnected, destructive: true)]
        }
        guard let bot = botCoworkers.first(where: { $0.id == id }) else { return [] }
        let writable = isConnected && !botWorking && !bot.clearing && !bot.creating
        return [.init(id: "pin", title: bot.pinned ? "取消置顶" : "置顶", symbol: bot.pinned ? "PinFilled" : "Pin", enabled: writable),
                .init(id: "unread", title: navigationActivity(bot.sessionID).unread ? "标记为已读" : "标记为未读", symbol: "EyeSlash"),
                .init(id: "stop", title: "停止协作", symbol: "StopCircle", enabled: writable && (botIsWorking(bot) || botLinks.contains { $0["sourceID"].string == bot.id && ["queued", "claimed"].contains($0["status"].string) })),
                .init(id: "rename", title: "重命名", symbol: "Edit", enabled: writable, shortcut: "R"),
                .init(id: "edit", title: "编辑同事", symbol: "Settings", enabled: !botWorking),
                .divider, .init(id: "archive", title: bot.archived ? "恢复同事" : "归档", symbol: "Archive", enabled: writable, shortcut: "A"),
                .init(id: "clear", title: "清空数据…", symbol: "ArrowCounterClockwise", enabled: writable),
                .init(id: "delete", title: "删除", symbol: "Trash", enabled: writable, destructive: true, shortcut: "D")]
    }
    func performBotMenu(_ action: String, id: String, room: Bool = false) {
        guard mode == .bot, botMenuItems(id, room: room).contains(where: { $0.id == action && $0.enabled && !$0.separator }) else { return }
        if room {
            guard let target = botRooms.first(where: { $0.id == id }) else { return }
            switch action {
            case "open": openBotRoom(id)
            case "stop":
                let work=botRoomWorkIdentity(target)
                Task { await stopBotRoom(id,revision:target.revision,expectedWork:work) }
            case "rename":
                presentConfirmation(.init(title: "重命名群聊", confirmLabel: "保存", field: .init(label: "群聊名称", value: target.name, maximum: 80)) { [weak self] name in
                    try await self?.changeBotRoom(target, name: name)
                })
            case "disband":
                presentConfirmation(.init(title: InterfaceLanguage.format("解散 %@？", target.name), message: "群聊协作会停止，同事会保留。", confirmLabel: "解散", destructive: true) { [weak self] _ in
                    try await self?.changeBotRoom(target, disband: true)
                })
            default: break
            }
            return
        }
        guard let bot = botCoworkers.first(where: { $0.id == id }) else { return }
        switch action {
        case "pin": Task { _ = await saveBot(bot, name: bot.name, role: bot.role, instructions: bot.instructions, pinned: !bot.pinned) }
        case "unread": markSessionUnread(.init(id: bot.sessionID, title: bot.name, cwd: bot.workspace, updatedAt: ""))
        case "edit": botEditor = bot.id
        case "rename":
            presentConfirmation(.init(title: "重命名同事", confirmLabel: "保存", field: .init(label: "名字", value: bot.name, maximum: 60), bot: bot) { [weak self] name in
                guard let self else { return }
                guard await self.saveBot(bot, name: name, role: bot.role, instructions: bot.instructions) else { throw RPCError(self.botError ?? "操作未完成，请重试。") }
            })
        case "archive":
            Task {
                if await saveBot(bot, name: bot.name, role: bot.role, instructions: bot.instructions, archived: !bot.archived), activeBot?.id == bot.id {
                    newConversation(.bot); page = .botTeam
                }
            }
        case "stop": Task { await stopBotWork(bot) }
        case "clear": requestBotCleanup(bot, deleting: false)
        case "delete": requestBotCleanup(bot, deleting: true)
        default: break
        }
    }
    func openBotContextMenu(id: String, room: Bool, anchor: CGRect, source: NSView) {
        guard mode == .bot, let window = source.window else { return }
        let items = botMenuItems(id, room: room)
        guard !items.isEmpty else { return }
        let owner = profile
        let revision = room ? botRooms.first { $0.id == id }?.revision : botCoworkers.first { $0.id == id }?.revision
        let work=room ? botRooms.first(where:{$0.id==id}).map(botRoomWorkIdentity):nil
        let menu = ReferenceMenuRequest(kind: "custom", screenAnchor: window.convertToScreen(source.convert(anchor, to: nil)), rowID: id, sourceView: source, returnResponder: window.firstResponder)
        menu.items = items; menu.minimumWidth = 190
        menu.onSelect = { [weak self] action in
            guard let self, self.profile == owner,
                  revision == (room ? self.botRooms.first { $0.id == id }?.revision : self.botCoworkers.first { $0.id == id }?.revision) else { return }
            if room,action=="stop",let current=self.botRooms.first(where:{$0.id==id}),self.botRoomWorkIdentity(current) != work { return }
            self.performBotMenu(action, id: id, room: room)
        }
        referenceMenu = menu; nativeMenuDepth += 1
    }
}

import SwiftUI
import PiKit

/// Native delivery receipts and hosted-room tasks. A roster entry alone is not work.
struct BotActivityView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    private var entries: [BotActivityEntry] {
        let contacts = Set(store.botCoworkers.map(\.id))
        let rooms = Set(store.botRooms.map(\.id))
        let links = store.botLinks.filter { contacts.contains($0["sourceID"].string) && contacts.contains($0["targetID"].string) }
        let tasks = store.botTasks.filter { rooms.contains($0["roomID"].string) && contacts.contains($0["targetID"].string) }
        return (links + tasks).map(BotActivityEntry.init).sorted(by: BotActivityEntry.mostRecentDeliveryFirst)
    }
    var body: some View {
        let records = entries
        let durable = store.potsJobs.filter { $0.kind == "bot" && store.activeCoworkers.map(\.id).contains($0.target) }
        if records.isEmpty && durable.isEmpty {
            BotDirectoryWelcome(activity: true)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(durable) { job in PotsRow(job: job) }
                section("进行中", rows: records.filter(\.inProgress))
                section("最近动态", rows: records.filter { !$0.inProgress })
            }.padding(.bottom, 32)
                .animation(reduced ? nil : BotMotion.layout, value: records.map(\.key))
        }
    }
    @ViewBuilder private func section(_ title: String, rows: [BotActivityEntry]) -> some View {
        if !rows.isEmpty {
            HStack(spacing: 7) {
                Text(InterfaceLanguage.text(title))
                Text(verbatim: String(rows.count)).monospacedDigit().foregroundStyle(Theme.quiet)
            }.font(Theme.sans(14, weight: .medium)).padding(.top, 26).padding(.bottom, 10)
            ForEach(rows, id: \.key) { entry in
                row(entry)
                if entry.key != rows.last?.key { Rectangle().fill(Theme.border.opacity(0.7)).frame(height: 0.5).padding(.leading, 70) }
            }
        }
    }
    @ViewBuilder private func row(_ entry: BotActivityEntry) -> some View {
        let value = entry.row
        if let bot = store.botCoworkers.first(where: { $0.id == value["targetID"].string }) {
            let room = store.botRooms.first { $0.id == value["roomID"].string }
            let sender = store.botCoworkers.first { $0.id == value["sourceID"].string }
            Button {
                if let room { store.openBotRoom(room.id) }
                else { store.showBotConversationPreview(bot.id) }
            } label: {
                HStack(spacing: 12) {
                    Group {
                        if let sender, room == nil {
                            BotGroupAvatarView(members: [sender, bot], working: entry.inProgress)
                        } else {
                            BotFigure(bot: bot, state: entry.inProgress ? "working" : "idle", size: 46)
                        }
                    }.frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            if let sender, room == nil {
                                Text(sender.name)
                                CDSIcon(symbol: "ArrowRight", size: 12).foregroundStyle(Theme.quiet)
                            }
                            Text(bot.name)
                        }.font(Theme.sans(14, weight: .medium)).lineLimit(1)
                        Text(room?.name ?? InterfaceLanguage.text("同事间消息"))
                            .font(Theme.sans(12)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    VStack(alignment: .trailing, spacing: 5) {
                        BotActivityStatus(status: entry.status)
                        if let date = entry.date {
                            Text(date, format: .relative(presentation: .numeric, unitsStyle: .abbreviated)).font(Theme.sans(11)).foregroundStyle(Theme.quiet).lineLimit(1)
                        }
                    }
                }.padding(.horizontal, 10).frame(minHeight: 70).contentShape(Rectangle())
            }
            .buttonStyle(ReferenceButtonStyle(radius: 10))
            .disabled(room == nil && (bot.archived || bot.clearing || bot.creating || bot.sessionID.isEmpty))
            .accessibilityIdentifier("bot.delivery." + entry.key)
        }
    }
}

struct BotActivityEntry: Identifiable {
    let row: JSON
    var id: String { row["id"].string }
    var status: String { row["status"].string }
    var key: String { (row["roomID"].string.isEmpty ? "link:" : "room:" + row["roomID"].string + ":") + id }
    var date: Date? {
        let raw = BotRailPreviewEntry.number(row["updatedAt"])
        return raw > 0 ? Date(timeIntervalSince1970: raw > 1e11 ? raw / 1000 : raw) : nil
    }
    var inProgress: Bool { Self.inProgress(status) }
    init(_ row: JSON) { self.row = row }

    static func inProgress(_ status: String) -> Bool {
        ["queued", "claimed", "running", "stopping"].contains(status)
    }

    static func mostRecentDeliveryFirst(_ a: Self, _ b: Self) -> Bool {
        if a.inProgress != b.inProgress { return a.inProgress }
        let aTime = BotRailPreviewEntry.number(a.row["updatedAt"])
        let bTime = BotRailPreviewEntry.number(b.row["updatedAt"])
        return aTime == bTime ? a.id < b.id : aTime > bTime
    }
}

struct BotActivityStatus: View {
    @Environment(\.plaudeReduceMotion) private var reduced
    let status: String
    private var working: Bool { ["claimed", "running", "stopping"].contains(status) }
    private var failed: Bool { ["failed", "ambiguous", "indeterminate"].contains(status) }
    private var label: String {
        switch status {
        case "queued": "已排队"
        case "claimed", "running": "正在处理"
        case "settled": "已回复"
        case "completed", "succeeded": "已完成"
        case "failed": "失败"
        case "cancelled": "已取消"
        case "stopping": "正在停止"
        case "deferred": "等待重试"
        case "ambiguous", "indeterminate": "需要核对执行结果"
        default: "待核验"
        }
    }
    /// Plain inline text, like Claude's own "Thinking…" line: no pill, no
    /// status dot. Live work gets the spark mark and a soft shimmer; failure
    /// is the only state allowed a color, and it stays quiet.
    var body: some View {
        let text = InterfaceLanguage.text(label)
        HStack(spacing: 5) {
            if working {
                SparkLoadingView(size: 11, tint: status == "stopping" ? Theme.secondary : Theme.clay, delay: 0, variant: .inline)
                    .frame(width: 11, height: 11)
                    .accessibilityHidden(true)
                ThinkingShimmer(text: text)
                    .font(Theme.sans(11.5))
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                if failed {
                    CDSIcon(symbol: "Warning", size: 11).foregroundStyle(Theme.clay).accessibilityHidden(true)
                }
                Text(text)
                    .font(Theme.sans(11.5, weight: failed ? .medium : .regular))
                    .foregroundStyle(failed ? Theme.clay : Theme.quiet)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .transition(.opacity)
        .id(working ? "working" : status)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .animation(reduced ? nil : BotMotion.state, value: status)
    }
}

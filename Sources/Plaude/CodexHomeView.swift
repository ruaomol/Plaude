import SwiftUI
import PiKit

/// Quiet, restrained Codex activity overview aligned with CodeActivityOverview's
/// 492pt card rhythm, 6-metric grid, and 26-week Sunday-first calibrated heatmap.
struct CodexHomeView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var showingRecent = false
    @ViewState private var range = 0

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var canonicalWorkspace: String { SessionProjectPath.canonical(store.workspace) }

    private var stats: CodexActivityStats {
        CodexActivityStats(
            threads: store.codex.threads,
            canonicalWorkspace: canonicalWorkspace,
            fallbackModel: store.modelName,
            days: range
        )
    }

    private var recentThreads: [CodexThreadRow] {
        let pool = stats.filteredThreads
        let local = pool.filter { SessionProjectPath.canonical($0.cwd) == canonicalWorkspace }
        if local.count >= 5 { return Array(local.prefix(5)) }
        let localIDs = Set(local.map(\.id))
        let others = pool.filter { !localIDs.contains($0.id) }
        return Array((local + others).prefix(5))
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 4) {
                CodeOverviewChip(title: ui("Overview"), selected: !showingRecent) { showingRecent = false }
                CodeOverviewChip(title: ui("最近会话"), selected: showingRecent) { showingRecent = true }
                if store.codexCatalogLoading {
                    ProviderLoadingView(kind: .codex, label: "正在连接 Codex", size: 15, delay: 0)
                        .padding(.leading, 4)
                }
                Spacer()
                ForEach([0, 30, 7], id: \.self) { days in
                    CodeOverviewChip(title: ui(days == 0 ? "All" : "\(days)d"), selected: range == days) { range = days }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Codex 概览")

            if showingRecent {
                recentList
            } else {
                VStack(spacing: 10) {
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            CodeOverviewMetric(title: ui("Sessions"), value: String(stats.sessions))
                            CodeOverviewMetric(title: ui("当前项目"), value: String(stats.workspaceSessions))
                            CodeOverviewMetric(title: ui("项目数"), value: String(stats.projects))
                        }
                        HStack(spacing: 6) {
                            CodeOverviewMetric(title: ui("Active days"), value: String(stats.activeDays))
                            CodeOverviewMetric(title: ui("Peak hour"), value: stats.peakHour)
                            CodeOverviewMetric(title: ui("当前模型"), value: stats.modelLabel, small: true)
                        }
                    }
                    CodeHeatmap(
                        activity: stats.daily,
                        palette: .codex,
                        locale: store.interfaceLocale,
                        accessibilityTitle: "Codex 每日活动图，过去 26 周"
                    )
                }
            }

            if !store.codex.available && !store.codexCatalogLoading {
                Text(ui("未检测到本机 Codex CLI"))
                    .font(Theme.sans(11))
                    .foregroundStyle(Theme.clay)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: 492, alignment: .leading)
        .background(Theme.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.border.opacity(0.72), lineWidth: 0.6)
        )
        .animation(reduced ? nil : AppMotion.panel, value: showingRecent)
        .animation(reduced ? nil : AppMotion.state, value: range)
    }

    @ViewBuilder private var recentList: some View {
        if recentThreads.isEmpty {
            Text(ui(store.codex.available ? "在下方输入任务即可直接开启新的 Codex 会话。" : "请先安装并登录本机 Codex CLI，随后即可在此直接运行。"))
                .font(Theme.sans(12))
                .foregroundStyle(Theme.quiet)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.border.opacity(0.65), lineWidth: 0.5))
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(recentThreads) { row in
                    CodexRecentThreadRow(
                        row: row,
                        local: SessionProjectPath.canonical(row.cwd) == canonicalWorkspace,
                        locale: store.interfaceLocale
                    ) {
                        Task { await store.openCodexThread(row) }
                    }
                }
            }
            .padding(4)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.border.opacity(0.65), lineWidth: 0.5))
        }
    }
}

/// Real activity aggregation over observed local Codex threads.
private struct CodexActivityStats {
    let filteredThreads: [CodexThreadRow]
    let sessions: Int
    let workspaceSessions: Int
    let projects: Int
    let activeDays: Int
    let peakHour: String
    let modelLabel: String
    let daily: [String: Int]

    init(threads: [CodexThreadRow], canonicalWorkspace: String, fallbackModel: String, days: Int) {
        let calendar = Calendar.current
        let now = Date()
        let cutoff: Date? = days > 0 ? calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) : nil

        let topLevel = threads.filter { $0.parentID.isEmpty }
        var filtered: [CodexThreadRow] = []
        var dailyCounts: [String: Int] = [:]
        var hourCounts: [Int: Int] = [:]
        var projectSet: Set<String> = []
        var modelCounts: [String: Int] = [:]
        var localCount = 0

        for row in topLevel {
            let timestamp = Self.date(from: row.updatedAt)
            if let cutoff, let timestamp, timestamp < cutoff { continue }
            filtered.append(row)
            let canonicalCwd = SessionProjectPath.canonical(row.cwd)
            if !canonicalCwd.isEmpty { projectSet.insert(canonicalCwd) }
            if canonicalCwd == canonicalWorkspace { localCount += 1 }
            if !row.model.isEmpty { modelCounts[row.model, default: 0] += 1 }
            if let timestamp {
                let dayKey = CodeStats.day(timestamp)
                dailyCounts[dayKey, default: 0] += 1
                let hour = calendar.component(.hour, from: timestamp)
                hourCounts[hour, default: 0] += 1
            }
        }

        self.filteredThreads = filtered
        self.sessions = filtered.count
        self.workspaceSessions = localCount
        self.projects = projectSet.count
        self.activeDays = dailyCounts.count
        self.daily = dailyCounts

        if let best = hourCounts.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value })?.key {
            let hour12 = best % 12 == 0 ? 12 : best % 12
            self.peakHour = "\(hour12) \(best < 12 ? "AM" : "PM")"
        } else {
            self.peakHour = "—"
        }

        if !fallbackModel.isEmpty {
            self.modelLabel = fallbackModel
        } else if let topModel = modelCounts.max(by: { $0.value < $1.value })?.key {
            self.modelLabel = topModel
        } else {
            self.modelLabel = "—"
        }
    }

    private static func date(from raw: Double) -> Date? {
        guard raw > 0 else { return nil }
        let seconds = raw > 1e12 ? raw / 1000 : raw
        return Date(timeIntervalSince1970: seconds)
    }
}

private struct CodexRecentThreadRow: View {
    let row: CodexThreadRow
    let local: Bool
    let locale: String
    let open: () -> Void
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var hovered = false

    private var projectLabel: String {
        guard !row.cwd.isEmpty else { return "" }
        return URL(fileURLWithPath: row.cwd).lastPathComponent
    }

    private var relativeTime: String {
        guard row.updatedAt > 0 else { return "" }
        let seconds = row.updatedAt > 1e12 ? row.updatedAt / 1000 : row.updatedAt
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: Date(timeIntervalSince1970: seconds), relativeTo: Date())
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                CDSIcon(symbol: local ? "Code" : "Folder", size: 14)
                    .foregroundStyle(hovered ? Theme.text : Theme.quiet)
                Text(row.title)
                    .font(Theme.sans(12.5))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 6)
                if !local && !projectLabel.isEmpty {
                    Text(projectLabel)
                        .font(Theme.sans(11))
                        .foregroundStyle(Theme.quiet)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 96, alignment: .trailing)
                }
                if !relativeTime.isEmpty {
                    Text(relativeTime)
                        .font(Theme.sans(11))
                        .foregroundStyle(Theme.quiet)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                CDSIcon(symbol: "CaretRight", size: 11)
                    .foregroundStyle(Theme.quiet)
                    .opacity(hovered ? 0.9 : 0)
                    .offset(x: hovered && !reduced ? 1 : 0)
            }
            .padding(.horizontal, 7)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(ReferenceButtonStyle(radius: 7))
        .onHover { hovered = $0 }
        .animation(reduced ? nil : AppMotion.hover, value: hovered)
        .help(row.title)
        .accessibilityLabel(row.title)
    }
}

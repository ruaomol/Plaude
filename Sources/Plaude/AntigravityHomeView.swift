import SwiftUI
import PiKit

/// Quiet Antigravity activity overview aligned with CodeActivityOverview and CodexHomeView.
/// Aggregates observed local Antigravity ACP sessions rather than Pi history.
struct AntigravityHomeView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var showingRecent = false
    @ViewState private var range = 0

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var canonicalWorkspace: String { SessionProjectPath.canonical(store.workspace) }
    private var cliAvailable: Bool { AntigravityACPManager.executableURL() != nil }

    private var stats: AntigravityActivityStats {
        AntigravityActivityStats(
            sessions: store.antigravitySessions,
            canonicalWorkspace: canonicalWorkspace,
            currentModel: store.modelName,
            days: range
        )
    }

    private var recentSessions: [SessionSummary] {
        let pool = stats.filteredSessions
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
                if store.antigravityCatalogLoading {
                    ProviderLoadingView(kind: .antigravity, label: "正在连接 Antigravity", size: 15, delay: 0)
                        .padding(.leading, 4)
                }
                Spacer()
                ForEach([0, 30, 7], id: \.self) { days in
                    CodeOverviewChip(title: ui(days == 0 ? "All" : "\(days)d"), selected: range == days) { range = days }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Antigravity 概览")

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
                        palette: .antigravity,
                        locale: store.interfaceLocale,
                        accessibilityTitle: "Antigravity 每日活动图，过去 26 周"
                    )
                }
            }

            if !cliAvailable && !store.antigravityCatalogLoading {
                Text(ui("未检测到本机 Antigravity CLI（agy）"))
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
        if recentSessions.isEmpty {
            Text(ui(cliAvailable ? "在下方输入任务即可直接开启新的 Antigravity 会话。" : "请先安装并登录本机 Antigravity CLI（agy），随后即可在此直接运行。"))
                .font(Theme.sans(12))
                .foregroundStyle(Theme.quiet)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.border.opacity(0.65), lineWidth: 0.5))
        } else {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(recentSessions) { row in
                    AntigravityRecentSessionRow(
                        row: row,
                        local: SessionProjectPath.canonical(row.cwd) == canonicalWorkspace,
                        locale: store.interfaceLocale
                    ) {
                        Task { await store.openSession(row, duringConnection: true) }
                    }
                }
            }
            .padding(4)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.border.opacity(0.65), lineWidth: 0.5))
        }
    }
}

private struct AntigravityActivityStats {
    let filteredSessions: [SessionSummary]
    let sessions: Int
    let workspaceSessions: Int
    let projects: Int
    let activeDays: Int
    let peakHour: String
    let modelLabel: String
    let daily: [String: Int]

    init(sessions rows: [SessionSummary], canonicalWorkspace: String, currentModel: String, days: Int) {
        let calendar = Calendar.current
        let now = Date()
        let cutoff: Date? = days > 0 ? calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) : nil

        var filtered: [SessionSummary] = []
        var dailyCounts: [String: Int] = [:]
        var hourCounts: [Int: Int] = [:]
        var projectSet: Set<String> = []
        var localCount = 0

        for row in rows {
            let timestamp = Self.parseDate(row.updatedAt)
            if let cutoff, let timestamp, timestamp < cutoff { continue }
            filtered.append(row)
            let canonicalCwd = SessionProjectPath.canonical(row.cwd)
            if !canonicalCwd.isEmpty { projectSet.insert(canonicalCwd) }
            if canonicalCwd == canonicalWorkspace { localCount += 1 }
            if let timestamp {
                let dayKey = CodeStats.day(timestamp)
                dailyCounts[dayKey, default: 0] += 1
                let hour = calendar.component(.hour, from: timestamp)
                hourCounts[hour, default: 0] += 1
            }
        }

        self.filteredSessions = filtered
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

        self.modelLabel = currentModel.isEmpty ? "—" : currentModel
    }

    static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let number = Double(trimmed), number > 0 {
            let seconds = number > 1e12 ? number / 1000 : number
            return Date(timeIntervalSince1970: seconds)
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: trimmed) { return d }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: trimmed)
    }
}

private struct AntigravityRecentSessionRow: View {
    let row: SessionSummary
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
        guard let date = AntigravityActivityStats.parseDate(row.updatedAt) else { return "" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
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

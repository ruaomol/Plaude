import SwiftUI
import PiKit

/// Original landing stats: 480-wide surface, six metrics, 26 Sunday-first
/// weeks, and model input/output shares. All values come from observed history.
struct CodeActivityOverview: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Namespace private var tabSelection
    @Namespace private var rangeSelection
    @ViewState private var models = false
    @ViewState private var range = 0
    @ViewState private var allModels = false
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    var body: some View {
        let data = CodeStats(records: store.sessionRecords.values.filter { $0.mode == .code }.map {
            CodeActivityRecord(messageCount: $0.messageCount ?? 0, totalTokens: $0.totalTokens ?? 0, inputTokens: $0.inputTokens ?? 0, outputTokens: $0.outputTokens ?? 0,
                               model: $0.model, updatedAt: $0.updatedAt, messageTimes: $0.messageTimes ?? $0.userTimes ?? [], activity: $0.activity ?? [:], usageSamples: $0.usageSamples ?? [])
        }, days: range)
        VStack(spacing: 14) {
            HStack(spacing: 4) {
                CodeOverviewChip(title: ui("Overview"), selected: !models, highlight: tabSelection) { models = false }
                CodeOverviewChip(title: ui("Models"), selected: models, highlight: tabSelection) { models = true }
                Spacer(minLength: 0)
                ForEach([0, 30, 7], id: \.self) { days in
                    CodeOverviewChip(title: ui(days == 0 ? "All" : "\(days)d"), selected: range == days, highlight: rangeSelection) { range = days }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Code 使用统计")

            if models {
                modelUsage(data)
                    .transition(AppMotion.detail(reduced: reduceMotion))
            }
            else {
                VStack(spacing: 10) {
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            CodeOverviewMetric(title: ui("Sessions"), value: String(data.sessions))
                            CodeOverviewMetric(title: ui("Messages"), value: data.messages.formatted())
                            CodeOverviewMetric(title: ui("Total tokens"), value: (data.partialTokens ? "≥" : "") + compact(data.total))
                        }
                        HStack(spacing: 6) {
                            CodeOverviewMetric(title: ui("Active days"), value: String(data.activeDays))
                            CodeOverviewMetric(title: ui("Peak hour"), value: data.peakHour)
                            CodeOverviewMetric(title: ui("Favorite model"), value: data.models.first?.name ?? "—", small: true)
                        }
                    }
                    CodeHeatmap(activity: data.daily, palette: .plaude, locale: store.interfaceLocale, range: range)
                }
                .transition(AppMotion.detail(reduced: reduceMotion, forward: false))
            }
            if data.partialTokens {
                Text("部分历史用量缺少逐日明细，仅计入此范围内可确认的 token。")
                    .font(Theme.sans(10.5)).foregroundStyle(Theme.quiet).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: 492)
        .background(Theme.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.border.opacity(0.72), lineWidth: 0.6)
        )
        .animation(reduceMotion ? nil : AppMotion.layout, value: models)
        .animation(reduceMotion ? nil : AppMotion.state, value: range)
    }

    private func modelUsage(_ data: CodeStats) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(data.chartDays.enumerated()), id: \.element) { index, day in
                    let total = data.modelDaily[day]?.values.reduce(0, +) ?? 0
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        ForEach(Array(data.models.enumerated().reversed()), id: \.element.name) { index, model in
                            let count = data.modelDaily[day]?[model.name] ?? 0
                            if count > 0 { Rectangle().fill(modelColor(index)).frame(height: 110 * Double(count) / Double(max(1, data.chartMax))) }
                        }
                    }.frame(maxWidth: .infinity).background(alignment: .bottom) { Rectangle().fill(Theme.border.opacity(0.6)).frame(height: 0.5) }
                        .modifier(CodeChartColumn(index: index))
                        .modifier(HomeHoverSurface(radius: 3))
                        .help("\(day)：\(total.formatted()) tokens")
                }
            }.frame(height: 120).accessibilityLabel("按日和模型分组的 token 用量")
            HStack {
                Text(data.chartDays.first ?? ""); Spacer(); Text(data.chartDays.last ?? "")
            }.font(Theme.sans(9.5)).foregroundStyle(Theme.quiet).padding(.bottom, 3)
            ForEach(Array(data.models.prefix(allModels ? data.models.count : 6).enumerated()), id: \.element.name) { index, model in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(modelColor(index)).frame(width: 8, height: 8)
                    Text(model.name).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(compact(model.input)) in · \(compact(model.output)) out").foregroundStyle(Theme.quiet)
                    Text(String(format: "%.1f%%", Double(model.total) / Double(max(1, data.total)) * 100)).frame(width: 47, alignment: .trailing)
                }.font(Theme.sans(11)).monospacedDigit().modifier(HomeHoverSurface())
            }
            if data.models.isEmpty { Text("No model usage in this range").font(Theme.sans(12)).foregroundStyle(Theme.quiet) }
            if data.models.count > 6 {
                Button(allModels ? ui("Show less") : InterfaceLanguage.format("Show %lld more", locale: store.interfaceLocale, data.models.count - 6)) { allModels.toggle() }.buttonStyle(MotionButtonStyle()).font(Theme.sans(11)).foregroundStyle(Theme.quiet)
            }
        }
    }
    private func modelColor(_ index: Int) -> Color {
        let stops: [UInt] = [0xC6613F, 0xD97757, 0x275681, 0x527850, 0x7A68A6, 0x898781]
        return Color(hex: stops[index % stops.count])
    }
    private func compact(_ value: Int) -> String {
        value < 1000 ? String(value) : value < 1_000_000 ? String(format: "%.1fk", Double(value) / 1000) : String(format: "%.1fM", Double(value) / 1_000_000)
    }
}

/// Shared refined Claude metric tile used across Plaude, Codex, and Antigravity home cards.
struct CodeOverviewMetric: View {
    let title: String
    let value: String
    var small = false
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(Theme.sans(11))
                .foregroundStyle(Theme.quiet)
                .lineLimit(1)
            Text(value)
                .font(Theme.sans(small ? 12 : 13.5, weight: small ? .medium : .semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Theme.border.opacity(0.65), lineWidth: 0.5)
        )
        .modifier(HomeHoverSurface(radius: 8))
    }
}

/// Shared quiet pill chip for Code home tabs and date-range controls.
struct CodeOverviewChip: View {
    let title: String
    let selected: Bool
    var highlight: Namespace.ID?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.sans(12, weight: selected ? .medium : .regular))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background {
                    if selected {
                        let rect = RoundedRectangle(cornerRadius: 6, style: .continuous)
                        let plate = rect.fill(Theme.surface).overlay(rect.stroke(Theme.border.opacity(0.75), lineWidth: 0.5))
                        if let highlight { plate.matchedGeometryEffect(id: "selection", in: highlight) }
                        else { plate }
                    }
                }
        }
        .buttonStyle(MotionButtonStyle())
        .foregroundStyle(selected ? Theme.text : Theme.quiet)
        .modifier(HomeHoverSurface(radius: 6))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Refactored 26-week Sunday-first activity heatmap with calibrated light/dark
/// provider palettes, month labels, live hover readout, and intensity legend.
struct CodeHeatmap: View {
    enum Palette {
        case plaude, codex, antigravity

        func color(level: Int, dark: Bool) -> Color {
            switch self {
            case .plaude:
                let light: [UInt] = [0xF3DDD3, 0xE6B19C, 0xD98464, 0xC6613F]
                let darks: [UInt] = [0x472A20, 0x733C29, 0xA45034, 0xDF7D5B]
                return Color(hex: (dark ? darks : light)[max(0, min(3, level - 1))])
            case .codex:
                // OpenAI Codex periwinkle-indigo cloud + GPT龙娘 lavender-pearl palette
                let light: [UInt] = [0xE4E7FF, 0xB3BCFD, 0x7A88FA, 0x465AF4]
                let darks: [UInt] = [0x222854, 0x384499, 0x5C6DF2, 0xA3ADFF]
                return Color(hex: (dark ? darks : light)[max(0, min(3, level - 1))])
            case .antigravity:
                // Obsidian Prism multi-hue gradient: ice sky-blue -> periwinkle -> lavender-violet -> royal purple
                let light: [UInt] = [0xDBEAFE, 0x93C5FD, 0xA78BFA, 0x6D28D9]
                let darks: [UInt] = [0x1E2D52, 0x3B5FD4, 0x7C3AED, 0xC084FC]
                return Color(hex: (dark ? darks : light)[max(0, min(3, level - 1))])
            }
        }
    }

    let activity: [String: Int]
    var palette: Palette = .plaude
    var locale: String = InterfaceLanguage.current
    var range = 0
    var accessibilityTitle: String = "Code 每日活动图，过去 26 周"
    var tooltipText: ((String, Int) -> String)? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var hoveredCell: (day: String, count: Int)? = nil

    private var dark: Bool { colorScheme == .dark }
    private var emptyFill: Color { dark ? Color.white.opacity(0.055) : Color(hex: 0x0B0B0B).opacity(0.055) }
    private var emptyBorder: Color { dark ? Color.white.opacity(0.06) : Color(hex: 0x0B0B0B).opacity(0.05) }

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }

    private func level(for count: Int, peak: Int) -> Int {
        guard count > 0 else { return 0 }
        let ratio = Double(count) / Double(max(1, peak))
        if ratio <= 0.25 { return 1 }
        if ratio <= 0.50 { return 2 }
        if ratio <= 0.75 { return 3 }
        return 4
    }

    private func monthLabels(start: Date, today: Date, calendar: Calendar) -> [(week: Int, label: String)] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.dateFormat = locale.hasPrefix("en") ? "MMM" : "M月"
        var labels: [(Int, String)] = []
        var lastMonth = -1
        for week in 0..<26 {
            guard let weekStart = calendar.date(byAdding: .day, value: week * 7, to: start), weekStart <= today else { continue }
            // Attribute the week to the month of its Wednesday (mid-week) so partial first weeks don't steal the next month's slot.
            let sampleDate = calendar.date(byAdding: .day, value: 3, to: weekStart) ?? weekStart
            let anchor = min(sampleDate, today)
            let month = calendar.component(.month, from: anchor)
            if month != lastMonth {
                if let prev = labels.last, week - prev.0 < 3 {
                    lastMonth = month
                    continue
                }
                labels.append((week, formatter.string(from: anchor)))
                lastMonth = month
            }
        }
        return labels
    }

    private func readout(_ cell: (day: String, count: Int)) -> String {
        if let tooltipText { return tooltipText(cell.day, cell.count) }
        if cell.count == 0 {
            return InterfaceLanguage.format("%@ · 无活动", locale: locale, cell.day)
        }
        return InterfaceLanguage.format("%@ · %lld 次活动", locale: locale, cell.day, cell.count)
    }

    var body: some View {
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        let saturday = calendar.date(byAdding: .day, value: 7 - calendar.component(.weekday, from: today), to: today) ?? today
        let start = calendar.date(byAdding: .day, value: -181, to: saturday) ?? today
        let cutoff = range > 0 ? calendar.date(byAdding: .day, value: 1 - range, to: today) : nil
        let peak = activity.values.max() ?? 1
        let months = monthLabels(start: start, today: today, calendar: calendar)

        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                let gap: CGFloat = 3
                let cell = max(4, floor((geometry.size.width - gap * 25) / 26))
                let gridWidth = cell * 26 + gap * 25
                let step = cell + gap
                VStack(alignment: .leading, spacing: 6) {
                    ZStack(alignment: .topLeading) {
                        Color.clear.frame(width: gridWidth, height: 12)
                        ForEach(months, id: \.week) { item in
                            Text(item.label)
                                .font(Theme.sans(9.5))
                                .foregroundStyle(Theme.quiet)
                                .fixedSize()
                                .offset(x: CGFloat(item.week) * step)
                        }
                    }

                    HStack(alignment: .top, spacing: gap) {
                        ForEach(0..<26, id: \.self) { week in
                            VStack(spacing: gap) {
                                ForEach(0..<7, id: \.self) { day in
                                    let date = calendar.date(byAdding: .day, value: week * 7 + day, to: start) ?? today
                                    let key = CodeStats.day(date), count = activity[key] ?? 0
                                    let lvl = level(for: count, peak: peak)
                                    let isActive = date <= today
                                    HeatmapTile(
                                        fill: !isActive ? .clear : lvl > 0 ? palette.color(level: lvl, dark: dark) : emptyFill,
                                        border: !isActive || lvl > 0 ? .clear : emptyBorder,
                                        size: cell,
                                        active: isActive,
                                        onHoverChange: { inside in
                                            if inside { hoveredCell = (key, count) }
                                            else if hoveredCell?.day == key { hoveredCell = nil }
                                        }
                                    )
                                    .opacity(date < (cutoff ?? start) && hoveredCell?.day != key ? 0.36 : 1)
                                    .help(isActive ? readout((key, count)) : "")
                                }
                            }
                        }
                    }
                }
            }
            .frame(height: 140)

            HStack(spacing: 6) {
                Text(hoveredCell.map(readout) ?? ui("过去 26 周"))
                    .font(Theme.sans(10.5))
                    .foregroundStyle(hoveredCell != nil ? Theme.secondary : Theme.quiet)
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.opacity)
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Text(ui("少")).font(Theme.sans(9.5)).foregroundStyle(Theme.quiet)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(emptyFill)
                        .overlay(RoundedRectangle(cornerRadius: 2, style: .continuous).stroke(emptyBorder, lineWidth: 0.5))
                        .frame(width: 8, height: 8)
                    ForEach(1...4, id: \.self) { lvl in
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(palette.color(level: lvl, dark: dark))
                            .frame(width: 8, height: 8)
                    }
                    Text(ui("多")).font(Theme.sans(9.5)).foregroundStyle(Theme.quiet)
                }
            }
            .animation(reduced ? nil : AppMotion.hover, value: hoveredCell?.day)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Theme.border.opacity(0.65), lineWidth: 0.5)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
    }
}

/// Only the model bars grow on entry. Activity cells always keep their
/// original geometry so the pointer, day readout and grid remain aligned.
private struct CodeChartColumn: ViewModifier {
    let index: Int
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var arrived = false
    func body(content: Content) -> some View {
        let settled = reduced || arrived
        content
            .scaleEffect(x: 1, y: settled ? 1 : 0.04, anchor: .bottom)
            .opacity(settled ? 1 : 0.22)
            .animation(reduced ? nil : .spring(response: 0.34, dampingFraction: 0.79)
                .delay(0.010 * Double(index)), value: arrived)
            .onAppear { arrived = true }
    }
}

private struct HeatmapTile: View {
    let fill: Color
    let border: Color
    let size: CGFloat
    let active: Bool
    var onHoverChange: ((Bool) -> Void)? = nil
    var body: some View {
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(fill)
            .overlay(
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .stroke(border, lineWidth: 0.5)
            )
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .onHover { inside in
                if active { onHoverChange?(inside) }
            }
    }
}

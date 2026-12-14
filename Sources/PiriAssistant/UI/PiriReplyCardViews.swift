import AppKit
import Combine
import SwiftUI

extension View {
    func piriReplyInset(cornerRadius: CGFloat = 16) -> some View {
        modifier(PiriReplyInset(cornerRadius: cornerRadius))
    }
}

private struct PiriReplyInset: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let emphasized = reduceTransparency || contrast == .increased
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let border = emphasized ? palette.inkSecondary.opacity(0.30) : palette.ink.opacity(palette.isDark ? 0.10 : 0.065)
        content
            .tint(palette.clay)
            .background {
                shape.fill(palette.card)
                    .overlay(shape.strokeBorder(border, lineWidth: emphasized ? 0.9 : 0.65))
                    .allowsHitTesting(false)
            }
    }
}

struct PiriReplyCardView: View {
    let card: PiriReplyCard
    var inWorkspace = false
    @ObservedObject var scheduleActions: PiriScheduleCardActions = .shared

    var body: some View {
        cardContent
    }

    @ViewBuilder
    private var cardContent: some View {
        switch card {
        case .weather(let value):
            if inWorkspace { PiriWorkspaceWeatherCard(value: value) }
            else { WeatherCard(value: value) }
        case .files(let value): PiriFilesReplyCard(value: value)
        case .calculation(let value): PiriCalculationReplyCard(value: value)
        case .schedule(let value): ScheduleCard(value: value, actions: scheduleActions)
        case .mailCalendarChange(let value): MailCalendarChangeCard(value: value)
        case .action(let value): ActionCard(value: value)
        case .handoff(let value): CuetHandoffCard(handoff: value)
        case .worldTime(let value): PiriWorldTimeReplyCard(value: value)
        case .definition(let value): PiriDefinitionReplyCard(value: value)
        case .link: EmptyView()
        }
    }
}

private struct MailCalendarChangeCard: View {
    let value: PiriMailCalendarChange
    @ViewState private var isApplying = false
    @ViewState private var isApplied = false
    @ViewState private var failure: String? = nil
    @Environment(\.colorScheme) private var colorScheme
    @CuetReducedMotion private var reduceMotion
    @Environment(\.piriReplySoundCue) private var playSoundCue

    private var savePhase: CuetDuetActionPill.Phase {
        if isApplying { return .busy }
        if isApplied { return .done }
        return .idle
    }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            CuetCardHeading(symbol: "calendar", title: value.title, detail: isApplied ? "已保存到日历" : "日历变更")
            CuetCardRows {
                Text(interval(value.start, value.end, zone: value.timeZone))
                    .font(CuetFont.sans(12.5, weight: .medium))
                    .foregroundStyle(palette.ink)
                if let original = value.original {
                    Text("原时间  \(interval(original.start, original.end, zone: original.timeZone))")
                        .font(CuetFont.sans(11))
                        .foregroundStyle(palette.inkMuted)
                        .strikethrough(true, color: palette.inkMuted.opacity(0.65))
                }
                if !value.quote.isEmpty {
                    Rectangle().fill(palette.divider).frame(height: 0.5).padding(.vertical, 2)
                    Text(value.quote)
                        .font(CuetFont.sans(11.5))
                        .foregroundStyle(palette.inkSecondary)
                        .lineSpacing(2.5)
                        .plaudeSelectableText()
                }
            }

            HStack(spacing: 8) {
                CuetDuetActionPill(
                    title: "查看原邮件",
                    primary: false,
                    phase: .idle,
                    dimmed: isApplied,
                    height: 36
                ) {
                    playSoundCue(.messageTap, 0.80)
                    NSWorkspace.shared.open(value.source)
                }
                .help(value.subject)

                CuetDuetActionPill(
                    title: isApplied ? "已保存" : "保存到日历",
                    primary: true,
                    phase: savePhase,
                    height: 36
                ) {
                    apply()
                }
                .disabled(isApplying || isApplied)
            }

            if let failure {
                Text(failure)
                    .font(CuetFont.sans(11))
                    .foregroundStyle(palette.danger)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .piriReplyInset()
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.28), value: isApplied)
    }

    private func apply() {
        guard !isApplying, !isApplied else { return }
        isApplying = true
        failure = nil
        playSoundCue(.confirm, 0.72)
        Task { @MainActor in
            defer { isApplying = false }
            do {
                try await PiriAgenda().commitMailChange(value)
                isApplied = true
                playSoundCue(.actionDone, 0.78)
            } catch {
                failure = error.localizedDescription
                playSoundCue(.failure, 0.75)
            }
        }
    }

    private func interval(_ start: Date, _ end: Date, zone: TimeZone) -> String {
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.timeZone = zone
        let abbreviation = zone.abbreviation(for: start) ?? zone.identifier
        return formatter.string(from: start, to: end) + " " + abbreviation
    }
}

private struct WeatherCard: View {
    let value: PiriReplyCard.Weather
    @ViewState private var expanded = false
    @Environment(\.colorScheme) private var colorScheme

    private let previewCount = 3
    private var hasHourly: Bool { !value.hourlyForecasts.isEmpty }
    private var hasMore: Bool { hasHourly || value.dailyForecasts.count > previewCount }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let primarySymbol = value.current?.symbol ?? value.summaryForecast?.symbol ?? "cloud.sun"
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                CuetCardHeading(symbol: primarySymbol, title: value.place)
                if value.current == nil, hasHourly, let summary = value.summaryForecast {
                    Text(Self.dateLabel(summary.time))
                        .font(CuetFont.sans(10.5, weight: .medium))
                        .foregroundStyle(palette.inkMuted)
                        .monospacedDigit()
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if let condition = value.current, let temperature = condition.temperature {
                    Text(Self.temperature(temperature))
                        .font(CuetFont.serif(36, weight: .regular))
                        .foregroundStyle(palette.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .accessibilityLabel(temperature.formatted() + " 摄氏度")
                } else if let forecast = value.summaryForecast, hasHourly, forecast.low != nil || forecast.high != nil {
                    Text(Self.range(forecast))
                        .font(CuetFont.serif(forecast.isHourly ? 34 : 26, weight: .regular))
                        .foregroundStyle(palette.ink)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .accessibilityLabel(Self.range(forecast) + " 摄氏度")
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(value.current?.title ?? value.summaryForecast?.title ?? "天气预报")
                        .font(CuetFont.sans(13, weight: .medium))
                        .foregroundStyle(palette.ink)
                    if let first = value.dailyForecasts.first, first.high != nil || first.low != nil {
                        Text(Self.range(first))
                            .font(CuetFont.sans(11))
                            .monospacedDigit()
                            .foregroundStyle(palette.inkMuted)
                    }
                }
                Spacer(minLength: 4)
            }
            .accessibilityElement(children: .combine)

            if !value.forecast.isEmpty {
                CuetCardRows {
                    if !hasHourly { forecastRows(value.dailyForecasts.prefix(previewCount), palette: palette) }
                    if hasMore {
                        VStack(alignment: .leading, spacing: 0) {
                            PiriReplyDisclosure(
                                expanded: expanded,
                                summary: hasHourly ? "展开分时预报" : "展开 \(value.dailyForecasts.count) 条预报"
                            ) {
                                expanded.toggle()
                            }
                            PiriReplyDisclosureRegion(expanded: expanded) {
                                VStack(alignment: .leading, spacing: 6) {
                                    if hasHourly {
                                        PiriWeatherHourlyDetails(forecasts: value.hourlyForecasts)
                                        if !value.dailyForecasts.isEmpty {
                                            PiriWeatherSectionTitle(title: "逐日预报").padding(.top, 4)
                                            forecastRows(value.dailyForecasts[...], palette: palette)
                                        }
                                    } else {
                                        forecastRows(value.dailyForecasts.dropFirst(previewCount), palette: palette)
                                    }
                                }
                                .padding(.top, 6)
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .piriReplyInset()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("天气")
    }

    private func forecastRows(_ forecasts: ArraySlice<PiriReplyCard.Weather.Forecast>, palette: CuetPalette) -> some View {
        ForEach(Array(forecasts.enumerated()), id: \.element.id) { index, day in
            VStack(spacing: 5) {
                if index > 0 { Rectangle().fill(palette.divider).frame(height: 0.5) }
                HStack(spacing: 6) {
                    Text(Self.dateLabel(day.time))
                        .foregroundStyle(palette.inkSecondary)
                        .frame(width: 58, alignment: .leading)
                    weatherSymbol(day.symbol)
                        .foregroundStyle(palette.clay)
                        .frame(width: 17)
                    Text(day.title)
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if let rain = day.rain, rain > 0 {
                        Text(rain.formatted(.number.precision(.fractionLength(0))) + "%")
                            .foregroundStyle(palette.clayDeep)
                            .monospacedDigit()
                            .accessibilityLabel("降水概率 " + rain.formatted() + "%")
                    }
                    Text(Self.range(day))
                        .foregroundStyle(palette.ink)
                        .monospacedDigit()
                        .fixedSize()
                }
                .font(CuetFont.sans(11.5))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func weatherSymbol(_ name: String) -> some View {
        Image(systemName: name).symbolRenderingMode(.hierarchical).accessibilityHidden(true)
    }

    static func temperature(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0))) + "°"
    }

    static func range(_ day: PiriReplyCard.Weather.Forecast) -> String {
        switch (day.low, day.high) {
        case let (low?, high?) where low != high: temperature(low) + " – " + temperature(high)
        case let (low?, _): temperature(low)
        case let (_, high?): temperature(high)
        default: "—"
        }
    }

    static func dateLabel(_ time: String) -> String {
        let parts = time.split(separator: "T", maxSplits: 1)
        guard let stamp = parts.first else { return time }
        let date = stamp.split(separator: "-")
        guard date.count == 3, let month = Int(date[1]), let day = Int(date[2]) else { return time }
        let dayLabel = "\(month)/\(day)"
        return parts.count == 2 ? dayLabel + " " + String(parts[1]) : dayLabel
    }
}

private struct PiriWorkspaceWeatherCard: View {
    let value: PiriReplyCard.Weather
    @ViewState private var expanded = false

    @Environment(\.colorScheme) private var colorScheme
    @CuetReducedMotion private var reduceMotion
    @Environment(\.piriBeginReplyDisclosure) private var beginDisclosure
    @Environment(\.piriReplySoundCue) private var playSoundCue

    private var firstDay: PiriReplyCard.Weather.Forecast? { value.dailyForecasts.first }
    private var symbol: String { value.current?.symbol ?? value.summaryForecast?.symbol ?? "cloud.sun" }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if value.forecast.isEmpty {
                summary(palette: palette)
            } else {
                Button {
                    beginDisclosure()
                    playSoundCue(expanded ? .panelCollapse : .panelExpand, 0.72)
                    withAnimation(reduceMotion ? nil : PiriReplyDisclosureRegionMotion.animation) { expanded.toggle() }
                } label: {
                    summary(palette: palette)
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(palette.inkMuted)
                                .rotationEffect(.degrees(expanded ? 180 : 0))
                                .padding(.top, 16)
                                .padding(.trailing, 16)
                                .accessibilityHidden(true)
                        }
                        .contentShape(shape)
                }
                .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.99))
                .accessibilityHint(
                    expanded ? "收起预报"
                        : (value.hourlyForecasts.isEmpty ? "展开逐日预报" : "展开分时预报")
                )
                PiriReplyDisclosureRegion(expanded: expanded) {
                    forecast(palette: palette)
                }
                .accessibilityHidden(!expanded)
            }
        }
        .piriReplyInset(cornerRadius: 20)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("天气")
    }

    private func summary(palette: CuetPalette) -> some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    CuetAppGlyph(symbol: symbol, size: 18, tint: palette.clay)
                    Text(verbatim: value.place)
                        .font(CuetFont.sans(13, weight: .semibold))
                        .foregroundStyle(palette.inkSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let temperature = value.current?.temperature {
                    Text(WeatherCard.temperature(temperature))
                        .font(CuetFont.serif(42, weight: .regular))
                        .foregroundStyle(palette.ink)
                        .contentTransition(.numericText())
                        .accessibilityLabel(temperature.formatted() + " 摄氏度")
                } else if value.current == nil, let forecast = value.summaryForecast {
                    Text(WeatherCard.range(forecast))
                        .font(CuetFont.serif(30, weight: .regular))
                        .foregroundStyle(palette.ink)
                        .minimumScaleFactor(0.8)
                        .lineLimit(1)
                    Text(WeatherCard.dateLabel(forecast.time))
                        .font(CuetFont.sans(11))
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 3) {
                Text(value.current?.title ?? value.summaryForecast?.title ?? "天气预报")
                    .font(CuetFont.sans(13, weight: .medium))
                    .foregroundStyle(palette.ink)
                if value.current != nil, let day = firstDay, let high = day.high, let low = day.low {
                    Text("高 \(WeatherCard.temperature(high))  低 \(WeatherCard.temperature(low))")
                        .font(CuetFont.sans(11))
                        .foregroundStyle(palette.inkMuted)
                }
            }
            .padding(.top, value.forecast.isEmpty ? 0 : 12)
        }
        .monospacedDigit()
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(minHeight: 88)
        .accessibilityElement(children: .combine)
    }

    private func forecast(palette: CuetPalette) -> some View {
        CuetCardRows {
            if !value.hourlyForecasts.isEmpty {
                PiriWeatherHourlyDetails(forecasts: value.hourlyForecasts)
                if !value.dailyForecasts.isEmpty {
                    PiriWeatherSectionTitle(title: "逐日预报").padding(.top, 4)
                }
            }
            ForEach(Array(value.dailyForecasts.enumerated()), id: \.element.id) { index, day in
                VStack(spacing: 5) {
                    if index > 0 { Rectangle().fill(palette.divider).frame(height: 0.5) }
                    HStack(spacing: 6) {
                        Text(WeatherCard.dateLabel(day.time))
                            .foregroundStyle(palette.inkSecondary)
                            .monospacedDigit()
                        Image(systemName: day.symbol)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(palette.clay)
                            .frame(width: 18)
                            .accessibilityHidden(true)
                        Text(day.title)
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if let rain = day.rain, rain > 0 {
                            Text(rain.formatted(.number.precision(.fractionLength(0))) + "%")
                                .foregroundStyle(palette.clayDeep)
                                .monospacedDigit()
                                .accessibilityLabel("降水概率 " + rain.formatted() + "%")
                        }
                        Text(WeatherCard.range(day))
                            .foregroundStyle(palette.ink)
                            .monospacedDigit()
                            .fixedSize()
                    }
                    .font(CuetFont.sans(11.5))
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
    }
}

private struct PiriWeatherSectionTitle: View {
    let title: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(title)
            .font(CuetFont.sans(10.5, weight: .semibold))
            .foregroundStyle(CuetPalette.resolve(isDark: colorScheme == .dark).inkMuted)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct PiriWeatherHourlyDetails: View {
    typealias Forecast = PiriReplyCard.Weather.Forecast
    let forecasts: [Forecast]
    var multicolor = false
    @Environment(\.colorScheme) private var colorScheme

    private var byDay: [String: [Forecast]] {
        Dictionary(grouping: forecasts) { String($0.time.prefix(while: { $0 != "T" })) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PiriWeatherSectionTitle(title: "分时预报")
            let groups = byDay
            ViewThatFits(in: .horizontal) {
                strip(groups).fixedSize(horizontal: true, vertical: false)
                ScrollView(.horizontal) {
                    strip(groups).padding(.bottom, 4)
                }
                .scrollIndicators(.automatic)
            }
        }
    }

    private func strip(_ groups: [String: [Forecast]]) -> some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        return HStack(alignment: .top, spacing: 14) {
            ForEach(groups.keys.sorted(), id: \.self) { date in
                VStack(alignment: .leading, spacing: 5) {
                    Text(WeatherCard.dateLabel(date))
                        .font(CuetFont.sans(11, weight: .medium))
                        .foregroundStyle(palette.inkSecondary)
                        .monospacedDigit()
                        .accessibilityAddTraits(.isHeader)
                    HStack(alignment: .top, spacing: 3) {
                        ForEach(groups[date, default: []].sorted { $0.time < $1.time }) { hour in
                            sample(hour, palette: palette)
                        }
                    }
                }
            }
        }
    }

    private func sample(_ hour: Forecast, palette: CuetPalette) -> some View {
        let clock = hour.time.split(separator: "T", maxSplits: 1).last.map { String($0.prefix(5)) } ?? hour.time
        return VStack(spacing: 3) {
            Text(clock)
                .font(CuetFont.sans(10.5, weight: .medium))
                .foregroundStyle(palette.inkMuted)
                .monospacedDigit()
            Image(systemName: hour.symbol)
                .font(.system(size: 15))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(palette.clay)
                .frame(height: 18)
                .accessibilityHidden(true)
            Text(WeatherCard.range(hour))
                .font(CuetFont.sans(13.5, weight: .medium))
                .foregroundStyle(palette.ink)
                .monospacedDigit()
                .lineLimit(1)
            Text(hour.title)
                .font(CuetFont.sans(10))
                .foregroundStyle(palette.inkSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let rain = hour.rain {
                let percentage = rain.formatted(.number.precision(.fractionLength(0))) + "%"
                Text(percentage)
                    .font(CuetFont.sans(9.5))
                    .foregroundStyle(palette.clayDeep)
                    .monospacedDigit()
                    .accessibilityLabel("降水概率 " + percentage)
            }
        }
        .frame(width: 56)
        .accessibilityElement(children: .combine)
    }
}

/// Reminders commit to the native store. Calendar checkmarks are Piri annotations.
@MainActor
final class PiriScheduleCardActions: ObservableObject {
    typealias Item = PiriReplyCard.Schedule.Item
    typealias UpdateReminder = @MainActor (Item.ReminderOccurrence, Bool) async throws -> Bool

    static let shared = PiriScheduleCardActions()
    private static let eventKey = "piri.schedule.handledEvents"

    @Published private(set) var pending: Set<Item.CompletionTarget> = []
    @Published private var handledEvents: Set<Item.CalendarOccurrence>
    private let reminderUpdates = PassthroughSubject<(Item.ReminderOccurrence, Bool), Never>()
    private let preferences: UserDefaults
    private let updateReminder: UpdateReminder

    var confirmedReminderCompletions: AnyPublisher<(Item.ReminderOccurrence, Bool), Never> {
        reminderUpdates.eraseToAnyPublisher()
    }

    init(preferences: UserDefaults = .standard, updateReminder: UpdateReminder? = nil) {
        self.preferences = preferences
        self.handledEvents = preferences.data(forKey: Self.eventKey).flatMap {
            try? JSONDecoder().decode(Set<Item.CalendarOccurrence>.self, from: $0)
        } ?? []
        if let updateReminder {
            self.updateReminder = updateReminder
        } else {
            let agenda = PiriAgenda()
            self.updateReminder = { target, completed in
                try await agenda.setReminderCompletion(target, completed: completed)
            }
        }
    }

    func isHandled(_ occurrence: Item.CalendarOccurrence) -> Bool {
        handledEvents.contains(occurrence)
    }

    func setCompleted(_ completed: Bool, for target: Item.CompletionTarget) async throws -> Bool {
        switch target {
        case .calendar(let occurrence):
            var next = handledEvents
            if completed { next.insert(occurrence) } else { next.remove(occurrence) }
            if next != handledEvents {
                preferences.set(try JSONEncoder().encode(next), forKey: Self.eventKey)
                handledEvents = next
            }
            return completed
        case .reminder(let occurrence):
            guard pending.insert(target).inserted else { throw Failure.busy }
            defer { pending.remove(target) }
            let confirmed = try await updateReminder(occurrence, completed)
            // Only mounted cards receive updates. A new query starts with its native snapshot.
            reminderUpdates.send((occurrence, confirmed))
            return confirmed
        }
    }

    private enum Failure: LocalizedError {
        case busy
        var errorDescription: String? { "这条提醒正在同步。" }
    }
}

private struct ScheduleCard: View {
    typealias Item = PiriReplyCard.Schedule.Item
    let value: PiriReplyCard.Schedule
    @ObservedObject var actions: PiriScheduleCardActions
    @ViewState private var expanded = false
    @ViewState private var reminderCompletions: [Item.ReminderOccurrence: Bool] = [:]
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.piriReplySoundCue) private var playSoundCue
    private let previewCount = 4

    private var status: String? {
        // Completion is a live row state. A generic creation receipt can stay in the header.
        value.kind == .reminders && value.status == "已完成" ? nil : value.status
    }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CuetCardHeading(symbol: value.kind.symbol, title: value.kind.title)
                if let status {
                    Text(status).font(CuetFont.sans(12)).foregroundStyle(palette.inkMuted).fixedSize()
                }
                if let app = value.kind.app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
                    Button {
                        playSoundCue(.messageTap, 0.84)
                        NSWorkspace.shared.open(url)
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.inkSecondary)
                            .frame(width: 24, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.95))
                    .help("打开" + value.kind.title)
                    .accessibilityLabel("打开" + value.kind.title)
                }
            }
            if value.items.isEmpty {
                Text("没有项目").font(CuetFont.sans(12)).foregroundStyle(palette.inkMuted)
            } else {
                CuetCardRows {
                    if value.kind == .calendar, value.items.contains(where: { $0.completionTarget != nil }) {
                        Text("Plaude 本地标记")
                            .font(CuetFont.sans(10.5, weight: .medium))
                            .foregroundStyle(palette.inkMuted)
                            .help("日程的勾选状态保存在 Plaude。")
                    }
                    rows(0..<min(previewCount, value.items.count), palette: palette)
                    if value.items.count > previewCount {
                        VStack(alignment: .leading, spacing: 0) {
                            PiriReplyDisclosure(expanded: expanded, summary: "再显示 \(value.items.count - previewCount) 项") {
                                expanded.toggle()
                            }
                            PiriReplyDisclosureRegion(expanded: expanded) {
                                VStack(alignment: .leading, spacing: 7) {
                                    rows(previewCount..<value.items.count, palette: palette)
                                }
                                .padding(.top, 7)
                            }
                        }
                    }
                }
            }
            if value.hasMore {
                let otherItems = value.remainingCount.map { "还有 \($0) 项可在\(value.kind.title)中查看" }
                Text(otherItems ?? "在\(value.kind.title)中查看更多")
                    .font(CuetFont.sans(11))
                    .foregroundStyle(palette.inkMuted)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .piriReplyInset()
        .accessibilityElement(children: .contain)
        .onReceive(actions.confirmedReminderCompletions) { occurrence, completed in
            guard value.items.contains(where: { $0.completionTarget == .reminder(occurrence) }) else { return }
            reminderCompletions[occurrence] = completed
        }
        .onChange(of: value.items) { before, after in
            reminderCompletions = reminderCompletions.filter { occurrence, _ in
                let target = Item.CompletionTarget.reminder(occurrence)
                guard let old = before.first(where: { $0.completionTarget == target }),
                      let latest = after.first(where: { $0.completionTarget == target }) else { return false }
                return old.completed == latest.completed
            }
        }
    }

    private func rows(_ range: Range<Int>, palette: CuetPalette) -> some View {
        ForEach(range, id: \.self) { index in
            let item = value.items[index]
            VStack(alignment: .leading, spacing: 7) {
                if index > range.lowerBound { Rectangle().fill(palette.divider).frame(height: 0.5) }
                ScheduleCardRow(item: item, kind: value.kind, actions: actions,
                                reminderCompletion: completion(for: item))
                    .id(item.completionTarget)
            }
        }
    }

    private func completion(for item: Item) -> Bool? {
        guard case .reminder(let occurrence) = item.completionTarget else { return nil }
        return reminderCompletions[occurrence]
    }
}

private struct ScheduleCardRow: View {
    typealias Item = PiriReplyCard.Schedule.Item
    let item: Item
    let kind: PiriReplyCard.Schedule.Kind
    @ObservedObject var actions: PiriScheduleCardActions
    let reminderCompletion: Bool?
    @ViewState private var requesting = false
    @ViewState private var syncError: String?
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.piriReplySoundCue) private var playSoundCue

    private var completed: Bool {
        if case .calendar(let occurrence) = item.completionTarget { return actions.isHandled(occurrence) }
        return reminderCompletion ?? item.completed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                if let target = item.completionTarget {
                    checkbox(for: target)
                } else if kind == .reminders {
                    checkmark
                        .frame(width: 24, height: 24)
                        .accessibilityLabel(completed ? "已完成" : "待完成")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(CuetFont.sans(14))
                        .lineSpacing(3)
                        .strikethrough(kind == .reminders && completed)
                        .foregroundStyle(completed ? CuetPalette.resolve(isDark: colorScheme == .dark).inkMuted : CuetPalette.resolve(isDark: colorScheme == .dark).ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle).font(CuetFont.sans(12)).foregroundStyle(CuetPalette.resolve(isDark: colorScheme == .dark).inkMuted).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
                .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.22), value: completed)
            }
            if let syncError {
                Text(syncError)
                    .font(CuetFont.sans(11))
                    .foregroundStyle(CuetPalette.resolve(isDark: colorScheme == .dark).danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 31)
                    .transition(.opacity)
            }
        }
        .accessibilityElement(children: .contain)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.22), value: syncError)
        .onChange(of: reminderCompletion) { syncError = nil }
    }

    private var checkmark: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        return ZStack {
            CuetConfirmationRipple(trigger: completed, color: palette.positive)
                .frame(width: 20, height: 20)
            Image(systemName: completed ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(completed ? palette.positive : palette.inkMuted)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.22), value: completed)
    }

    private func checkbox(for target: Item.CompletionTarget) -> some View {
        let syncing = requesting || actions.pending.contains(target)
        let showsProgress = kind == .reminders && syncing
        let action: String
        switch target {
        case .calendar: action = completed ? "在 Plaude 中取消已处理标记" : "在 Plaude 中标记为已处理"
        case .reminder: action = completed ? "标为未完成" : "标为已完成"
        }
        return Button {
            let desired = !completed
            requesting = true
            syncError = nil
            Task { @MainActor in
                defer { requesting = false }
                do {
                    let confirmed = try await actions.setCompleted(desired, for: target)
                    playSoundCue(confirmed ? .actionDone : .settingTick, confirmed ? 0.56 : 0.78)
                } catch {
                    syncError = error.localizedDescription
                    playSoundCue(.failure, 0.72)
                    AccessibilityNotification.Announcement(error.localizedDescription).post()
                }
            }
        } label: {
            ZStack {
                checkmark.opacity(showsProgress ? 0 : 1)
                if showsProgress {
                    Group {
                        if reduceMotion { Image(systemName: "ellipsis") }
                        else { CuetSpinner(size: 12, lineWidth: 1.5, tint: CuetPalette.resolve(isDark: colorScheme == .dark).clay) }
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: 24, height: 24)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: showsProgress)
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.87))
        .disabled(syncing)
        .help(action)
        .accessibilityLabel(action + " " + item.title)
        .accessibilityValue(syncing ? "正在同步" : (completed ? "已勾选" : "未勾选"))
    }
}

extension PiriScheduleCardActions {
    static func validateFixtures() async throws {
        struct FixtureFailure: LocalizedError {
            var errorDescription: String? { "日程和提醒卡片交互自检失败。" }
        }
        let suite = "local.piri.schedule.fixture.\(UUID().uuidString)"
        guard let preferences = UserDefaults(suiteName: suite) else { throw FixtureFailure() }
        defer { preferences.removePersistentDomain(forName: suite) }

        let first = Item.CalendarOccurrence(id: "weekly", occurrence: Date(timeIntervalSinceReferenceDate: 0), calendarID: "work")
        let later = Item.CalendarOccurrence(id: first.id, occurrence: Date(timeIntervalSinceReferenceDate: 604_800), calendarID: "work")
        let other = Item.CalendarOccurrence(id: first.id, occurrence: first.occurrence, calendarID: "home")
        let reminder = Item.ReminderOccurrence(id: "native", occurrence: first.occurrence, recurring: true)
        let stale = Item.ReminderOccurrence(id: reminder.id, occurrence: later.occurrence, recurring: true)
        var mutations: [Bool] = []
        let actions = Self(preferences: preferences, updateReminder: { target, completed in
            guard target == reminder else { throw FixtureFailure() }
            mutations.append(completed)
            return completed
        })

        let handled = try await actions.setCompleted(true, for: .calendar(first))
        let reopened = Self(preferences: preferences)
        guard handled, reopened.isHandled(first), !reopened.isHandled(later), !reopened.isHandled(other),
              mutations.isEmpty else { throw FixtureFailure() }
        let cleared = try await actions.setCompleted(false, for: .calendar(first))
        guard !cleared, !Self(preferences: preferences).isHandled(first) else { throw FixtureFailure() }

        let checked = try await actions.setCompleted(true, for: .reminder(reminder))
        let unchecked = try await actions.setCompleted(false, for: .reminder(reminder))
        guard checked, !unchecked, mutations == [true, false] else { throw FixtureFailure() }
        var rejected = false
        do { _ = try await actions.setCompleted(true, for: .reminder(stale)) }
        catch { rejected = true }
        guard rejected, actions.pending.isEmpty, mutations == [true, false] else { throw FixtureFailure() }
    }
}

private struct ActionCard: View {
    let value: PiriReplyCard.Action
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.piriReplySoundCue) private var playSoundCue

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            CuetCardHeading(symbol: value.symbol, title: value.title)
            if !value.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.detail != value.title {
                Text(value.detail).font(CuetFont.sans(14))
                    .foregroundStyle(CuetPalette.resolve(isDark: colorScheme == .dark).inkSecondary)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true).plaudeSelectableText()
            }
            if let url = value.destination {
                CuetDuetActionPill(title: "打开", height: 36) {
                    playSoundCue(.messageTap, 0.84)
                    NSWorkspace.shared.open(url)
                }
                .accessibilityLabel("打开" + value.title)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .piriReplyInset()
    }
}

// MARK: - Smart Display Filtering & Compact Task Step Card

/// Presentation-layer filtering that keeps multi-step replies concise without mutating persisted receipts:
/// - Collapses repeated intermediate folder listings to the latest one.
/// - Drops exploratory directory listings once an app/desktop action card supersedes them in the same turn.
enum PiriReplyCardDisplay {
    private static let desktopTaskTools: Set<String> = [
        "desktop_app", "native_app", "desktop_action", "desktop_observe", "background_desktop"
    ]

    static func filtered(_ cards: [PiriReplyCard], toolNames: [String] = []) -> [PiriReplyCard] {
        let visible = cards.filter { card in
            if case .link = card { return false }
            return true
        }
        guard !visible.isEmpty else { return [] }

        let hasAction = visible.contains { card in
            if case .action = card { return true }
            return false
        }
        let hasDesktopTool = toolNames.contains { desktopTaskTools.contains($0) }
        let lastFilesIndex = visible.lastIndex { card in
            if case .files = card { return true }
            return false
        }

        var result: [PiriReplyCard] = []
        for (index, card) in visible.enumerated() {
            if case .files(let files) = card {
                // When the turn opens or operates a desktop app, intermediate directory scans
                // (e.g. searching Desktop / Applications for an .app bundle) are stepping stones, not the answer.
                if (hasAction || hasDesktopTool), isExploratoryListing(files) { continue }
                // Never stack multiple directory listing cards vertically in a single reply.
                if let lastFilesIndex, index != lastFilesIndex { continue }
            }
            result.append(card)
        }
        return result
    }

    private static func isExploratoryListing(_ files: PiriReplyCard.Files) -> Bool {
        if files.title == "文件夹内容" { return true }
        return !files.items.isEmpty && files.items.allSatisfy { $0.url.pathExtension.lowercased() == "app" }
    }
}

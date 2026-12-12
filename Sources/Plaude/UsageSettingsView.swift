import SwiftUI
import Charts
import PiKit

struct UsageSettingsView: View {
    @EnvironmentObject var store: AppStore
    @ViewState private var table = false
    private let calendar = Calendar.current
    private let chatColor = Color(hex: 0xf36e36), codeColor = Color(hex: 0x15b283)
    private func ui(_ key:String)->String { InterfaceLanguage.text(key,locale:store.interfaceLocale) }
    private var dateFormat: Date.FormatStyle { .dateTime.month(.abbreviated).day().locale(Locale(identifier:store.interfaceLocale)) }
    private struct Entry: Identifiable {
        let day: Date
        let mode: WorkspaceMode
        let input: Int
        let output: Int
        var total: Int { input + output }
        var id: String { "\(day.timeIntervalSince1970)-\(mode.rawValue)" }
    }
    private var samples: [(WorkspaceMode, CodeUsageSample)] {
        // A conversation fork can carry its parent's observations. An observation
        // is counted once across copies, not once per visible conversation.
        var seen = Set<String>(), result: [(WorkspaceMode, CodeUsageSample)] = []
        for record in store.sessionRecords.values {
            for sample in record.usageSamples ?? [] {
                let key = "\(sample.timestamp)|\(sample.model)|\(sample.usage.input)|\(sample.usage.output)|\(sample.usage.total)"
                if seen.insert(key).inserted { result.append((record.mode, sample)) }
            }
        }
        return result
    }
    private func total(_ mode: WorkspaceMode) -> Int {
        samples.filter { $0.0 == mode }.reduce(0) { $0 + $1.1.usage.total } + store.sessionRecords.values.filter { $0.mode == mode && ($0.usageSamples ?? []).isEmpty }.reduce(0) { $0 + ($1.totalTokens ?? 0) }
    }
    private var days: [Date] {
        let today = calendar.startOfDay(for: Date())
        return (-29...0).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }
    private var entries: [Entry] {
        var input: [String: Int] = [:], output: [String: Int] = [:]
        for (mode, sample) in samples {
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: sample.timestamp))
            let key = "\(day.timeIntervalSince1970)-\(mode.rawValue)"
            input[key, default: 0] += sample.usage.input; output[key, default: 0] += sample.usage.output
        }
        return days.flatMap { day in WorkspaceMode.allCases.map { mode in
            let key = "\(day.timeIntervalSince1970)-\(mode.rawValue)"
            return Entry(day: day, mode: mode, input: input[key] ?? 0, output: output[key] ?? 0)
        } }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(ui("用量")).font(Theme.sans(22, weight: .medium))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { totalCard(.chat); totalCard(.code) }
                VStack(spacing: 14) { totalCard(.chat); totalCard(.code) }
            }
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(ui("每日用量")).font(Theme.sans(16, weight: .medium))
                        Text(ui("最近 30 天的输入与输出用量")).font(Theme.sans(13)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 2) {
                        Button { table = false } label: { CDSIcon(symbol: "ChartLine", size: 18).frame(width: 27, height: 28) }.buttonStyle(ReferenceButtonStyle(kind: table ? .ghost : .secondary)).accessibilityLabel(ui("显示用量图表"))
                        Button { table = true } label: { CDSIcon(symbol: "Table", size: 18).frame(width: 27, height: 28) }.buttonStyle(ReferenceButtonStyle(kind: table ? .secondary : .ghost)).accessibilityLabel(ui("显示用量表格"))
                    }.padding(2).background(Theme.hover, in: RoundedRectangle(cornerRadius: 7))
                }
                HStack(spacing: 18) {
                    Label { Text(ui("对话")) } icon: { RoundedRectangle(cornerRadius: 2).fill(chatColor).frame(width: 10, height: 10) }
                    Label { Text("Code") } icon: { RoundedRectangle(cornerRadius: 2).fill(codeColor).frame(width: 10, height: 10) }
                }.font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                if table { usageTable }
                else {
                    Chart(entries) { entry in
                        BarMark(x: .value(ui("日期"), entry.day, unit: .day), y: .value(ui("token 用量"), entry.total))
                            .foregroundStyle(by: .value(ui("模式"),ui(entry.mode == .chat ? "对话":"Code")))
                            .cornerRadius(4)
                            .annotation(position: .overlay) { EmptyView() }
                    }.chartForegroundStyleScale([ui("对话"):chatColor,"Code":codeColor]).chartLegend(.hidden)
                        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 6)) { _ in AxisValueLabel(format: dateFormat) } }
                        .chartYAxis { AxisMarks(position: .leading) { value in AxisGridLine(); AxisValueLabel { if let tokens = value.as(Int.self) { Text(ContextUsageSnapshot.compact(tokens)) } } } }
                        .frame(height: 260).accessibilityLabel(ui("最近 30 天对话与 Code 的输入和输出 token"))
                }
            }.padding(18).background(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 0.7))
        }.environment(\.locale,Locale(identifier:store.interfaceLocale))
    }
    private func totalCard(_ mode: WorkspaceMode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(ui(mode == .chat ? "对话":"Code")).font(Theme.sans(14)).foregroundStyle(Theme.secondary)
            (Text(ContextUsageSnapshot.compact(total(mode))).font(Theme.sans(17)) + Text(ui(" 输入与输出 token")).font(Theme.sans(12)).foregroundColor(Theme.quiet))
                .lineLimit(2)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 0.7))
    }
    private var usageTable: some View {
        VStack(spacing: 0) {
            HStack { Text(ui("日期")); Spacer(); Text(ui("对话")).frame(width: 74, alignment: .trailing); Text("Code").frame(width: 74, alignment: .trailing) }.font(Theme.sans(12, weight: .medium)).padding(.bottom, 8)
            ForEach(days.reversed(), id: \.self) { day in
                let rows = entries.filter { $0.day == day }
                HStack {
                    Text(day, format: dateFormat); Spacer()
                    Text((rows.first { $0.mode == .chat }?.total ?? 0).formatted()).frame(width: 74, alignment: .trailing)
                    Text((rows.first { $0.mode == .code }?.total ?? 0).formatted()).frame(width: 74, alignment: .trailing)
                }.font(Theme.sans(11)).monospacedDigit().padding(.vertical, 6)
                Divider()
            }
        }
    }
}

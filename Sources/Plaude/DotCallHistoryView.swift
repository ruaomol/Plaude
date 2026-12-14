import AppKit
import PiriAssistant
import SwiftUI

/// Cuet's archived exchanges are browsed independently of Duet/Pi journals.
struct DotCallHistoryView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var expanded: String?
    @ViewState private var searching = false
    @ViewState private var query = ""
    @ViewState private var selecting = false
    @ViewState private var selected = Set<String>()
    @ViewState private var selectionAnchor: String?
    @FocusState private var searchFocused: Bool
    let history: DotState.CallHistory

    fileprivate struct Call: Identifiable {
        struct Line: Identifiable {
            let id: String
            let user: Bool
            let text: String
        }
        let id: String
        let date: Date
        let lines: [Line]

        init?(_ value: [String: Any]) {
            guard let id = value["id"] as? String, let timestamp = value["startedAt"] as? Double,
                  timestamp.isFinite, let transcript = value["transcript"] as? [[String: Any]] else { return nil }
            self.id = id
            date = Date(timeIntervalSince1970: timestamp / 1000)
            lines = transcript.compactMap { row in
                guard let id = row["id"] as? String, let text = row["text"] as? String else { return nil }
                return .init(id: id, user: row["role"] as? String == "user", text: text)
            }
            guard !lines.isEmpty else { return nil }
        }

        var title: String {
            let text = lines.first(where: { $0.user && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.text
                ?? lines.first?.text ?? ""
            return String(text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline).first?.prefix(100) ?? "")
        }

        var preview: String? {
            guard let reply = lines.first(where: { !$0.user && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.text else { return nil }
            let trimmed = String(reply.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline).first?.prefix(120) ?? "")
            return trimmed.isEmpty || trimmed == title ? nil : trimmed
        }

        func matches(_ q: String) -> Bool {
            let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return true }
            return title.localizedCaseInsensitiveContains(trimmed)
                || lines.contains { $0.text.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var channel: DotChannel { store.dot.channels.first { $0.id == history.channelID } ?? .main }
    private var calls: [Call] {
        (store.assistant?.conversationRecords(channel: history.channelID, native: []) ?? [])
            .reversed().compactMap(Call.init)
    }

    private func dayLabel(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return ui("今天") }
        if calendar.isDateInYesterday(day) { return ui("昨天") }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        let allRows = calls
        let rows = allRows.filter { $0.matches(query) }
        let calendar = Calendar.current
        let groups = Dictionary(grouping: rows) { calendar.startOfDay(for: $0.date) }
        VStack(spacing: 0) {
            header(totalCount: allRows.count, visibleRows: rows)
            Rectangle().fill(CallPaper.outline.opacity(0.55)).frame(height: 0.5)
            if selecting {
                selectionBar(rows: rows)
                Rectangle().fill(CallPaper.outline.opacity(0.45)).frame(height: 0.5)
            } else if searching {
                searchBar
            }
            if allRows.isEmpty {
                emptyState
            } else if rows.isEmpty {
                VStack(spacing: 10) {
                    Text(ui("没有找到结果"))
                        .font(Theme.sans(14))
                        .foregroundStyle(CallPaper.quiet)
                }
                .padding(28)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            ForEach(groups.keys.sorted(by: >), id: \.self) { day in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(dayLabel(day))
                                        .font(Theme.sans(12, weight: .medium))
                                        .foregroundStyle(CallPaper.quiet)
                                        .padding(.leading, 4)
                                    ForEach(groups[day] ?? []) { call in
                                        DotCallHistoryCard(
                                            call: call,
                                            channelID: history.channelID,
                                            open: !selecting && expanded == call.id,
                                            selecting: selecting,
                                            selected: selected.contains(call.id),
                                            reduced: reduced,
                                            locale: store.interfaceLocale,
                                            toggle: {
                                                if selecting {
                                                    toggleSelection(call.id, in: rows)
                                                } else {
                                                    withAnimation(reduced ? nil : AppMotion.panel) {
                                                        expanded = expanded == call.id ? nil : call.id
                                                    }
                                                }
                                            },
                                            delete: {
                                                store.requestCuetDeletion(channel: history.channelID, record: call.id)
                                            }
                                        )
                                        .id(call.id)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: 680)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 20)
                        .frame(maxWidth: .infinity)
                    }
                    .onChange(of: history, initial: true) { _, request in
                        exitSelection()
                        expanded = request.focusID
                        if let id = request.focusID {
                            Task { @MainActor in
                                await Task.yield()
                                guard store.dot.callHistory == request else { return }
                                proxy.scrollTo(id, anchor: .top)
                            }
                        }
                    }
                    .onChange(of: allRows.map(\.id)) { _, ids in
                        let valid = Set(ids)
                        selected.formIntersection(valid)
                        if valid.isEmpty { exitSelection() }
                    }
                }
            }
        }
        .background(DotWorkspace<EmptyView>.paper)
        .animation(reduced ? nil : AppMotion.state, value: selecting)
        .animation(reduced ? nil : AppMotion.state, value: searching)
        .onExitCommand {
            if selecting { exitSelection() }
            else if searching { searching = false; query = "" }
            else if !store.hasBlockingDialog { store.closeDotCallHistory() }
        }
        .accessibilityIdentifier("duet-call-history")
    }

    private func header(totalCount: Int, visibleRows: [Call]) -> some View {
        HStack(spacing: 8) {
            if !store.sidebarVisible { Color.clear.frame(width: 76); SidebarToggleButton() }
            Button { store.closeDotCallHistory() } label: {
                CDSIcon(symbol: "ArrowLeft", size: 17).frame(width: 30, height: 30)
            }
            .buttonStyle(CallPaperButton())
            .help(ui("返回")).accessibilityLabel(ui("返回"))
            Text(ui("通话记录")).font(Theme.sans(16, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
            if totalCount > 0 {
                Text("\(totalCount)")
                    .font(Theme.sans(11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(CallPaper.quiet)
                    .padding(.horizontal, 7).frame(height: 20)
                    .background(CallPaper.panel, in: Capsule())
            }
            Spacer(minLength: 8)
            if !selecting {
                if totalCount > 0 {
                    Button {
                        searching.toggle()
                        searchFocused = searching
                        if !searching { query = "" }
                    } label: {
                        CDSIcon(symbol: "Search", size: 15).frame(width: 28, height: 28)
                    }
                    .buttonStyle(CallPaperButton(selected: searching))
                    .help(ui("搜索")).accessibilityLabel(ui("搜索"))
                }
                HStack(spacing: 6) {
                    DotGlyph(channel: channel, size: 15)
                    Menu {
                        ForEach(store.dot.channels) { option in
                            Button {
                                _ = store.showDotCallHistory(channelID: option.id)
                            } label: {
                                if option.id == channel.id { Label(option.title(store.interfaceLocale), systemImage: "checkmark") }
                                else { Text(option.title(store.interfaceLocale)) }
                            }
                        }
                    } label: {
                        Text(channel.title(store.interfaceLocale))
                            .font(Theme.sans(12.5, weight: .medium))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                    }
                    .menuStyle(.borderlessButton).fixedSize().frame(maxWidth: 132).clipped()
                }
                .padding(.leading, 9).padding(.trailing, 8).frame(height: 28)
                .background(CallPaper.raised, in: Capsule())
                .overlay(Capsule().strokeBorder(CallPaper.outline.opacity(0.85), lineWidth: 0.75))

                if !visibleRows.isEmpty {
                    Button {
                        selecting = true
                        searching = false
                    } label: {
                        Text(ui("选择"))
                            .font(Theme.sans(12.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                    }
                    .buttonStyle(CallPaperButton())
                }
                Menu {
                    Button(ui("清空通话记录"), role: .destructive) {
                        store.requestCuetDeletion(channel: history.channelID)
                    }.disabled(totalCount == 0)
                } label: {
                    CDSIcon(symbol: "ellipsis", size: 16)
                        .foregroundStyle(totalCount == 0 ? Theme.quiet.opacity(0.55) : Theme.secondary)
                        .frame(width: 28, height: 28)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(ui("管理")).accessibilityLabel(ui("管理通话记录"))
            }
        }
        .padding(.horizontal, store.sidebarVisible ? 20 : 14)
        .frame(height: 60)
        .background(WindowDragArea())
    }

    private func selectionBar(rows: [Call]) -> some View {
        HStack(spacing: 8) {
            Text(InterfaceLanguage.format("已选择 %d 项", locale: store.interfaceLocale, selected.count))
                .font(Theme.sans(13))
                .foregroundStyle(CallPaper.quiet)
            Spacer(minLength: 4)
            Button {
                if selected.count == rows.count { selected.removeAll() }
                else { selected = Set(rows.map(\.id)) }
            } label: {
                Text(ui("全选")).font(Theme.sans(12.5, weight: .medium)).padding(.horizontal, 10).frame(height: 28)
            }
            .buttonStyle(CallPaperButton())
            Button {
                let ids = selected
                store.requestCuetDeletion(channel: history.channelID, records: ids) {
                    exitSelection()
                }
            } label: {
                Text(ui("删除")).font(Theme.sans(12.5, weight: .medium))
                    .foregroundStyle(selected.isEmpty ? Theme.quiet : Theme.clay)
                    .padding(.horizontal, 10).frame(height: 28)
            }
            .buttonStyle(CallPaperButton())
            .disabled(selected.isEmpty)
            Button { exitSelection() } label: {
                Text(ui("取消")).font(Theme.sans(12.5)).padding(.horizontal, 8).frame(height: 28)
            }
            .buttonStyle(CallPaperButton())
        }
        .padding(.horizontal, 24)
        .frame(height: 44)
        .background(CallPaper.raised.opacity(0.6))
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            CDSIcon(symbol: "Search", size: 14).foregroundStyle(CallPaper.quiet)
            TextField(ui("搜索"), text: $query)
                .textFieldStyle(.plain)
                .font(Theme.sans(13.5))
                .focused($searchFocused)
            if !query.isEmpty {
                Button { query = "" } label: {
                    CDSIcon(symbol: "X", size: 13).frame(width: 24, height: 24)
                }
                .buttonStyle(CallPaperButton())
                .accessibilityLabel(ui("清除搜索"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(CallPaper.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(CallPaper.outline.opacity(0.85), lineWidth: 0.75))
        .frame(maxWidth: 680)
        .padding(.horizontal, 24)
        .padding(.top, 14)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            AssistantMark(size: 46)
            Text(ui("暂无通话记录"))
                .font(Theme.sans(15, weight: .medium))
                .foregroundStyle(CallPaper.quiet)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func toggleSelection(_ id: String, in rows: [Call]) {
        if NSEvent.modifierFlags.contains(.shift), let selectionAnchor,
           let a = rows.firstIndex(where: { $0.id == selectionAnchor }),
           let b = rows.firstIndex(where: { $0.id == id }) {
            selected.formUnion(rows[min(a, b)...max(a, b)].map(\.id))
        } else {
            if !selected.insert(id).inserted { selected.remove(id) }
            selectionAnchor = id
        }
    }

    private func exitSelection() {
        selecting = false
        selected.removeAll()
        selectionAnchor = nil
    }
}

private struct DotCallHistoryCard: View {
    @EnvironmentObject private var store: AppStore
    let call: DotCallHistoryView.Call
    let channelID: String
    let open: Bool
    let selecting: Bool
    let selected: Bool
    let reduced: Bool
    let locale: String
    let toggle: () -> Void
    let delete: () -> Void
    @Environment(\.colorScheme) private var scheme
    @ViewState private var hovering = false

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let title = call.title.isEmpty ? "Cuet" : call.title
        let lifted = open || hovering || selected
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Button(action: toggle) {
                    HStack(spacing: 11) {
                        if selecting {
                            ZStack {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(selected ? Color(hex: 0x2a78d6) : CallPaper.card)
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(selected ? Color.clear : CallPaper.outline.opacity(1.2), lineWidth: 1)
                                if selected {
                                    CDSIcon(symbol: "Check", size: 11).foregroundStyle(.white)
                                }
                            }
                            .frame(width: 16, height: 16)
                        }
                        AssistantMark(size: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(Theme.sans(14, weight: .medium))
                                .foregroundStyle(Theme.text)
                                .lineLimit(1)
                            if !open, let preview = call.preview {
                                Text(preview)
                                    .font(Theme.sans(12))
                                    .foregroundStyle(CallPaper.quiet)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(call.date.formatted(date: .omitted, time: .shortened))
                            .font(Theme.sans(12))
                            .foregroundStyle(CallPaper.quiet)
                            .monospacedDigit()
                        if !selecting {
                            CDSIcon(symbol: "CaretDown", size: 11)
                                .rotationEffect(.degrees(open ? 180 : 0))
                                .foregroundStyle(CallPaper.quiet)
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, selecting ? 14 : 6)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(selecting ? (selected ? ui("已选择") : "") : (open ? ui("收起") : ui("展开")))

                if !selecting {
                    Button(action: delete) {
                        CDSIcon(symbol: "Trash", size: 14)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(CallPaperButton())
                    .opacity(hovering || open ? 1 : 0.35)
                    .padding(.trailing, 8)
                    .help(ui("删除通话记录"))
                    .accessibilityLabel(ui("删除通话记录"))
                    .accessibilityIdentifier("duet-delete-call-" + call.id)
                }
            }

            if open {
                Rectangle()
                    .fill(CallPaper.outline.opacity(0.55))
                    .frame(height: 0.5)
                    .padding(.horizontal, 12)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(call.lines) { line in
                        if line.user {
                            HStack(alignment: .top) {
                                Spacer(minLength: 48)
                                Text(line.text)
                                    .font(Theme.sans(13.5))
                                    .foregroundStyle(Theme.text)
                                    .textSelection(.enabled)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 9)
                                    .background(
                                        CallPaper.input.opacity(scheme == .dark ? 0.58 : 0.45),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    )
                            }
                        } else {
                            HStack(alignment: .top, spacing: 8) {
                                AssistantMark(size: 20)
                                    .padding(.top, 4)
                                Text(line.text)
                                    .font(Theme.sans(13.5))
                                    .foregroundStyle(Theme.text)
                                    .textSelection(.enabled)
                                    .multilineTextAlignment(.leading)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 9)
                                    .background(
                                        CallPaper.reply,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    )
                                Spacer(minLength: 36)
                            }
                        }
                    }
                    if let assistant = store.assistant, assistant.hasCallRecordCards(channel: channelID, recordID: call.id) {
                        assistant.callRecordCards(channel: channelID, recordID: call.id)
                            .padding(.leading, 28)
                            .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 14)
            }
        }
        .background {
            shape.fill(open ? CallPaper.card : CallPaper.raised)
                .shadow(color: .black.opacity(scheme == .dark ? (lifted ? 0.22 : 0.1) : (lifted ? 0.05 : 0.02)), radius: lifted ? 8 : 3, y: lifted ? 3 : 1)
                .overlay(
                    shape.strokeBorder(
                        selected ? Color(hex: 0x2a78d6).opacity(0.65) : CallPaper.outline.opacity(open ? 1 : hovering ? 0.95 : 0.72),
                        lineWidth: selected ? 1.2 : 0.8
                    )
                )
                .allowsHitTesting(false)
        }
        .onHover { hovering = $0 }
        .animation(reduced ? nil : AppMotion.state, value: hovering)
    }
}

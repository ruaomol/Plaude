import SwiftUI

/// Window-inset search, sharing the actual history and project index.
struct SearchLayer: View {
    @EnvironmentObject var store: AppStore
    @ViewState private var query = ""
    @ViewState private var selection = 0
    @FocusState private var focused: Bool
    private struct Entry: Identifiable {
        var id: String
        var title: String
        var icon: String
        var date: String
        var session: SessionSummary?
        var project: String?
    }
    private var entries: [Entry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let history = store.sessions.filter {
            store.sessionRecords[$0.id]?.mode != .duet && store.sessionRecords[$0.id]?.archived != true &&
            (term.isEmpty || $0.title.localizedCaseInsensitiveContains(term) || $0.cwd.localizedCaseInsensitiveContains(term))
        }.sorted { $0.updatedAt > $1.updatedAt }.map {
            Entry(id: $0.id, title: $0.title, icon: store.sessionRecords[$0.id]?.isVoiceCallHistory == true ? "Phone" : store.sessionRecords[$0.id]?.isCompanionHistory == true ? "Smiley" : store.sessionRecords[$0.id]?.historyMode == .code ? "Code" : "Checklist", date: $0.updatedAt, session: $0)
        }
        let projects = store.userProjects.filter { term.isEmpty || $0.localizedCaseInsensitiveContains(term) }.map {
            Entry(id: "project:" + $0, title: URL(fileURLWithPath: $0).lastPathComponent, icon: "Projects", date: "", project: $0)
        }
        return history + projects
    }
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                Color.black.opacity(0.4).contentShape(Rectangle()).onTapGesture { close() }
                VStack(spacing: 0) {
                    HStack(spacing: 14) {
                        CDSIcon(symbol: "Search", size: 20).foregroundStyle(Theme.quiet)
                        TextField("搜索对话和项目", text: $query).textFieldStyle(.plain).font(Theme.sans(16)).focused($focused)
                            .onSubmit { activate() }
                            .onKeyPress(.downArrow) { move(1); return .handled }
                            .onKeyPress(.upArrow) { move(-1); return .handled }
                        Button { close() } label: { CDSIcon(symbol: "X", size: 18).frame(width: 26, height: 30) }
                            .buttonStyle(MotionButtonStyle()).accessibilityLabel("关闭搜索").keyboardShortcut(.cancelAction)
                    }.padding(.horizontal, 22).frame(height: 64)
                    Rectangle().fill(Theme.border.opacity(0.5)).frame(height: 0.5)
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                if entries.isEmpty {
                                    let loading = store.isStarting || store.isConnecting || store.isLoadingSessionCatalog
                                    let message = loading ? "正在载入会话…" : query.isEmpty ? "还没有对话，开始聊聊吧。" : "没有找到相关对话或项目"
                                    Text(InterfaceLanguage.text(message, locale: store.interfaceLocale))
                                        .font(Theme.sans(14)).foregroundStyle(Theme.quiet).padding(36)
                                }
                                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                    Button { selection = index; activate() } label: {
                                        HStack(spacing: 13) {
                                            CDSIcon(symbol: entry.icon, size: 19).frame(width: 22)
                                            Text(entry.title).font(Theme.sans(14)).lineLimit(1).truncationMode(.tail)
                                            Spacer(minLength: 12)
                                            if index == selection { CDSIcon(symbol: "ArrowReturn", size: 15).foregroundStyle(Theme.quiet) }
                                            else { Text(entry.project == nil ? dateLabel(entry.date) : "项目").font(Theme.sans(12)).foregroundStyle(Theme.quiet).lineLimit(1) }
                                        }.padding(.horizontal, 12).frame(height: 36).contentShape(Rectangle())
                                            .background(index == selection ? Theme.hover.opacity(0.75) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    }.buttonStyle(MotionButtonStyle()).onHover { if $0 { selection = index } }.id(entry.id)
                                        .accessibilityAddTraits(index == selection ? .isSelected : [])
                                }
                                if store.nextCursor != nil {
                                    Button("加载更多对话") { Task { await store.refreshSessions(loadMore: true) } }
                                        .buttonStyle(MotionButtonStyle()).font(Theme.sans(12)).foregroundStyle(Theme.quiet).padding(10)
                                }
                            }.padding(10)
                        }.frame(height: min(max(entries.isEmpty ? 90 : 56, CGFloat(entries.count) * 36 + 20 + (store.nextCursor == nil ? 0 : 36)), max(100, geometry.size.height - 190)))
                            .onChange(of: selection) { _, index in if entries.indices.contains(index) { proxy.scrollTo(entries[index].id) } }
                    }
                }.frame(width: min(670, geometry.size.width - 64))
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(Theme.border.opacity(0.6), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.2), radius: 28, y: 16)
                    .padding(.top, min(62, geometry.size.height * 0.09))
            }.onChange(of: query) { _, _ in selection = 0 }
                .onChange(of: entries.count) { _, count in selection = min(selection, max(0, count - 1)) }
                .task { await Task.yield(); focused = true }
                .onExitCommand { close() }
        }.foregroundStyle(Theme.text)
    }
    private func close() { store.showSearch = false }
    private func move(_ amount: Int) { selection = min(max(0, selection + amount), max(0, entries.count - 1)) }
    private func activate() {
        guard entries.indices.contains(selection), !store.busy else { return }
        let entry = entries[selection]
        close()
        if let session = entry.session { Task { await store.openSession(session) } }
        else if let project = entry.project { store.useWorkspace(project); store.switchMode(.code); store.page = .conversation }
    }
    private func dateLabel(_ text: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text) else { return "" }
        if Calendar.current.isDateInToday(date) { return InterfaceLanguage.text("今天",locale:store.interfaceLocale) }
        if Calendar.current.isDateInYesterday(date) { return InterfaceLanguage.text("昨天",locale:store.interfaceLocale) }
        return date.formatted(.dateTime.month().day().locale(Locale(identifier:store.interfaceLocale)))
    }
}

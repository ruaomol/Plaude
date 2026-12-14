import PiKit
import PiriAssistant
import SwiftUI
import AppKit

struct SessionHistoryBranch:Identifiable {
    let session:SessionSummary
    var children:[SessionSummary]=[]
    var id:String { session.id }
}
extension AppStore {
    func sessionHistoryBranches(_ rows:[SessionSummary])->[SessionHistoryBranch] {
        let byID=Dictionary(rows.map { ($0.id,$0) },uniquingKeysWith:{ first,_ in first })
        var branches:[String:SessionHistoryBranch]=[:]
        for row in rows {
            if let parent=sessionRecords[row.id]?.callParentID,parent != row.id,
               sessionRecords[parent]?.isCompanionHistory == true,let call=byID[parent] ?? navigationSession(parent) {
                if branches[parent] == nil { branches[parent] = .init(session:call) }
                branches[parent]?.children.append(row)
            } else if branches[row.id] == nil { branches[row.id] = .init(session:row) }
        }
        return branches.values.sorted { a,b in
            let pinnedA=sessionRecords[a.id]?.pinned == true,pinnedB=sessionRecords[b.id]?.pinned == true
            if pinnedA != pinnedB { return pinnedA }
            let updatedA=([a.session]+a.children).map(\.updatedAt).max() ?? ""
            let updatedB=([b.session]+b.children).map(\.updatedAt).max() ?? ""
            return updatedA == updatedB ? a.id < b.id:updatedA > updatedB
        }
    }
}

struct SessionFilterMenu: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        Menu {
            Picker("显示", selection: $store.sessionListFilter) {
                ForEach(SessionListFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Menu("分组") {
                Button("全部对话") { store.sessionGroup = nil; store.showArchivedSessions = false }
                ForEach(Array(Set(store.sessionRecords.values.compactMap(\.group))).sorted(), id: \.self) { group in
                    Button(group) { store.sessionGroup = group; store.showArchivedSessions = false }
                }
            }
            Divider()
            Toggle("最近更新优先", isOn: $store.sessionSortNewest)
            Toggle("显示已归档", isOn: $store.showArchivedSessions)
            Button("刷新") { Task { await store.refreshSessions() } }
        } label: { CDSIcon(symbol: "Filter", size: 16).frame(width: 24, height: 24) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .foregroundStyle(Theme.quiet).help("筛选和分组最近对话").accessibilityLabel("筛选和分组最近对话")
    }
}

/// Original c623cddd3 U: independent active/archive/all catalog and selection actions.
struct SessionLibraryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.plaudeContentWidth) private var contentWidth
    @Environment(\.plaudeWindowSize) private var windowSize
    @ViewState private var searching = false
    @ViewState private var query = ""
    @ViewState private var scope = "active"
    @ViewState private var selecting = false
    @ViewState private var selected = Set<String>()
    @ViewState private var selectedCalls = Set<String>()
    @ViewState private var anchor: String?
    @ViewState private var rows: [SessionSummary] = []
    @ViewState private var nextOffset: Int?
    @ViewState private var loading = false
    @ViewState private var appending = false
    @ViewState private var requestID = UUID()
    @ViewState private var moving = false
    @ViewState private var highlightedRow: String?
    @ViewState private var searchLimited = false
    @ViewState private var collapsedCalls=Set<String>()
    @FocusState private var searchFocused: Bool
    private struct DuetCallEntry: Identifiable {
        let id: String
        let recordID: String
        let channelID: String
        let channelName: String
        let title: String
        let date: Date
        let searchText: String
    }
    private var duetCalls: [DuetCallEntry] {
        guard store.mode == .duet, scope != "archived", let assistant = store.assistant else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return assistant.allConversationRecords().compactMap { value -> DuetCallEntry? in
            guard let recordID = value["id"] as? String,
                  let channelID = value["channel"] as? String,
                  let timestamp = value["startedAt"] as? Double, timestamp.isFinite,
                  let transcript = value["transcript"] as? [[String: Any]] else { return nil }
            let texts = transcript.compactMap { $0["text"] as? String }
            let firstUser = transcript.first(where: { ($0["role"] as? String) == "user" && !((($0["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) })?["text"] as? String
            let rawTitle = (firstUser ?? texts.first ?? "Cuet").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = String(rawTitle.split(whereSeparator: \.isNewline).first?.prefix(100) ?? "Cuet")
            let channel = store.dot.channels.first { $0.id == channelID } ?? .main
            let channelName = channel.title(store.interfaceLocale)
            let joined = ([title, channelName] + texts).joined(separator: "\n")
            if !trimmed.isEmpty, !joined.localizedCaseInsensitiveContains(trimmed) { return nil }
            return DuetCallEntry(
                id: "cuet-call:\(channelID):\(recordID)",
                recordID: recordID,
                channelID: channelID,
                channelName: channelName,
                title: title.isEmpty ? "Cuet" : title,
                date: Date(timeIntervalSince1970: timestamp / 1000),
                searchText: joined
            )
        }
    }
    private var visibleSessions: [SessionSummary] {
        store.mode == .duet && scope == "calls" ? [] : rows.filter { !store.isSessionDeleted($0.id) }
    }
    private var movable: Set<String> { selected.filter { id in store.sessionRecords[id]?.archived != true } }
    private var histories:[SessionHistoryBranch] { store.sessionHistoryBranches(visibleSessions) }
    private var displayedRows:[SessionSummary] { histories.flatMap { [$0.session]+$0.children } }
    private var totalSelectedCount: Int { selected.count + selectedCalls.count }
    var body: some View {
        let calls = duetCalls
        let hasAnyItems = !displayedRows.isEmpty || !calls.isEmpty
        let filterItems: [ReferenceMenuItem] = store.mode == .duet ? [
            .init(id:"active",title:"未归档",checked:scope == "active"),
            .init(id:"calls",title:"通话",checked:scope == "calls"),
            .init(id:"archived",title:"已归档",checked:scope == "archived"),
            .init(id:"all",title:"全部",checked:scope == "all")
        ] : [
            .init(id:"active",title:"未归档",checked:scope == "active"),
            .init(id:"archived",title:"已归档",checked:scope == "archived"),
            .init(id:"all",title:"全部",checked:scope == "all")
        ]
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 10) {
                Text(store.mode == .code ? "Code 会话" : "对话和任务").font(Theme.serif(contentWidth < 600 ? 26 : 30))
                Spacer(minLength: 4)
                if !selecting {
                    IconButton(icon: "Search", label: "搜索全部对话") { searching.toggle(); searchFocused = searching; if !searching { query = "" } }
                    ReferenceMenuButton(accessibilityLabel:"筛选对话记录",items:filterItems,minimumWidth:180,onSelect:{ scope=$0 }) {
                        CDSIcon(symbol:"Filter",size:18).frame(width:28,height:28)
                    }.fixedSize()
                    Button("选择") { selecting = true }.buttonStyle(LibraryActionStyle()).disabled(!hasAnyItems)
                    Button {
                        if store.mode == .duet { store.newDotConversation() }
                        else { store.newConversation() }
                    } label: { Text(contentWidth < 600 ? "新建" : "新建对话") }.buttonStyle(LibraryActionStyle(primary: true)).disabled(store.busy)
                }
            }.frame(minHeight: 40)
            if selecting {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { selectionCount; Spacer(minLength: 4); selectionActions(calls: calls) }
                    VStack(alignment: .leading, spacing: 12) { selectionCount; LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) { selectionActions(calls: calls) } }
                }.disabled(store.busy).transition(AppMotion.detail(reduced: reduced))
            } else if searching {
                HStack {
                    TextField("搜索对话标题和内容", text: $query).textFieldStyle(.plain).font(Theme.sans(14)).focused($searchFocused)
                    if !query.isEmpty { IconButton(icon: "X", label: "清除搜索") { query = "" } }
                }.padding(10).background(Theme.surface, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.7))
                    .transition(AppMotion.detail(reduced: reduced))
            }
            if let error = store.error { feedback(error) }
            else if let error = store.sessionCatalogError {
                HStack(alignment: .top, spacing: 8) {
                    Text(error).font(Theme.sans(12)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("重试读取") {
                        Task { await store.refreshSessions(); await reload() }
                    }.buttonStyle(LibraryActionStyle()).disabled(!store.isConnected || store.isLoadingSessionCatalog)
                }.foregroundStyle(Theme.clay)
            }
            if searchLimited { Text("匹配项较多，请缩短范围或补充关键词。").font(Theme.sans(12)).foregroundStyle(Theme.quiet) }
            LoadingContentRegion(active:loading && !appending && !hasAnyItems) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(histories) { branch in
                            libraryRow(branch.session,childrenExpanded:branch.children.isEmpty ? nil:Binding(get:{!collapsedCalls.contains(branch.id)},set:{ expanded in
                                if expanded { collapsedCalls.remove(branch.id) } else { collapsedCalls.insert(branch.id) }
                            }))
                            if !collapsedCalls.contains(branch.id) {
                                ForEach(branch.children) { session in libraryRow(session,nested:true).transition(AppMotion.detail(reduced: reduced)) }
                            }
                        }
                        ForEach(calls) { call in
                            duetCallRow(call, hideLeadingDivider: displayedRows.isEmpty && call.id == calls.first?.id)
                        }
                        if !loading && !hasAnyItems { Text(query.isEmpty ? (scope == "archived" ? "还没有已归档的对话。" : scope == "calls" ? InterfaceLanguage.text("暂无通话记录", locale: store.interfaceLocale) : "这里还没有对话。") : "没有找到“\(query)”相关的对话。")
                            .font(Theme.sans(14)).foregroundStyle(Theme.quiet).padding(.vertical, 40).frame(maxWidth: .infinity, alignment: .leading) }
                        if scope != "calls", nextOffset != nil { Button { Task { await reload(append:true) } } label: { HStack(spacing:8) { Text("加载更多"); SparkLoadingView(active:loading,size:16,variant:.inline).frame(width:18,height:18) } }.buttonStyle(LibraryActionStyle()).disabled(loading).padding(20) }
                    }.animation(reduced ? nil : AppMotion.layout, value: collapsedCalls)
                }
            }.padding(.horizontal, -12)
        }.padding(.horizontal, contentWidth < 600 ? 24 : 40).padding(.top, 24).padding(.bottom, 24)
            .frame(maxWidth: 1040, maxHeight: .infinity, alignment: .topLeading).frame(maxWidth: .infinity, alignment: .top)
            .animation(reduced ? nil : AppMotion.layout, value: searching)
            .animation(reduced ? nil : AppMotion.layout, value: selecting)
            .task(id: query + "|" + scope + "|" + store.mode.rawValue) {
                if !query.isEmpty { try? await Task.sleep(for: .milliseconds(200)); guard !Task.isCancelled else { return } }
                await reload()
            }
            .onChange(of: scope) { _, _ in exitSelection() }
            .onChange(of: store.sessionCatalogRevision) { _, _ in Task { await reload() } }
            .onExitCommand { if selecting { exitSelection() } else if searching { searching = false; query = "" } }
            .sheet(isPresented: $moving) {
                MoveSessionsSheet(paths: store.userProjects.filter { !LibraryItemMetadata.shared.project($0).archived }, working: store.libraryWorking) { path in
                    Task { await perform("move", project: path); moving = false }
                }.frame(width: min(440, windowSize.width - 48), height: min(420, windowSize.height - 64))
            }
    }
    private var selectionCount: some View { Text("已选择 \(totalSelectedCount) 项").font(Theme.sans(14)).foregroundStyle(Theme.quiet).fixedSize() }
    @ViewBuilder private func selectionActions(calls: [DuetCallEntry]) -> some View {
        // A parent added only as search/page context is not implicitly selected.
        Button("全选") {
            selected = Set(visibleSessions.map(\.id))
            selectedCalls = Set(calls.map(\.id))
        }.buttonStyle(LibraryActionStyle())
        if scope != "archived" && scope != "calls" {
            if store.mode != .duet {
                Button("移动到项目") { moving = true }.buttonStyle(LibraryActionStyle()).disabled(movable.isEmpty)
            }
            Button("归档") {
                store.presentConfirmation(.init(title:"归档选中的对话？",message:InterfaceLanguage.format("将 %d 段对话移到已归档，消息会保留。",movable.count),confirmLabel:"归档") { _ in
                    await perform("archive")
                    if let error=store.error { throw RPCError(error) }
                })
            }.buttonStyle(LibraryActionStyle()).disabled(movable.isEmpty)
        } else if scope == "archived" {
            Button("取消归档") { Task { await perform("unarchive") } }.buttonStyle(LibraryActionStyle()).disabled(selected.isEmpty)
        }
        Button("删除") {
            let chosenSessions = displayedRows.filter { selected.contains($0.id) }
            let chosenCalls = calls.filter { selectedCalls.contains($0.id) }.map { (channel: $0.channelID, record: $0.recordID) }
            if store.mode == .duet && !chosenCalls.isEmpty {
                store.requestDuetLibraryDeletion(sessions: chosenSessions, calls: chosenCalls) {
                    exitSelection()
                }
            } else {
                store.requestSessionDeletion(chosenSessions)
                exitSelection()
            }
        }.buttonStyle(LibraryActionStyle()).disabled(totalSelectedCount == 0)
        Button("取消") { exitSelection() }.buttonStyle(.plain).font(Theme.sans(14)).padding(.horizontal, 6)
    }
    private func exitSelection() { selected = []; selectedCalls = []; selecting = false; anchor = nil }
    private func libraryRow(_ session:SessionSummary,nested:Bool=false,childrenExpanded:Binding<Bool>?=nil)->some View {
        SessionLibraryRow(session:session,date:relativeDate(session.updatedAt),selecting:selecting,selected:selected.contains(session.id),showArchivedBadge:scope == "all",hideLeadingDivider:nested || hidesDivider(before:session),nested:nested,childrenExpanded:childrenExpanded) {
            toggleSelection(session)
        } open: {
            if store.mode == .duet { store.openDotConversation(session.id) }
            else { Task { await store.openSession(session) } }
        } highlightChanged: { highlighted in
            if highlighted { highlightedRow=session.id }
            else if highlightedRow == session.id { highlightedRow=nil }
        }
    }
    private func duetCallRow(_ call: DuetCallEntry, hideLeadingDivider: Bool) -> some View {
        let isSelected = selectedCalls.contains(call.id)
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: store.interfaceLocale)
        formatter.unitsStyle = .short
        let dateText = formatter.localizedString(for: call.date, relativeTo: .now)
        return HStack(spacing: 16) {
            if selecting {
                Button { toggleCallSelection(call.id) } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 3).fill(isSelected ? Color(hex: 0x2a78d6) : Theme.surface)
                        RoundedRectangle(cornerRadius: 3).stroke(isSelected ? Color.clear : Theme.adaptive(0x0b0b0b, 0xffffff).opacity(0.2), lineWidth: 1)
                        if isSelected { CDSIcon(symbol: "Check", size: 12).foregroundStyle(.white) }
                    }.frame(width: 16, height: 16).padding(4).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(store.busy)
            }
            Button {
                if selecting { toggleCallSelection(call.id) }
                else { _ = store.showDotCallHistory(channelID: call.channelID, focusID: call.recordID) }
            } label: {
                HStack(spacing: 10) {
                    AssistantMark(size: 18)
                    Text(call.title).font(Theme.sans(14)).foregroundStyle(Theme.text).lineLimit(1).multilineTextAlignment(.leading)
                    Text(call.channelName)
                        .font(Theme.sans(11))
                        .foregroundStyle(Theme.quiet)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Theme.hover, in: RoundedRectangle(cornerRadius: 4))
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack(spacing: 6) {
                Text(dateText).font(Theme.sans(12)).foregroundStyle(Theme.quiet).lineLimit(1)
                if !selecting {
                    Button {
                        store.requestDuetLibraryDeletion(sessions: [], calls: [(channel: call.channelID, record: call.recordID)])
                    } label: {
                        CDSIcon(symbol: "Trash", size: 14).foregroundStyle(Theme.secondary).frame(width: 26, height: 26)
                    }
                    .buttonStyle(ReferenceButtonStyle())
                    .help(InterfaceLanguage.text("删除通话记录", locale: store.interfaceLocale))
                    .accessibilityLabel(InterfaceLanguage.text("删除通话记录", locale: store.interfaceLocale))
                }
            }.fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 12).frame(minHeight: 48).contentShape(Rectangle())
        .background(highlightedRow == call.id ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.hover).frame(height: 1).padding(.horizontal, 12)
                .opacity(hideLeadingDivider || highlightedRow == call.id ? 0 : 1)
        }
        .onHover { hovering in
            if hovering { highlightedRow = call.id }
            else if highlightedRow == call.id { highlightedRow = nil }
        }
        .contextMenu {
            Button(InterfaceLanguage.text("选择", locale: store.interfaceLocale)) { selecting = true; toggleCallSelection(call.id) }
            Divider()
            Button(InterfaceLanguage.text("删除", locale: store.interfaceLocale), role: .destructive) {
                store.requestDuetLibraryDeletion(sessions: [], calls: [(channel: call.channelID, record: call.recordID)])
            }
        }
    }
    private func toggleCallSelection(_ id: String) {
        guard !store.busy else { return }
        selecting = true
        if !selectedCalls.insert(id).inserted { selectedCalls.remove(id) }
    }
    private func hidesDivider(before session: SessionSummary) -> Bool {
        let rows=displayedRows
        guard let index = rows.firstIndex(where: { $0.id == session.id }), index > 0 else { return true }
        return highlightedRow == session.id || highlightedRow == rows[index - 1].id
    }
    private func toggleSelection(_ session: SessionSummary) {
        guard !store.busy else { return }
        selecting = true
        let rows=displayedRows
        if NSEvent.modifierFlags.contains(.shift), let anchor, let a = rows.firstIndex(where: { $0.id == anchor }), let b = rows.firstIndex(where: { $0.id == session.id }) {
            selected.formUnion(rows[min(a,b)...max(a,b)].map(\.id))
        } else {
            if !selected.insert(session.id).inserted { selected.remove(session.id) }
            anchor = session.id
        }
    }
    private func perform(_ action: String, project: String? = nil) async {
        let ids = ["archive", "move"].contains(action) ? movable : selected
        let done = await store.performSessionLibraryAction(action, ids: ids, project: project)
        selected.subtract(done)
        if selected.isEmpty { exitSelection() }
    }
    private func reload(append: Bool = false) async {
        if store.mode == .duet && scope == "calls" {
            rows = []; nextOffset = nil; searchLimited = false; selected = []; loading = false
            return
        }
        let request = UUID(); requestID = request; appending = append; loading = true
        defer { if request == requestID { loading = false } }
        do {
            let result = try await store.fetchSessionLibrary(query: query, scope: scope, offset: append ? nextOffset ?? 0 : 0)
            guard request == requestID, !Task.isCancelled else { return }
            let existing = Set(rows.map(\.id))
            rows = append ? rows + result.rows.filter { !existing.contains($0.id) } : result.rows
            nextOffset = result.next
            searchLimited = result.searchLimited
            selected.formIntersection(displayedRows.map(\.id))
        } catch { if request == requestID { store.error = error.localizedDescription } }
    }
    private func feedback(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) { Text(text).font(Theme.sans(12)).fixedSize(horizontal: false, vertical: true); Spacer(); IconButton(icon: "X", label: "关闭提示") { store.error = nil } }.foregroundStyle(Theme.clay)
    }
    private func relativeDate(_ value: String) -> String {
        let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value) else { return "" }
        let formatter = RelativeDateTimeFormatter(); formatter.locale = Locale(identifier:store.interfaceLocale); formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}
private struct MoveSessionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let paths: [String]
    let working: Bool
    var choose: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("移动到项目").font(Theme.sans(20, weight: .semibold)); Spacer(); IconButton(icon: "X", label: "关闭项目选择") { dismiss() }.disabled(working) }
            Text("后续操作将在选中的项目文件夹中进行，现有文件不会搬动。").font(Theme.sans(13)).foregroundStyle(Theme.secondary)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(Set(paths)).sorted(), id: \.self) { path in
                        Button { choose(path) } label: {
                            HStack(spacing: 8) { CDSIcon(symbol: "Projects", size: 18); VStack(alignment: .leading, spacing: 2) { Text((LibraryItemMetadata.shared.project(path).displayName.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : LibraryItemMetadata.shared.project(path).displayName)).lineLimit(1); Text(path).font(Theme.sans(11)).foregroundStyle(Theme.quiet).lineLimit(1).truncationMode(.middle) }; Spacer(); CDSIcon(symbol: "Computer", size: 14).foregroundStyle(Theme.quiet) }.font(Theme.sans(14)).padding(.horizontal, 10).frame(height: 44).contentShape(Rectangle())
                        }.buttonStyle(SidebarButtonStyle()).disabled(working)
                    }
                    if paths.isEmpty { Text("还没有项目。").font(Theme.sans(14)).foregroundStyle(Theme.quiet).padding(30) }
                }
            }
            if working { SparkLoadingView(size:16,variant:.action).frame(width:20,height:20) }
        }.padding(24).background(Theme.surface).interactiveDismissDisabled(working)
    }
}

private struct LibraryActionStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Theme.sans(13)).foregroundStyle(primary ? Theme.surface : Theme.text)
            .padding(.horizontal, 12).frame(height: 32)
            .modifier(ReferenceControlFeedback(pressed:configuration.isPressed,kind:primary ? .primary : .secondary,radius:8))
    }
}

/// The timestamp and overflow action share one reserved trailing slot, so hover
/// never shifts the title or the divider. The menu is reachable with Tab too.
struct SessionLibraryRow: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    let session: SessionSummary
    let date: String
    let selecting: Bool
    let selected: Bool
    var showArchivedBadge = false
    var hideLeadingDivider = false
    var nested = false
    var childrenExpanded:Binding<Bool>?
    var select: () -> Void
    var open: () -> Void
    var highlightChanged: (Bool) -> Void
    @ViewState private var hovered = false
    @ViewState private var menuOpen = false
    @ViewState private var focused = false
    @FocusState private var checkboxFocused: Bool
    private var painted: Bool { hovered || menuOpen || focused || checkboxFocused }
    private var actionsVisible: Bool { hovered || menuOpen || focused }
    private let primary = Theme.adaptive(0x0b0b0b, 0xf0efec)
    private let muted = Color(hex: 0x898781)
    private let alpha1 = Theme.adaptive(0x0b0b0b, 0xffffff).opacity(0.05)
    var body: some View {
        HStack(spacing: 16) {
            if let childrenExpanded {
                Button { childrenExpanded.wrappedValue.toggle() } label: {
                    CDSIcon(symbol:"CaretRight",size:12).rotationEffect(.degrees(childrenExpanded.wrappedValue ? 90:0))
                        .animation(reduceMotion ? nil:.easeOut(duration:0.16),value:childrenExpanded.wrappedValue)
                        .frame(width:24,height:24)
                }.buttonStyle(ReferenceButtonStyle()).foregroundStyle(Theme.quiet)
                    .accessibilityLabel(session.title+" 的任务").accessibilityValue(childrenExpanded.wrappedValue ? "已展开":"已折叠")
                    .accessibilityIdentifier("session.library.disclosure."+session.id)
            }
            if selecting {
            Button(action: select) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(selected ? Color(hex: 0x2a78d6) : Theme.surface)
                    RoundedRectangle(cornerRadius: 3).stroke(selected ? Color.clear : Theme.adaptive(0x0b0b0b, 0xffffff).opacity(0.2), lineWidth: 1)
                    if selected { CDSIcon(symbol: "Check", size: 12).foregroundStyle(.white) }
                }.frame(width: 16, height: 16).padding(4).contentShape(Rectangle())
            }.buttonStyle(.plain).focused($checkboxFocused).disabled(store.busy)
                .accessibilityLabel((selected ? "取消选择“" : "选择“") + session.title + "”")
                .accessibilityValue(selected ? "已选择" : "未选择")
            }
            Button(action: selecting ? select : open) {
                HStack(spacing: 10) {
                    if store.sessionRecords[session.id]?.isVoiceCallHistory == true { CDSIcon(symbol:"Phone",size:14).foregroundStyle(Theme.quiet) }
                    else if store.sessionRecords[session.id]?.isCompanionHistory == true { CDSIcon(symbol:"Smiley",size:14).foregroundStyle(Theme.quiet) }
                    else if store.sessionRecords[session.id]?.callParentID?.isEmpty == false { CDSIcon(symbol:"Checklist",size:14).foregroundStyle(Theme.quiet) }
                    else if store.sessionRecords[session.id]?.mode == .code { CDSIcon(symbol:"Code",size:14).foregroundStyle(Theme.quiet) }
                    Text(session.title).font(Theme.sans(14)).foregroundStyle(primary).lineLimit(1).multilineTextAlignment(.leading)
                    if showArchivedBadge, store.sessionRecords[session.id]?.archived == true { Text("已归档").font(Theme.sans(10)).foregroundStyle(Theme.quiet).padding(.horizontal, 5).padding(.vertical, 2).background(Theme.hover, in: RoundedRectangle(cornerRadius: 4)) }
                    if store.sessionRecords[session.id]?.pinned == true { CDSIcon(symbol: "Pin", size: 12).foregroundStyle(Theme.quiet) }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(store.isLoading || store.isSubmitting || !store.isConnected)
                .accessibilityLabel(session.title).accessibilityIdentifier("session.library.open."+session.id)
            ZStack(alignment: .trailing) {
                Text(date).font(Theme.sans(12)).foregroundStyle(muted).lineLimit(1)
                    .opacity(!selecting && actionsVisible ? 0 : 1).accessibilityHidden(!selecting && actionsVisible)
                if !selecting {
                    NativeActionMenu(label: session.title + " 的更多操作", actions: actions, presented: $menuOpen, focused: $focused)
                        .frame(width: 28, height: 28)
                        .modifier(ReferenceHoverSurface(radius:6,selected:menuOpen))
                        .opacity(actionsVisible ? 1 : 0.001)
                }
            }.frame(minWidth: 28).fixedSize(horizontal: true, vertical: false)
        }.padding(.leading,nested ? 58:0).padding(.horizontal, 12).frame(minHeight: 48).contentShape(Rectangle())
            .background(painted ? alpha1 : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .top) {
                Rectangle().fill(alpha1).frame(height: 1).padding(.horizontal, 12).opacity(hideLeadingDivider || painted ? 0 : 1)
            }
            .background(SessionRowHoverRegion { hovered = $0 })
            .onChange(of: painted) { _, value in highlightChanged(value) }
            .onDisappear { highlightChanged(false) }
            .contextMenu {
                Button("选择") { select() }
                Divider()
                Button(store.sessionRecords[session.id]?.pinned == true ? "取消置顶" : "置顶") { store.toggleSessionPin(session) }
                Button("重命名…") { store.renameSession(session) }
                Divider()
                Button(store.sessionRecords[session.id]?.archived == true ? "取消归档" : "归档") { store.toggleSessionArchive(session) }
                Button("删除…", role: .destructive) { store.deleteSession(session) }
            }
    }
    private var actions: [NativeMenuAction?] {
        [
            .init(title: "选择", symbol: "checkmark", perform: select),
            nil,
            .init(title: store.sessionRecords[session.id]?.pinned == true ? "取消置顶" : "置顶", symbol: "pin", key: "p", enabled: !store.busy) { store.toggleSessionPin(session) },
            .init(title: "重命名", symbol: "pencil", key: "r", enabled: !store.busy) { store.renameSession(session) },
            nil,
            .init(title: store.sessionRecords[session.id]?.archived == true ? "取消归档" : "归档", symbol: "archivebox", key: "a", enabled: !store.busy) { store.toggleSessionArchive(session) },
            .init(title: "删除", symbol: "trash", key: "d", destructive: true, enabled: !store.busy) { store.deleteSession(session) }
        ]
    }

}

/// Tracking belongs to the whole row, including native text/menu descendants.
/// Its transparent NSView never consumes clicks or changes the context menu.
struct SessionRowHoverRegion: NSViewRepresentable {
    var changed: (Bool) -> Void
    func makeNSView(context: Context) -> Region { Region() }
    func updateNSView(_ view: Region, context: Context) { view.changed = changed }
    final class Region: NSView {
        var changed: ((Bool) -> Void)?
        private var tracking: NSTrackingArea?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect, .enabledDuringMouseDrag], owner: self)
            addTrackingArea(area); tracking = area
        }
        override func mouseEntered(with event: NSEvent) { changed?(true) }
        override func mouseExited(with event: NSEvent) { changed?(false) }
    }
}

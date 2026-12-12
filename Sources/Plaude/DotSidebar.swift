import SwiftUI
import PiKit

struct DotSidebar: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var editing: DotChannel?
    @ViewState private var archived = false
    @ViewState private var expanded = true
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { store.switchMode(.bot) } label: {
                HStack(spacing: 8) {
                    DotArtwork.image("mascotShape" + store.dot.mascot).renderingMode(.template).resizable().frame(width: 21, height: 21)
                    Text("Bot").font(Theme.sans(16, weight: .semibold))
                    Spacer()
                    CDSIcon(symbol: "ArrowLeft", size: 15).foregroundStyle(Theme.secondary)
                }.padding(.horizontal, 9).frame(height: 35).contentShape(Rectangle())
            }.buttonStyle(SidebarButtonStyle()).help(ui("返回 Bot")).accessibilityLabel(ui("返回 Bot")).accessibilityIdentifier("duet-return")
            row("Search", ui("前往…"), hint: "⌘K") { store.showSearch = true }
            row("Checklist", ui("任务"), selected: panel(.tasks)) { store.showDotPanel(.tasks) }
            row("Artifacts", ui("制作"), selected: panel(.make)) { store.showDotPanel(.make) }
            row("Clock", ui("定时任务"), selected: store.page == .scheduled) { store.page = .scheduled }
            row("Tool", ui("自定义"), selected: store.page == .customize) { store.page = .customize }
            HStack(spacing: 3) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 5) {
                        Text(ui("频道")).font(Theme.sans(12, weight: .medium))
                        CDSIcon(symbol: "CaretDown", size: 11).rotationEffect(.degrees(expanded ? 0 : -90))
                    }.padding(.horizontal, 8).frame(height: 26)
                }.buttonStyle(SidebarButtonStyle())
                Spacer()
                Button { editing = .init(name: "", glyph: "briefcase", color: .blue) } label: {
                    CDSIcon(symbol: "Add", size: 16).frame(width: 26, height: 26)
                }.buttonStyle(SidebarButtonStyle()).help(ui("新建频道")).accessibilityLabel(ui("新建频道"))
                    .disabled(!store.canCreateConversation)
            }.foregroundStyle(Theme.secondary).padding(.top, 13)
            ScrollView {
                LazyVStack(spacing: 2) {
                    if expanded {
                        ForEach(store.dot.channels.filter { !$0.archived }) { channel in channelRow(channel) }
                        if store.dot.channels.contains(where: \.archived) {
                            row("Archive", ui("已归档"), hint: archived ? "−" : "+") { archived.toggle() }
                            if archived {
                                ForEach(store.dot.channels.filter(\.archived)) { channel in channelRow(channel) }
                            }
                        }
                    }
                }
            }
            row("Settings", ui("设置"), hint: "⌘,") { store.openSettings() }
        }
        .padding(.horizontal, 9).padding(.bottom, 12)
        .animation(reduced ? nil : AppMotion.navigation, value: store.dot.channels)
        .animation(reduced ? nil : AppMotion.panel, value: expanded)
        .animation(reduced ? nil : AppMotion.panel, value: archived)
        .sheet(item: $editing) { channel in
            DotChannelEditor(channel: channel, owner: store.profile).environmentObject(store)
        }
    }
    private func panel(_ value: DotState.Panel) -> Bool {
        store.page == .conversation && store.dot.panelOpen && store.dot.panel == value
    }
    private func row(_ icon: String, _ title: String, selected: Bool = false, hint: String = "", action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                CDSIcon(symbol: icon, size: 18)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Text(hint).font(Theme.sans(11)).foregroundStyle(Theme.quiet)
            }.font(Theme.sans(14)).padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
                .background(selected ? Theme.hover : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(SidebarButtonStyle())
    }
    private func channelRow(_ channel: DotChannel) -> some View {
        let selected = store.page == .conversation && store.dotChannel.id == channel.id
        let session = store.dotSession(channelID: channel.id)
        let activity = session.map { store.navigationActivity($0.id) }
        let owner = store.profile
        return Button {
            if channel.archived {
                var restored = channel; restored.archived = false
                store.saveDotChannel(restored, owner: owner)
            } else { store.openDotChannel(channel) }
        } label: {
            HStack(spacing: 9) {
                DotGlyph(channel: channel)
                Text(channel.title(store.interfaceLocale)).lineLimit(1).font(Theme.sans(14, weight: activity?.unread == true ? .semibold : .regular))
                Spacer(minLength: 2)
                if activity?.awaiting == true { DotArtwork.image("taskHand").renderingMode(.template).foregroundStyle(Theme.clay) }
                else if activity?.running == true { DotProgress() }
                else if activity?.unread == true { Circle().fill(Color.accentColor).frame(width: 7, height: 7) }
                if channel.archived { Text(ui("恢复")).font(Theme.sans(11)) }
            }.padding(.horizontal, 9).frame(height: 33).contentShape(Rectangle())
                .background(selected ? Theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(SidebarButtonStyle()).disabled(!store.canCreateConversation)
        .contextMenu {
            if channel.id != DotChannel.main.id {
                Button(ui("编辑频道")) { editing = channel }
                Button(ui(channel.archived ? "取消归档" : "归档")) {
                    var changed = channel; changed.archived.toggle()
                    store.saveDotChannel(changed, owner: owner)
                }
            }
            if let session {
                Button(ui("删除对话"), role: .destructive) { store.deleteSession(session) }.disabled(store.busy)
            }
        }
    }
}

struct DotChannelEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ViewState var channel: DotChannel
    let owner: String
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var valid: Bool {
        let name = channel.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 60 && store.canCreateConversation && store.profile == owner &&
            !store.dot.channels.contains { $0.id != channel.id && $0.title(store.interfaceLocale).localizedCaseInsensitiveCompare(name) == .orderedSame }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(ui(store.dot.channels.contains { $0.id == channel.id } ? "编辑频道" : "新建频道")).font(Theme.sans(18, weight: .semibold))
            HStack {
                DotGlyph(channel: channel, size: 25)
                TextField(ui("频道名称"), text: $channel.name).textFieldStyle(.plain).font(Theme.sans(15))
            }.padding(10).background(Theme.hover, in: RoundedRectangle(cornerRadius: 10))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 8) {
                ForEach(DotChannel.glyphs, id: \.self) { key in
                    Button { channel.glyph = key } label: {
                        DotGlyph(channel: .init(name: "", glyph: key, color: channel.color), size: 23)
                            .frame(width: 34, height: 34).background(channel.glyph == key ? Theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(SidebarButtonStyle()).accessibilityLabel(key)
                }
            }
            HStack(spacing: 12) {
                ForEach(DotColor.allCases, id: \.self) { tone in
                    Button { channel.color = tone } label: {
                        Circle().fill(Color(hex: UInt(tone.wash))).frame(width: 24, height: 24)
                            .overlay { if channel.color == tone { CDSIcon(symbol: "Check", size: 14).foregroundStyle(Color(hex: UInt(tone.ink))) } }
                    }.buttonStyle(.plain).accessibilityLabel(tone.rawValue)
                }
            }
            HStack {
                Spacer()
                Button(ui("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(ui("保存")) { store.saveDotChannel(channel, owner: owner); dismiss() }
                    .disabled(!valid).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 400)
    }
}

struct DotGoTo: View {
    @EnvironmentObject private var store: AppStore
    @ViewState private var query = ""
    @ViewState private var selected = 0
    @FocusState private var focused: Bool
    private struct Entry: Identifiable {
        let id: String, section: String, title: String, symbol: String
        var glyph: DotChannel?
        var activate: () -> Void
    }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var results: [Entry] {
        var items = store.dot.channels.filter { !$0.archived }.map { channel in
            Entry(id: "channel-" + channel.id, section: ui("频道"), title: channel.title(store.interfaceLocale), symbol: "", glyph: channel) {
                store.openDotChannel(channel)
            }
        }
        for row in store.dotTasks {
            items.append(.init(id: row.id, section: ui("任务"), title: row.title, symbol: "Checklist") {
                Task { await store.openDotTask(row.id) }
            })
        }
        for file in store.artifactLibrary {
            items.append(.init(id: "file-" + file.id, section: ui("产物"), title: file.presentationTitle, symbol: DesktopArtifactKind(file: file).icon) {
                guard LocalArtifact(url: file.url)?.revision == file.revision else { store.reconcileArtifactLibrary(); return }
                store.page = .conversation
                store.previewFile = file
            })
        }
        let commands: [(String, String, () -> Void)] = [
            ("任务", "Checklist", { store.showDotPanel(.tasks) }), ("制作", "Artifacts", { store.showDotPanel(.make) }),
            ("定时任务", "Clock", { store.page = .scheduled }), ("自定义", "Tool", { store.page = .customize }),
            ("设置", "Settings", { store.openSettings() })
        ]
        items += commands.map { .init(id: "action-" + $0.0, section: ui("命令"), title: ui($0.0), symbol: $0.1, activate: $0.2) }
        return items.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        let rows = results
        ZStack(alignment: .top) {
            Color.black.opacity(0.14).contentShape(Rectangle()).onTapGesture { store.showSearch = false }
            VStack(spacing: 0) {
                HStack(spacing: 9) {
                    CDSIcon(symbol: "Search", size: 16).foregroundStyle(Theme.secondary)
                    TextField(ui("搜索频道、任务、产物和命令"), text: $query).textFieldStyle(.plain)
                        .font(Theme.sans(16)).focused($focused).onSubmit { if rows.indices.contains(selected) { activate(rows[selected]) } }
                        .onKeyPress(.upArrow) { selected = max(0, selected - 1); return .handled }
                        .onKeyPress(.downArrow) { selected = min(max(0, rows.count - 1), selected + 1); return .handled }
                }.padding(.horizontal, 16).frame(height: 45)
                Divider()
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if rows.isEmpty { Text(ui("没有找到结果")).foregroundStyle(Theme.secondary).padding(16) }
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, entry in
                                if index == 0 || entry.section != rows[index-1].section {
                                    Text(entry.section).font(Theme.sans(12, weight: .medium)).foregroundStyle(Theme.secondary)
                                        .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 4)
                                }
                                Button { activate(entry) } label: {
                                    HStack(spacing: 8) {
                                        if let glyph = entry.glyph { DotGlyph(channel: glyph, size: 17) }
                                        else { CDSIcon(symbol: entry.symbol, size: 16) }
                                        Text(entry.title).lineLimit(1)
                                        Spacer()
                                    }.font(Theme.sans(13)).padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle())
                                        .foregroundStyle(selected == index ? Color.white : Theme.text)
                                        .background(selected == index ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
                                }.buttonStyle(.plain).id(index).onHover { if $0 { selected = index } }
                            }
                        }.padding(6)
                    }.frame(maxHeight: min(350, CGFloat(rows.count) * 30 + 150)).onChange(of: selected) { _, i in scroll.scrollTo(i) }
                }
            }.frame(width: 520).background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.2), radius: 24, y: 10).padding(.top, 74)
        }
        .onChange(of: query) { _, _ in selected = 0 }
        .onAppear { focused = true }.onExitCommand { store.showSearch = false }
    }
    private func activate(_ row: Entry) {
        guard store.canCreateConversation, store.mode == .duet, store.showSearch else { return }
        store.showSearch = false
        row.activate()
    }
}


/// An original Duet-only vignette. The selected mascot is the same template
/// as the channel header; the drawing uses the shipped ink and wash frames.

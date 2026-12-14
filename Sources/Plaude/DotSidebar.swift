import SwiftUI
import PiKit

struct DotSidebar: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var editing: DotChannel?
    @ViewState private var archived = false
    @ViewState private var expanded = true
    @ViewState private var allConversations = false
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button { store.switchMode(.bot) } label: {
                    HStack(spacing: 8) {
                        DotArtwork.image("mascotShape" + store.dot.mascot).renderingMode(.template).resizable().frame(width: 20, height: 20)
                        Text("Bot").font(Theme.sans(15, weight: .semibold))
                        Spacer(minLength: 4)
                        CDSIcon(symbol: "ArrowLeft", size: 14).foregroundStyle(Theme.secondary)
                    }.padding(.horizontal, 9).frame(height: 32).contentShape(Rectangle())
                }.buttonStyle(SidebarButtonStyle()).help(ui("返回 Bot")).accessibilityLabel(ui("返回 Bot")).accessibilityIdentifier("duet-return")
                Button { store.showSearch = true } label: {
                    CDSIcon(symbol: "Search", size: 16).foregroundStyle(Theme.secondary).frame(width: 30, height: 32).contentShape(Rectangle())
                }.buttonStyle(SidebarButtonStyle()).help("\(ui("前往…")) (⌘K)").accessibilityLabel(ui("前往…"))
            }
            .padding(.bottom, 4)

            row("Stack", ui("全部"), selected: store.page == .conversation && store.dot.callHistory == nil && store.sessionID == nil && store.dotChannel.id == DotChannel.main.id) {
                store.openDotChannel(.main, userInitiated: true)
            }
            row("Checklist", ui("任务"), selected: panel(.tasks) || panel(.make)) {
                store.showDotPanel(store.dot.panelOpen ? store.dot.panel : .tasks)
            }
            row("Phone", ui("通话记录"), selected: store.dot.callHistory != nil && store.page == .conversation) {
                _ = store.showDotCallHistory()
            }.disabled(store.conversationVoice != nil || store.assistant == nil)

            Rectangle().fill(Theme.border.opacity(0.65)).frame(height: 0.5)
                .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    channelHeading
                    if expanded {
                        let channels = store.dot.channels.filter { !$0.archived && $0.id != DotChannel.main.id }
                        ForEach(channels) { channel in channelRow(channel) }
                        if store.dot.channels.contains(where: \.archived) {
                            row("Archive", ui("已归档"), hint: archived ? "−" : "+") { archived.toggle() }
                            if archived {
                                ForEach(store.dot.channels.filter(\.archived)) { channel in channelRow(channel) }
                            }
                        }
                    }
                    conversationSection.padding(.top, 10)
                }
            }

            Rectangle().fill(Theme.border.opacity(0.65)).frame(height: 0.5)
                .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 4)

            HStack(spacing: 2) {
                Button { store.openSettings() } label: {
                    HStack(spacing: 8) {
                        CDSIcon(symbol: "Settings", size: 16).foregroundStyle(Theme.secondary)
                        Text(ui("设置")).font(Theme.sans(13)).lineLimit(1)
                        Spacer(minLength: 2)
                    }.padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
                }.buttonStyle(SidebarButtonStyle()).help("\(ui("设置")) (⌘,)").accessibilityLabel(ui("设置"))
                footerAction("Clock", ui("定时任务"), selected: store.page == .scheduled) {
                    store.closeDotCallHistory(); store.page = .scheduled
                }
                footerAction("Tool", ui("自定义"), selected: store.page == .customize) {
                    store.closeDotCallHistory(); store.page = .customize
                }
            }
        }
        .padding(.horizontal, 9).padding(.bottom, 10)
        .animation(reduced ? nil : AppMotion.navigation, value: store.dot.channels)
        .animation(reduced ? nil : AppMotion.panel, value: expanded)
        .animation(reduced ? nil : AppMotion.panel, value: archived)
        .onChange(of: store.dotChannel.id) { _, _ in allConversations = false }
        .onChange(of: store.profile) { _, _ in allConversations = false; editing = nil }
        .sheet(item: $editing) { channel in
            DotChannelEditor(channel: channel, owner: store.profile).environmentObject(store)
        }
    }
    private func footerAction(_ icon: String, _ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CDSIcon(symbol: icon, size: 16)
                .foregroundStyle(selected ? Theme.text : Theme.secondary)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
                .background(selected ? Theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(SidebarButtonStyle())
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var channelHeading: some View {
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
        }.foregroundStyle(Theme.secondary).padding(.top, 4)
    }

    private var conversationSection: some View {
        let selectedChannel = store.dotChannel.id
        let rows = store.dotConversations(channelID: allConversations || selectedChannel == DotChannel.main.id ? nil : selectedChannel)
        let showAll = selectedChannel != DotChannel.main.id || rows.count > 8
        let shown = allConversations ? rows : Array(rows.prefix(8))
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(ui("会话")).font(Theme.sans(12, weight: .medium))
                Spacer(minLength: 4)
                Button { store.closeDotCallHistory(); store.page = .sessions } label: {
                    CDSIcon(symbol: "ArrowUpRight", size: 15).frame(width: 26, height: 26)
                }.buttonStyle(SidebarButtonStyle()).help(ui("查看全部对话和任务")).accessibilityLabel(ui("查看全部对话和任务"))
                    .accessibilityIdentifier("duet-session-library")
                Button { store.newDotConversation() } label: {
                    CDSIcon(symbol: "Add", size: 16).frame(width: 26, height: 26)
                }.buttonStyle(SidebarButtonStyle()).help(ui("新建会话")).accessibilityLabel(ui("新建会话"))
                    .accessibilityIdentifier("duet-session-new").disabled(!store.canCreateConversation)
                if showAll {
                    Button { allConversations.toggle() } label: {
                        Text(ui(allConversations ? "收起" : "显示全部")).font(Theme.sans(11))
                            .lineLimit(1).padding(.horizontal, 5).frame(height: 26)
                    }.buttonStyle(SidebarButtonStyle())
                }
            }.padding(.leading, 8).foregroundStyle(Theme.secondary)
            if shown.isEmpty {
                Text(ui("暂无会话")).font(Theme.sans(12)).foregroundStyle(Theme.quiet).padding(.horizontal, 9).padding(.vertical, 7)
            }
            ForEach(shown, id: \.id) { session in
                conversationRow(session, showChannel: allConversations || selectedChannel == DotChannel.main.id)
            }
        }.accessibilityIdentifier("duet-session-list")
    }

    private func conversationRow(_ session: SessionSummary, showChannel: Bool) -> some View {
        let status = store.navigationActivity(session.id)
        let channel = store.dotConversationChannel(session.id)
        let title = session.title.isEmpty || session.title == "New chat" ? ui("新建会话") : session.title
        let selected = store.page == .conversation && store.dot.callHistory == nil && store.sessionID == session.id
        return Button { store.openDotConversation(session.id) } label: {
            HStack(spacing: 9) {
                CDSIcon(symbol: "Chat", size: 16).foregroundStyle(Theme.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.sans(13, weight: status.unread ? .semibold : .regular)).lineLimit(1)
                    if showChannel, let channel, channel.id != DotChannel.main.id {
                        Text(channel.name).font(Theme.sans(11)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 3)
                if status.awaiting { DotArtwork.image("taskHand").renderingMode(.template).foregroundStyle(Theme.clay) }
                else if status.running { DotProgress() }
                else if status.unread { Circle().fill(Color.accentColor).frame(width: 6, height: 6) }
            }.padding(.horizontal, 9).frame(height: showChannel && channel?.id != nil && channel?.id != DotChannel.main.id ? 42 : 32)
                .contentShape(Rectangle()).background(selected ? Theme.selected : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(SidebarButtonStyle()).disabled(!store.canCreateConversation).help(title)
            .accessibilityIdentifier("duet-session-" + session.id)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .contextMenu {
                Button(ui("重命名")) { store.renameSession(session) }.disabled(store.busy)
                Button(ui("删除对话"), role: .destructive) { store.deleteSession(session) }.disabled(store.busy)
            }
    }

    private func panel(_ value: DotState.Panel) -> Bool {
        store.page == .conversation && store.dot.callHistory == nil && store.dot.panelOpen && store.dot.panel == value
    }
    private func row(_ icon: String, _ title: String, selected: Bool = false, hint: String = "", action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if icon == "Stack" { DotGlyph(channel: .main, size: 18) }
                else { CDSIcon(symbol: icon, size: 18) }
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Text(hint).font(Theme.sans(11)).foregroundStyle(Theme.quiet)
            }.font(Theme.sans(14)).padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle())
                .background(selected ? Theme.hover : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(SidebarButtonStyle())
    }
    private func channelRow(_ channel: DotChannel) -> some View {
        let selected = store.page == .conversation && store.dotChannel.id == channel.id
        let states = store.dotConversations(channelID: channel.id).map { store.navigationActivity($0.id) }
        let awaiting = states.contains { $0.awaiting }
        let running = states.contains { $0.running }
        let unread = states.contains { $0.unread }
        let owner = store.profile
        return Button {
            if channel.archived {
                var restored = channel; restored.archived = false
                store.saveDotChannel(restored, owner: owner)
            } else { store.openDotChannel(channel) }
        } label: {
            HStack(spacing: 9) {
                DotGlyph(channel: channel)
                Text(channel.title(store.interfaceLocale)).lineLimit(1).font(Theme.sans(14, weight: unread ? .semibold : .regular))
                Spacer(minLength: 2)
                if awaiting { DotArtwork.image("taskHand").renderingMode(.template).foregroundStyle(Theme.clay) }
                else if running { DotProgress() }
                else if unread { Circle().fill(Color.accentColor).frame(width: 7, height: 7) }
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
        for session in store.dotConversations() {
            items.append(.init(id: "session-" + session.id, section: ui("会话"),
                title: session.title.isEmpty ? ui("新建会话") : session.title, symbol: "Chat") {
                store.openDotConversation(session.id)
            })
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
                store.closeDotCallHistory()
                store.previewFile = file
            })
        }
        let commands: [(String, String, () -> Void)] = [
            ("新建会话", "Add", { store.newDotConversation() }),
            ("通话记录", "Phone", { _ = store.showDotCallHistory() }), ("任务", "Checklist", { store.showDotPanel(.tasks) }), ("制作", "Artifacts", { store.showDotPanel(.make) }),
            ("定时任务", "Clock", { store.closeDotCallHistory(); store.page = .scheduled }), ("自定义", "Tool", { store.closeDotCallHistory(); store.page = .customize }),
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
                    TextField(ui("搜索频道、会话、任务和产物"), text: $query).textFieldStyle(.plain)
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

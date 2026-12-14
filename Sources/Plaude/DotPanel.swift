import SwiftUI
import PiKit
import PiriAssistant

struct DotPanel: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ObservedObject var tasks: ScheduledTaskStore
    let compact: Bool
    let preview: (String) -> Void
    @Namespace private var tabs
    @ViewState private var query = ""
    @ViewState private var searching = false
    @ViewState private var currentChannel = false
    @ViewState private var collapsed: Set<DotTaskRow.Phase> = []
    @ViewState private var filter = Filter.all
    @FocusState private var searchFocus: Bool
    private enum Filter: String, CaseIterable { case all = "全部", suggested = "推荐任务", scheduled = "已安排" }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var make: Bool { store.dot.panel == .make }
    private func matches(_ title: String) -> Bool { query.isEmpty || title.localizedCaseInsensitiveContains(query) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: compact ? 12 : 24) {
                tab(.tasks, "任务")
                tab(.make, "制作")
                Spacer(minLength: 1)
                if make {
                    IconButton(icon: "Add", label: "新建产物") { store.page = .artifacts }
                }
                PotsScheduleButton(kind: "dot", target: store.dotChannel.id).id(store.dotChannel.id)
                IconButton(icon: "SidebarRight", label: "隐藏侧边栏") { store.dot.panelOpen = false }
            }.frame(height: 52).background(WindowDragArea())
            if make {
                DotMake(compact: compact)
            } else {
                tools
                if let failure = store.potsError { Text(ui(failure)).foregroundStyle(Theme.clay) }
                if filter == .all {
                    DotComposer(task: true).padding(.vertical, 5)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        switch filter {
                        case .all: taskGroups
                        case .suggested: suggestions
                        case .scheduled: scheduled
                        }
                    }.padding(.bottom, 16)
                }
            }
        }.font(Theme.sans(13)).padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(reduced ? nil : AppMotion.panel, value: make)
            .animation(reduced ? nil : AppMotion.state, value: filter)
            .animation(reduced ? nil : AppMotion.panel, value: collapsed)
            .animation(reduced ? nil : AppMotion.state, value: searching)
            .onChange(of: store.sessionID) { _, _ in if compact { store.dot.panelOpen = false } }
    }

    private func tab(_ panel: DotState.Panel, _ key: String) -> some View {
        let active = store.dot.panel == panel
        return Button { store.showDotPanel(panel) } label: {
            Text(ui(key)).font(Theme.sans(16, weight: .semibold)).foregroundStyle(active ? Theme.text : Theme.secondary)
                .frame(height: 26)
                .overlay(alignment: .bottom) {
                    if active { Capsule().frame(height: 2).matchedGeometryEffect(id: "dot-panel", in: tabs) }
                }
        }.buttonStyle(.plain).accessibilityIdentifier(panel == .make ? "duet.make" : "duet.tasks").accessibilityAddTraits(active ? .isSelected : [])
    }

    private var tools: some View {
        HStack(spacing: 2) {
            if searching {
                CDSIcon(symbol: "Search", size: 15)
                TextField(ui("搜索任务"), text: $query).textFieldStyle(.plain).focused($searchFocus)
                    .onExitCommand { searching = false; query = "" }
            } else {
                ForEach(Filter.allCases, id: \.self) { option in
                    Button { filter = option } label: {
                        Text(ui(option.rawValue)).font(Theme.sans(13, weight: .medium)).lineLimit(1)
                            .foregroundStyle(filter == option ? Theme.text : Theme.secondary)
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(filter == option ? Theme.adaptive(0xe5e5e5, 0x3c3c3c) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 1)
                if filter == .all {
                    Menu {
                        Picker(ui("频道"), selection: $currentChannel) {
                            Text(ui("全部频道")).tag(false)
                            Text(store.dotChannel.title(store.interfaceLocale)).tag(true)
                        }.pickerStyle(.inline)
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease").foregroundStyle(currentChannel ? Theme.clay : Theme.secondary)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
            IconButton(icon: searching ? "X" : "Search", label: searching ? "关闭" : "搜索任务") {
                searching.toggle()
                query = ""
                searchFocus = searching
            }
        }.frame(height: 38)
    }

    @ViewBuilder private var taskGroups: some View {
        let rows = store.dotTasks.filter { (!currentChannel || $0.channel.id == store.dotChannel.id) && matches($0.title) }
        let waiting = store.potsJobs.filter {
            $0.kind == "dot" && $0.session.isEmpty && (!currentChannel || $0.target == store.dotChannel.id) &&
                matches($0.title) && ($0.active || $0.unread || ($0.status == "scheduled" && $0.at <= .now))
        }
        ForEach(waiting) { job in PotsRow(job: job) }
        if rows.isEmpty && waiting.isEmpty { empty("ObjectChecklist", query.isEmpty ? "还没有任务" : "没有找到结果") }
        ForEach(DotTaskRow.Phase.allCases, id: \.self) { phase in
            let group = rows.filter { $0.phase == phase }
            if !group.isEmpty {
                Button {
                    if !collapsed.insert(phase).inserted { collapsed.remove(phase) }
                } label: {
                    HStack(spacing: 5) {
                        Text(ui(phase.title)).font(Theme.sans(13, weight: .medium))
                        Text("· \(group.count)").foregroundStyle(Theme.secondary)
                        CDSIcon(symbol: "CaretDown", size: 12).foregroundStyle(Theme.secondary)
                            .rotationEffect(.degrees(collapsed.contains(phase) ? -90 : 0))
                    }.padding(.vertical, 10)
                }.buttonStyle(.plain)
                if !collapsed.contains(phase) {
                    ForEach(group) { row in taskRow(row) }
                }
            }
        }
    }

    private func taskRow(_ row: DotTaskRow) -> some View {
        let pending = row.phase == .working || row.phase == .needsInput
        let job = store.potsJobs.first { $0.kind == "dot" && $0.fromCuet
            && $0.target == row.channel.id && $0.session == row.id }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
            Button {
                if row.cuet != nil { store.assistant?.manageTask(row.id) }
                else { store.toggleDotResolution(row.id) }
            } label: {
                RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.adaptive(0xcfcfcf, 0x535353))
                    .frame(width: 18, height: 18).overlay {
                        if row.phase == .done { Image(systemName: "checkmark").font(.system(size: 11, weight: .medium)) }
                        if row.phase == .working { DotProgress() }
                        if row.phase == .needsInput { DotArtwork.image("taskHand").resizable().frame(width: 14, height: 14) }
                    }
            }.buttonStyle(.plain).disabled(pending).accessibilityLabel(ui(row.phase == .done ? "重新打开" : "标为完成"))
            Button {
                if row.cuet != nil { preview(row.id) }
                else { Task { await store.openDotTask(row.id) } }
            } label: {
                VStack(alignment: .trailing, spacing: 4) {
                    HStack {
                        Text(row.title).lineLimit(2).strikethrough(row.phase == .done)
                        Spacer(minLength: 0)
                        if let date = try? Date(row.updated, strategy: .iso8601) {
                            Text(Date.now.timeIntervalSince(date) < 60 ? ui("刚刚") : date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))
                                .font(Theme.sans(11)).foregroundStyle(Theme.secondary)
                        }
                    }
                    HStack(spacing: 4) {
                        DotGlyph(channel: row.channel, size: 11)
                        Text("#" + row.channel.title(store.interfaceLocale)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!store.canCreateConversation)
            if let job { CuetJobAmendButton(job: job) }
            Button { preview(row.id) } label: {
                CDSIcon(symbol: "Eye", size: 16).frame(width: 30, height: 30)
            }.buttonStyle(CallPaperButton()).help(ui("预览"))
                .accessibilityLabel(ui("预览") + " " + row.title)
                .accessibilityIdentifier("duet.task.preview")
            }
            if let job, !job.artifacts.isEmpty {
                CuetArtifactList(artifacts: job.artifacts) { file, preview in
                    store.accessCuetArtifact(file, preview: preview, channel: job.target, jobID: job.id, run: job.run)
                }.padding(.leading, 30)
            }
        }.padding(.vertical, 8)
            .background(store.sessionID == row.id ? Theme.hover : Color.clear, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var suggestions: some View {
        let handoffTitle = ui("设计交接")
        let handoffDetail = ui("保留参考、改动范围和验收标准，完成后回报产物。")
        if matches(handoffTitle) || matches(handoffDetail) {
            Button {
                let prior = store.duetTaskDraft.text
                let prompt = ui("按本任务明确给出的参考和范围实现；先核对目标和验收标准，未获授权的范围别动。缺少会改变结果的信息时，只问那个问题。交付时列出实际产物、已验证的内容和未完成项。")
                store.duetTaskDraft.text = prior.isEmpty ? prompt : prior + "\n\n" + prompt
                searching = false
                query = ""
                filter = .all
            } label: {
                HStack(spacing: 10) {
                    CDSIcon(symbol: "Checklist", size: 18)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(handoffTitle).font(Theme.sans(13, weight: .medium))
                        Text(handoffDetail).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    CDSIcon(symbol: "Add", size: 16)
                }.padding(.vertical, 9).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("duet.suggestion.design-handoff")
        }
        ForEach(ScheduledTemplate.all.filter { matches(ui($0.title)) || matches(ui($0.detail)) }) { template in
            Button {
                let prompt = ui(template.prompt)
                store.duetTaskDraft.text += (store.duetTaskDraft.text.isEmpty ? "" : "\n") + prompt
                searching = false
                query = ""
                filter = .all
            } label: {
                HStack(spacing: 10) {
                    CDSIcon(symbol: template.icon, size: 18)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ui(template.title)).font(Theme.sans(13, weight: .medium))
                        Text(ui(template.detail)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    CDSIcon(symbol: "Add", size: 16)
                }.padding(.vertical, 9).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private var scheduled: some View {
        Button {
            guard tasks.profile == store.profile, tasks.workingID == nil else { return }
            store.page = .scheduled
            tasks.editor = ScheduledDraft(workdir: store.workspace)
        } label: {
            CDSLabel(title: ui("新建定时任务"), symbol: "Add", size: 16).padding(.vertical, 10)
        }.buttonStyle(.plain)
        ForEach(store.potsJobs.filter { $0.kind == "dot" && ($0.status == "scheduled" || !$0.cron.isEmpty) && matches($0.title) }) { job in
            PotsRow(job: job)
        }
        if tasks.profile == store.profile {
            ForEach(tasks.jobs.filter { matches($0.name) }) { job in
                Button { store.page = .scheduled; tasks.edit(job) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(job.name).lineLimit(2)
                        Text(job.displaySchedule.isEmpty ? job.schedule : job.displaySchedule).foregroundStyle(Theme.secondary)
                    }.padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func empty(_ drawing: String, _ key: String) -> some View {
        VStack(spacing: 8) {
            DotDrawing(name: drawing).frame(width: 84, height: 84)
            Text(ui(key)).foregroundStyle(Theme.secondary)
        }.frame(maxWidth: .infinity).padding(.top, 68)
    }
}

extension DotTaskRow.Phase {
    var title: String {
        switch self {
        case .needsInput: "需要你处理"
        case .working: "工作中"
        case .review: "待查看"
        case .stopped: "已停止"
        case .done: "已完成"
        }
    }
}

private struct DotMake: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    let compact: Bool
    @ViewState private var grid = true
    @ViewState private var byName = false
    @ViewState private var type: DesktopArtifactKind?
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private var files: [LocalArtifact] {
        store.artifactLibrary.filter { type == nil || DesktopArtifactKind(file: $0) == type }
            .sorted { byName ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.modifiedAt > $1.modifiedAt }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                Menu {
                    Button(ui("最近")) { byName = false }
                    Button(ui("名称")) { byName = true }
                } label: { Text(ui(byName ? "名称" : "最近")) }.menuStyle(.borderlessButton).fixedSize()
                Menu {
                    Button(ui("所有类型")) { type = nil }
                    ForEach(DesktopArtifactKind.allCases, id: \.self) { kind in
                        Button(kind.title) { type = kind }
                    }
                } label: { Text(type?.title ?? ui("所有类型")) }.menuStyle(.borderlessButton).fixedSize()
                Spacer()
                Button { grid.toggle() } label: {
                    Image(systemName: grid ? "list.bullet" : "square.grid.2x2").frame(width: 24, height: 24)
                }.buttonStyle(.plain).accessibilityLabel(ui(grid ? "列表" : "网格"))
            }.frame(height: 40)
            ScrollView {
                let rows = files
                if rows.isEmpty {
                    VStack(spacing: 10) {
                        DotDrawing(name: "ObjectQuill").frame(width: 84, height: 84)
                        Button(ui("新建产物")) { store.page = .artifacts }.buttonStyle(.plain)
                    }.padding(.top, 68)
                }
                LazyVGrid(columns: grid ? [GridItem(.adaptive(minimum: 138), spacing: 12)] : [GridItem(.flexible())], spacing: 12) {
                    ForEach(rows) { file in
                        Button {
                            guard LocalArtifact(url: file.url)?.revision == file.revision else { store.reconcileArtifactLibrary(); return }
                            store.previewFile = file
                        } label: {
                            let kind = DesktopArtifactKind(file: file)
                            if grid {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(verbatim: file.presentationTitle).font(Theme.sans(15, weight: .semibold))
                                        .lineLimit(2, reservesSpace: true).truncationMode(.middle)
                                    HStack(spacing: 5) {
                                        CDSIcon(symbol: kind.icon, size: 14)
                                        Text(file.modifiedAt, style: .relative).lineLimit(1)
                                    }.font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                                    DocumentMiniature(file: file).id(file.revision)
                                        .frame(maxWidth: .infinity).frame(height: 84)
                                        .background(CallPaper.panel)
                                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12))
                                }.padding(.horizontal, 12).padding(.top, 14)
                                    .callPaper(radius: 18, fill: CallPaper.card, lifted: false)
                                    .clipShape(RoundedRectangle(cornerRadius: 18))
                                    .contentShape(Rectangle())
                            } else {
                                HStack(spacing: 12) {
                                    CDSIcon(symbol: kind.icon, size: 18).frame(width: 40, height: 40)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(verbatim: file.presentationTitle).lineLimit(1)
                                        Text(file.modifiedAt, style: .relative).foregroundStyle(Theme.secondary).lineLimit(1)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }.contentShape(Rectangle())
                            }
                        }.buttonStyle(MotionButtonStyle()).accessibilityIdentifier("duet.make.preview").contextMenu {
                            Button(ui("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                        }
                    }
                }.padding(.vertical, 8)
            }
        }.task(id: store.profile) { await store.refreshArtifactLibrary() }
            .animation(reduced ? nil : AppMotion.layout, value: grid)
    }
}

import SwiftUI
import AppKit
import PiKit

private struct BotInspectorPageInteraction: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let section: String
    func body(content: Content) -> some View { content.allowsHitTesting(store.botInspectorSection == section).accessibilityHidden(store.botInspectorSection != section) }
}
/// Read first, edit deliberately. Native memory and all pending writes remain
/// in AppStore; this pane does not create a second profile or task store.
struct BotInspectorView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    let bot: BotCoworker
    @ViewState private var suggestionsVisible = true
    private var links: [BotActivityEntry] {
        store.botLinks.filter { $0["sourceID"].string == bot.id || $0["targetID"].string == bot.id }
            .map(BotActivityEntry.init).sorted(by: BotActivityEntry.mostRecentDeliveryFirst)
    }
    var body: some View {
        let menuOwner = store.profile,presentation=store.botInspectorPresentationID
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Spacer(minLength: 0)
                ReferenceMenuButton(accessibilityLabel: "更多选项", items: store.botMenuItems(bot.id), minimumWidth: 190, onSelect: {
                    guard store.profile == menuOwner,store.botInspectorPresentationID==presentation, store.botCoworkers.first(where: { $0.id == bot.id })?.revision == bot.revision else { return }
                    store.performBotMenu($0, id: bot.id)
                }) {
                    CDSIcon(symbol: "DotsHorizontal", size: 15).frame(width: 26, height: 26)
                }
                IconButton(icon: "X", label: "关闭") { if store.botInspectorPresentationID==presentation { store.botInspectorVisible = false } }
            }.padding(.horizontal, 10).padding(.top, 8)
            BotInspectorIdentity(bot: bot, editing: store.botInspectorEditing).padding(.top, -12).padding(.bottom, 20)
            HStack(spacing: 5) {
                tab("activity", "动态"); tab("library", "资料库")
            }.frame(maxWidth: .infinity).padding(.bottom, 22)
            ZStack(alignment: .topLeading) {
                let section = store.botInspectorSection
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if section == "library" { BotInspectorLibraryPane(editing: store.botInspectorEditing, bot: bot) } else { activity }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.bottom, 20)
                }.scrollIndicators(.hidden).modifier(BotInspectorPageInteraction(section: section))
                    .id(section).transition(BotMotion.step(reduced: reduced, forward: section == "library"))
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.background(Theme.sidebar)
            .animation(reduced ? nil : BotMotion.layout, value: store.botInspectorSection)
            .task(id: store.profile + "|" + bot.id + "|" + String(store.botInspectorVisible)) {
                guard store.profile == menuOwner, store.mode == .bot, store.page == .conversation,
                      store.botInspectedCoworker?.id == bot.id, store.botInspectorVisible else { return }
                store.botInspectorEditing.bind(owner: menuOwner, bot: bot)
                await store.loadBotMemory(bot, refresh: true)
            }
            .modifier(BotInspectorEditorPresentation(editing: store.botInspectorEditing))
    }
    private func tab(_ id: String, _ title: String) -> some View {
        Button { store.botInspectorSection = id } label: { Text(InterfaceLanguage.text(title)).font(Theme.sans(13, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 6) }
            .buttonStyle(ReferenceButtonStyle(expanded: store.botInspectorSection == id, radius: 16))
            .accessibilityAddTraits(store.botInspectorSection == id ? .isSelected : [])
    }
    private var activity: some View {
        VStack(alignment: .leading, spacing: 22) {
            if suggestionsVisible {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        heading("建议"); Spacer()
                        Button("隐藏") { suggestionsVisible = false }.buttonStyle(ReferenceButtonStyle()).font(Theme.sans(12)).foregroundStyle(Theme.quiet)
                    }.padding(.horizontal, 12)
                    Button {
                        store.scheduledTasks.configure(profile: bot.id)
                        store.scheduledTasks.editor = ScheduledDraft(name: "", prompt: "", schedule: "0 9 * * 1-5", workdir: bot.workspace)
                        store.page = .scheduled
                    } label: {
                        HStack(spacing: 10) { CDSIcon(symbol: "Clock", size: 17).foregroundStyle(Theme.secondary); Text("创建例行任务").font(Theme.sans(13, weight: .medium)); Spacer(minLength: 4); CDSIcon(symbol: "CaretRight", size: 11).foregroundStyle(Theme.quiet) }.padding(.horizontal, 14).frame(height: 45)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 0.5))
                    }.buttonStyle(ReferenceButtonStyle(radius: 12))
                }
            }
            BotOperationCard(bot: bot)
            BotArtifactResults(bot: bot)
            ForEach(collaborators, id: \.0.id) { peer, link in
                let outgoing = link.row["sourceID"].string == bot.id
                Button { store.showBotConversationPreview(peer.id) } label: {
                    HStack(spacing: 6) {
                        BotFigure(bot: peer, state: store.botAvatarState(peer), size: 28)
                        CDSIcon(symbol: outgoing ? "ArrowRight" : "ArrowLeft", size: 10).foregroundStyle(Theme.quiet)
                        Text(peer.name).font(Theme.sans(12)).lineLimit(1)
                        Spacer(minLength: 4)
                        BotActivityStatus(status: link.status)
                    }.padding(.vertical, 4)
                }.buttonStyle(ReferenceButtonStyle(radius: 7))
                    .accessibilityLabel(InterfaceLanguage.format(outgoing ? "发给 %@" : "来自 %@", peer.name))
            }
        }
    }
    private var collaborators: [(BotCoworker, BotActivityEntry)] {
        var seen = Set<String>()
        return Array(links.compactMap { link -> (BotCoworker, BotActivityEntry)? in
            let id = link.row["sourceID"].string == bot.id ? link.row["targetID"].string : link.row["sourceID"].string
            guard seen.insert(id).inserted, let peer = store.activeCoworkers.first(where: { $0.id == id }) else { return nil }
            return (peer, link)
        }.prefix(8))
    }
    private func heading(_ text: String) -> some View { Text(InterfaceLanguage.text(text)).font(Theme.sans(12, weight: .medium)).foregroundStyle(Theme.quiet) }
}

/// Identity-first editor. AppStore owns the native mutation and retry ID;
/// this modal retains only the user's in-progress form while a write is pending.
struct BotEditorView: View {
    var defaultAITool: CoworkerAITool = .pi
    var maximumHeight: CGFloat? = nil
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Namespace private var effortNamespace
    @Namespace private var approvalNamespace
    @ViewState private var name = ""
    @ViewState private var role = ""
    @ViewState private var instructions = ""
    @ViewState private var members = Set<String>()
    @ViewState private var avatarShape = "none"
    @ViewState private var aiTool: CoworkerAITool = .pi
    @ViewState private var model = ""
    @ViewState private var effort = "medium"
    @ViewState private var approvalPolicy = "never"
    @ViewState private var original: BotCoworker?
    @ViewState private var loadingEngineModels = false
    @ViewState private var headerHeight: CGFloat = 68
    @ViewState private var bodyHeight: CGFloat = 390
    @ViewState private var footerHeight: CGFloat = 58
    private enum Focus: Hashable { case name, role, instructions, close }
    @FocusState private var focus: Focus?
    private var locale: String { store.interfaceLocale }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }
    private var group: Bool { store.botEditor == "group" }
    private var editing: BotCoworker? { original ?? store.botCoworkers.first { $0.id == store.botEditor } }
    private var selected: [BotCoworker] { store.botGroupCandidates.filter { members.contains($0.id) } }
    private var invalid: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || group && !(2...6).contains(selected.count) || !group && store.botEditor != "new" && editing == nil }
    private var title: String { group ? "创建群聊" : editing == nil ? "创建同事" : "编辑同事" }
    private var submitLabel: String { group ? "创建群聊" : editing == nil ? "创建同事" : "保存修改" }
    private var providerKind: CodeProviderMark.Kind {
        aiTool == .codex ? .codex : aiTool == .antigravity ? .antigravity : .pi
    }

    private var engineModels: [ModelChoice] {
        switch aiTool {
        case .codex:
            return store.codexModels.isEmpty ? (store.codexMode ? store.models : []) : store.codexModels
        case .antigravity:
            return store.antigravityModels.isEmpty ? (store.antigravityMode ? store.models : []) : store.antigravityModels
        case .pi:
            return store.models
        }
    }

    private var engineEfforts: [String] {
        switch aiTool {
        case .antigravity:
            let levels = store.antigravityThoughtLevels.filter { !["minimal"].contains($0) }
            return levels.isEmpty ? ["none", "low", "medium", "high", "max"] : levels
        case .codex:
            return store.codexEffortLevels(for: model)
        case .pi:
            return ReasoningState.levels
        }
    }

    private var modalScrollHeight: CGFloat? {
        guard let maxH = maximumHeight else { return nil }
        let available = max(140, maxH - headerHeight - footerHeight)
        return min(max(140, bodyHeight), available)
    }

    var body: some View {
        let modal = maximumHeight != nil
        VStack(spacing: 0) {
            header
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { headerHeight = $0 }
                .layoutPriority(1)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    identityCard
                    if group { memberPicker } else { toolSection; instructionsCard }
                    if let error = store.botError {
                        HStack(alignment: .top, spacing: 8) {
                            CDSIcon(symbol: "WarningCircle", size: 14).foregroundStyle(Theme.clay).padding(.top, 1)
                            Text(error).font(Theme.sans(11.5)).foregroundStyle(Theme.clay).plaudeSelectableText().fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.softClay.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { bodyHeight = $0 }
            }
            .scrollIndicators(.automatic)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: modalScrollHeight)

            footer
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { footerHeight = $0 }
                .layoutPriority(1)
        }
        .background(Theme.canvas)
        .foregroundStyle(Theme.text)
        .clipShape(RoundedRectangle(cornerRadius: modal ? 18 : 0, style: .continuous))
        .overlay {
            if modal {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Theme.border.opacity(0.9), lineWidth: 0.65)
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: modal ? .black.opacity(0.16) : .clear, radius: modal ? 26 : 0, y: modal ? 10 : 0)
        .animation(reduced ? nil : BotMotion.layout, value: aiTool)
        .animation(reduced ? nil : BotMotion.layout, value: bodyHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ui(title))
        .accessibilityIdentifier("bot.editor.modal")
        .onChange(of: store.botGroupCandidates.map(\.id)) { _, ids in if group { members.formIntersection(ids) } }
        .onAppear {
            original = store.botCoworkers.first { $0.id == store.botEditor }
            if let bot = editing {
                name = bot.name; role = bot.role; instructions = bot.instructions
                avatarShape = bot.avatarShape; aiTool = bot.aiTool; model = bot.model
                effort = bot.effort; approvalPolicy = bot.approvalPolicy
            } else {
                aiTool = defaultAITool
            }
            if group { members = Set(store.botGroupCandidates.prefix(2).map(\.id)) }
            store.botError = nil; focus = editing == nil ? .name : .close
        }
        .task {
            if [.codex, .antigravity].contains(aiTool) {
                await loadEngineCatalog(for: aiTool)
            }
        }
    }

    private func loadEngineCatalog(for tool: CoworkerAITool) async {
        guard [.codex, .antigravity].contains(tool) else { return }
        loadingEngineModels = true
        if tool == .codex { await store.prepareCodexCatalog() }
        else if tool == .antigravity { await store.prepareAntigravityCatalog() }
        loadingEngineModels = false
        if aiTool == tool, !engineEfforts.contains(effort) {
            effort = engineEfforts.contains("medium") ? "medium" : (engineEfforts.first ?? "medium")
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ui(title))
                    .font(Theme.serif(20))
                    .tracking(-0.3)
                    .contentTransition(.opacity)
                Text(ui(group ? "选择一起工作的同事" : editing == nil ? "先设定身份，再开始协作" : "更新身份与工作方式"))
                    .font(Theme.sans(11.5))
                    .foregroundStyle(Theme.quiet)
            }
            Spacer(minLength: 8)
            IconButton(icon: "X", label: "关闭") { store.botEditor = nil }
                .focused($focus, equals: .close)
                .accessibilityIdentifier("bot-editor-close")
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 11)
        .background(Theme.canvas)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border.opacity(0.45)).frame(height: 0.5) }
        .disabled(store.botWorking)
    }

    private var identityCard: some View {
        HStack(alignment: .center, spacing: 12) {
            Group {
                if group {
                    BotGroupAvatarView(members: selected, maxMembers: 6)
                        .frame(width: 62, height: 62)
                        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Theme.border.opacity(0.75), lineWidth: 0.5))
                } else {
                    let owner = store.profile, editor = store.botEditor
                    BotAppearanceButton(shape: $avatarShape, presented: $store.botEditorShowsAppearance, size: 58,
                        state: store.botCreationName != nil ? "spawning" : "idle", enabled: !store.botWorking,
                        resetShape: editing?.avatarShape ?? "none", context: owner + "|" + (editor ?? ""),
                        isActive: { editor != nil && store.profile == owner && store.botEditor == editor }, onPresent: { focus = nil })
                        .padding(3)
                        .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Theme.border.opacity(0.75), lineWidth: 0.5))
                        .accessibilityIdentifier("bot-appearance-open")
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                TextField(ui(group ? "例如：发布小组" : "例如：代码搭档"), text: $name)
                    .textFieldStyle(.plain)
                    .font(Theme.sans(14.5, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .focused($focus, equals: .name)
                    .disabled(store.botWorking)
                    .accessibilityLabel(group ? "群聊名称" : "名字")
                    .padding(.horizontal, 9)
                    .frame(height: 32)
                    .background(focus == .name ? Theme.hover.opacity(0.55) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .animation(reduced ? nil : AppMotion.state, value: focus == .name)

                if !group {
                    Rectangle()
                        .fill(Theme.border.opacity(0.55))
                        .frame(height: 0.5)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 2)

                    TextField(ui("一句话职责，例如：负责实现和验证"), text: $role)
                        .textFieldStyle(.plain)
                        .font(Theme.sans(12))
                        .foregroundStyle(Theme.secondary)
                        .focused($focus, equals: .role)
                        .disabled(store.botWorking)
                        .accessibilityLabel("职责")
                        .padding(.horizontal, 9)
                        .frame(height: 29)
                        .background(focus == .role ? Theme.hover.opacity(0.55) : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .animation(reduced ? nil : AppMotion.state, value: focus == .role)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(
                    (focus == .name || focus == .role) ? Theme.text.opacity(0.28) : Theme.border.opacity(0.85),
                    lineWidth: (focus == .name || focus == .role) ? 0.9 : 0.6
                )
        )
        .animation(reduced ? nil : AppMotion.state, value: focus == .name || focus == .role)
    }

    private var toolSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader(title: ui("工作引擎"))

            HStack(spacing: 8) {
                engineCard(.pi)
            }

            if [.codex, .antigravity].contains(aiTool) {
                VStack(alignment: .leading, spacing: 0) {
                    // Row 1: Model picker backed by the selected engine's real catalog.
                    let activeModels = engineModels
                    let modelLabel = model.isEmpty
                        ? ui("默认模型")
                        : (activeModels.first { $0.id == model }?.displayName ?? model)
                    let modelItems: [ReferenceMenuItem] =
                        [.init(id: "", title: "默认模型", description: "由当前引擎自动选择", checked: model.isEmpty)]
                        + activeModels.map { .init(id: $0.id, title: $0.displayName, description: $0.detail, checked: model == $0.id) }
                        + [.divider, .init(id: "__refresh__", title: "刷新模型列表", symbol: "ArrowClockwise")]
                    optionRow(title: ui("模型"), symbol: "Code", loading: loadingEngineModels && activeModels.isEmpty) {
                        ReferenceMenuButton(
                            accessibilityLabel: aiTool == .codex ? "Codex 模型" : "Antigravity 模型",
                            items: modelItems,
                            minimumWidth: 260,
                            kind: .secondary,
                            radius: 7,
                            presentation: maximumHeight != nil ? .mainWindow : .sourceWindow,
                            onSelect: { choice in
                                if choice == "__refresh__" {
                                    Task { await loadEngineCatalog(for: aiTool) }
                                } else {
                                    model = choice
                                    if !engineEfforts.contains(effort) {
                                        effort = engineEfforts.contains("medium") ? "medium" : (engineEfforts.first ?? "medium")
                                    }
                                }
                            }
                        ) {
                            menuValue(modelLabel)
                        }
                    }

                    Rectangle().fill(Theme.border.opacity(0.6)).frame(height: 0.5).padding(.leading, 38)

                    // Row 2: Direct tactile segmented selector for thinking effort.
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 9) {
                            CDSIcon(symbol: "ExtendedThinking", size: 14.5).foregroundStyle(Theme.quiet).frame(width: 17)
                            Text(ui("思考强度")).font(Theme.sans(12.5, weight: .medium)).foregroundStyle(Theme.text)
                            Spacer(minLength: 6)
                            effortControl
                        }
                        Text(effortHint)
                            .font(Theme.sans(10.5))
                            .foregroundStyle(Theme.quiet)
                            .padding(.leading, 26)
                            .contentTransition(.opacity)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    Rectangle().fill(Theme.border.opacity(0.6)).frame(height: 0.5).padding(.leading, 38)

                    // Row 3: Direct tactile segmented selector for approval policy.
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 9) {
                            CDSIcon(symbol: "Trust", size: 14.5).foregroundStyle(Theme.quiet).frame(width: 17)
                            Text(ui("审批权限")).font(Theme.sans(12.5, weight: .medium)).foregroundStyle(Theme.text)
                            Spacer(minLength: 6)
                            approvalControl
                        }
                        Text(approvalHint)
                            .font(Theme.sans(10.5))
                            .foregroundStyle(Theme.quiet)
                            .padding(.leading, 26)
                            .contentTransition(.opacity)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border.opacity(0.85), lineWidth: 0.6))
                .transition(reduced ? .opacity : .opacity.combined(with: .offset(y: -4)))
            }
        }
        .animation(reduced ? nil : BotMotion.layout, value: aiTool)
    }

    private func engineAccent(_ tool: CoworkerAITool) -> Color {
        switch tool {
        case .pi: return Theme.clay
        case .codex: return Theme.adaptive(0x465AF4, 0x9CA6FC)
        case .antigravity: return Theme.adaptive(0x6D28D9, 0xC4B5FD)
        }
    }

    private func engineSubtitle(_ tool: CoworkerAITool) -> String {
        switch tool {
        case .pi: return ui("通话、群聊与日常协作")
        case .codex: return ui("本机编码、终端与子代理")
        case .antigravity: return ui("ACP 编码与多模型协作")
        }
    }

    private func engineCard(_ tool: CoworkerAITool) -> some View {
        let active = aiTool == tool
        let accent = engineAccent(tool)
        return Button {
            guard aiTool != tool else { return }
            withAnimation(reduced ? nil : BotMotion.layout) {
                aiTool = tool
                if !engineModels.contains(where: { $0.id == model }) { model = "" }
                if !engineEfforts.contains(effort) {
                    effort = engineEfforts.contains("medium") ? "medium" : (engineEfforts.first ?? "medium")
                }
            }
            if [.codex, .antigravity].contains(tool) {
                Task { await loadEngineCatalog(for: tool) }
            }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .center) {
                    CodeProviderMark(
                        kind: tool == .codex ? .codex : tool == .antigravity ? .antigravity : .pi,
                        size: 18,
                        accent: active
                    )
                    Spacer(minLength: 4)
                    CDSIcon(symbol: "CheckCircleFilled", size: 13.5)
                        .foregroundStyle(accent)
                        .opacity(active ? 1 : 0)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.title)
                        .font(Theme.sans(13, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Theme.text : Theme.secondary)
                        .lineLimit(1)
                    Text(engineSubtitle(tool))
                        .font(Theme.sans(10.5))
                        .foregroundStyle(Theme.quiet)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .background(
                active ? Theme.surface : Theme.hover.opacity(0.45),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(active ? accent.opacity(0.55) : Theme.border.opacity(0.65), lineWidth: active ? 1.0 : 0.6)
            )
            .shadow(color: active ? Color.black.opacity(0.05) : .clear, radius: 5, y: 2)
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(store.botWorking)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("bot-ai-tool-\(tool.rawValue)")
    }

    private var effortControl: some View {
        let levels = engineEfforts
        let compact = levels.count > 4
        let peakColor = engineAccent(aiTool)
        return HStack(spacing: 2) {
            ForEach(Array(levels.enumerated()), id: \.element) { index, level in
                let active = effort == level
                let peak = index == levels.count - 1 && ["xhigh", "max", "ultra"].contains(level)
                Button {
                    withAnimation(reduced ? nil : AppMotion.state) { effort = level }
                } label: {
                    Text(ui(compact ? compactEffortName(level) : effortName(level)))
                        .font(Theme.sans(11.5, weight: active ? .medium : .regular))
                        .foregroundStyle(active ? (peak ? peakColor : Theme.text) : Theme.quiet)
                        .lineLimit(1)
                        .padding(.horizontal, compact ? 8 : 10)
                        .frame(height: 24)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Theme.surface)
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(peak ? peakColor.opacity(0.45) : Theme.border.opacity(0.75), lineWidth: 0.5))
                                    .matchedGeometryEffect(id: "bot-effort-thumb", in: effortNamespace)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(store.botWorking)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.hover.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var approvalControl: some View {
        let policies: [(id: String, title: String)] = [
            ("never", "完全访问"),
            ("on-request", "执行前询问"),
            ("untrusted", "严格限制")
        ]
        return HStack(spacing: 2) {
            ForEach(policies, id: \.id) { item in
                let active = approvalPolicy == item.id
                Button {
                    withAnimation(reduced ? nil : AppMotion.state) { approvalPolicy = item.id }
                } label: {
                    Text(ui(item.title))
                        .font(Theme.sans(11.5, weight: active ? .medium : .regular))
                        .foregroundStyle(active ? Theme.text : Theme.quiet)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Theme.surface)
                                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Theme.border.opacity(0.75), lineWidth: 0.5))
                                    .matchedGeometryEffect(id: "bot-approval-thumb", in: approvalNamespace)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(store.botWorking)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.hover.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var effortHint: String {
        let map: [String: String] = [
            "none": "关闭额外推理，追求最快响应",
            "minimal": "尽量减少思考开销",
            "low": "偏向更快的响应",
            "medium": "平衡速度与推理深度",
            "high": "为复杂任务多想一步",
            "xhigh": "投入更多推理",
            "max": "尽可能深入地思考",
            "ultra": "使用最高思考强度"
        ]
        return ui(map[effort] ?? effortName(effort))
    }

    private var approvalHint: String {
        switch approvalPolicy {
        case "never": return ui("默认完全访问工作区，不中断执行")
        case "on-request": return ui("运行命令或修改文件前请求批准")
        default: return ui("受限沙箱运行，每次操作均需确认")
        }
    }

    private func optionRow<Control: View>(title: String, symbol: String, loading: Bool = false, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 9) {
            CDSIcon(symbol: symbol, size: 14.5).foregroundStyle(Theme.quiet).frame(width: 17)
            Text(title).font(Theme.sans(12.5, weight: .medium)).foregroundStyle(Theme.text)
            Spacer(minLength: 6)
            if loading {
                ProviderLoadingView(kind: providerKind, size: 14).frame(width: 16, height: 16)
            }
            control()
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private func menuValue(_ value: String, accent: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(value)
                .font(Theme.sans(12, weight: .medium))
                .foregroundStyle(accent ? Theme.clay : Theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 210, alignment: .trailing)
                .contentTransition(.opacity)
            CDSIcon(symbol: "CaretDown", size: 9.5).foregroundStyle(Theme.quiet)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var instructionsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                sectionHeader(title: ui("工作约定"))
                Spacer()
                Text(ui("可选")).font(Theme.sans(11)).foregroundStyle(Theme.quiet)
            }
            ZStack(alignment: .topLeading) {
                if instructions.isEmpty {
                    Text(ui("例如：回答简洁直接，修改代码后先运行测试验证…"))
                        .font(Theme.sans(12.5))
                        .foregroundStyle(Theme.quiet.opacity(0.75))
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $instructions)
                    .font(Theme.sans(12.5))
                    .scrollContentBackground(.hidden)
                    .focused($focus, equals: .instructions)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .frame(minHeight: 82)
                    .accessibilityLabel("工作约定")
                    .disabled(store.botWorking)
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(focus == .instructions ? Theme.text.opacity(0.28) : Theme.border.opacity(0.85), lineWidth: focus == .instructions ? 0.9 : 0.6)
            )
            .animation(reduced ? nil : AppMotion.state, value: focus == .instructions)
        }
    }

    private func sectionHeader(title: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.sans(12.5, weight: .medium)).foregroundStyle(Theme.secondary)
            if let detail {
                Text(detail).font(Theme.sans(11)).foregroundStyle(Theme.quiet)
            }
        }
    }

    private var memberPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: ui("群聊成员"), detail: "至少选择两位同事，最多六位 · 已选 \(members.count) 位")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(store.botGroupCandidates) { bot in
                    let active = members.contains(bot.id)
                    Button {
                        withAnimation(reduced ? nil : AppMotion.state) {
                            if active { members.remove(bot.id) } else if members.count < 6 { members.insert(bot.id) }
                        }
                    } label: {
                        HStack(spacing: 9) {
                            BotFigure(bot: bot, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bot.name).font(Theme.sans(12.5, weight: .medium)).lineLimit(1)
                                Text(bot.role).font(Theme.sans(10.5)).foregroundStyle(Theme.quiet).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            CDSIcon(symbol: active ? "CheckCircleFilled" : "Circle", size: 16)
                                .foregroundStyle(active ? Theme.clay : Theme.quiet.opacity(0.45))
                        }
                        .padding(10)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? Theme.clay.opacity(0.4) : Color.clear, lineWidth: 1))
                    }
                    .buttonStyle(ReferenceButtonStyle(kind: .contact, radius: 12))
                    .disabled(store.botWorking || !active && members.count >= 6)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let bot = editing {
                Button { store.botEditor = nil; store.requestBotCleanup(bot, deleting: true) } label: {
                    CDSIcon(symbol: "Trash", size: 14).frame(width: 30, height: 30)
                }
                .buttonStyle(ReferenceButtonStyle(radius: 8))
                .foregroundStyle(Theme.quiet)
                .help("删除同事及全部数据…")
            }
            Spacer()
            Button { store.botEditor = nil } label: {
                Text(ui("取消")).padding(.horizontal, 12).frame(height: 31)
            }
            .buttonStyle(ReferenceButtonStyle(radius: 8))
            .keyboardShortcut(.cancelAction)
            Button(action: save) {
                HStack(spacing: 6) {
                    if store.botWorking {
                        ProviderLoadingView(kind: providerKind, size: 13, tint: Theme.canvas, delay: 0).frame(width: 15, height: 15)
                    }
                    Text(ui(submitLabel)).font(Theme.sans(12.5, weight: .medium))
                }
                .padding(.horizontal, 16)
                .frame(height: 31)
            }
            .buttonStyle(ReferenceButtonStyle(kind: .primary, radius: 9))
            .foregroundStyle(Theme.canvas)
            .keyboardShortcut(.defaultAction)
            .disabled(invalid)
        }
        .font(Theme.sans(12.5))
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 13)
        .background(Theme.canvas)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border.opacity(0.55)).frame(height: 0.5) }
        .disabled(store.botWorking)
    }

    private func save() {
        Task {
            if group { _ = await store.createBotRoom(name: name, members: selected.map(\.id)) }
            else if let bot = editing { _ = await store.saveBot(bot, name: name, role: role, instructions: instructions, avatarShape: avatarShape, aiTool: aiTool, model: model, effort: effort, approvalPolicy: approvalPolicy) }
            else { _ = await store.createBot(name: name, role: role, instructions: instructions, avatarShape: avatarShape, aiTool: aiTool, model: model, effort: effort, approvalPolicy: approvalPolicy) }
        }
    }
}

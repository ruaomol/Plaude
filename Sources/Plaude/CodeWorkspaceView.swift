import SwiftUI
import AppKit
import PiKit

/// Native Code layout, checked against the installed Desktop's local Code session.
struct CodeWorkspaceView: View {
    @EnvironmentObject var store: AppStore
    @StateObject private var workspace = WorkspaceState()
    @ViewState private var dockHeight: CGFloat = 0
    @AppStorage("codeTranscriptMode") private var codeTranscriptMode = "thinking"
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Environment(\.plaudeContentWidth) private var contentWidth
    private var horizontalInset: CGFloat { contentWidth < 560 ? 20 : 40 }
    private var home: Bool { store.showsConversationHome }
    private var floatingPanels: Bool { panels }
    private var panels: Bool { store.showCodeEnvironment || (store.codeProvider == .codex && store.showCodeSubagents) || store.previewFile != nil || store.showInspector || store.showCodeChanges || store.showCodeTerminal }
    var body: some View {
        piWorkspace
    }

    private var piWorkspace: some View {
        GeometryReader { geometry in
            let sideWidth: CGFloat = min(360, max(260, geometry.size.width * 0.4))
            let inlineSide = geometry.size.width >= 850
            let inlineRail = geometry.size.width >= (store.codeSideChat.isPresented && inlineSide ? 1180:760)
            let panelHeight = max(0, geometry.size.height - dockHeight - 58)
            HStack(spacing: 0) {
                conversationArea.environment(\.plaudeContentWidth, geometry.size.width - (store.codeSideChat.isPresented && inlineSide ? sideWidth:0))
                Color.clear.frame(width: store.codeSideChat.isPresented && inlineSide ? sideWidth : 0)
            }
            .overlay(alignment: .topTrailing) {
                RetainedSidePanel(presented: store.codeSideChat.isPresented, width: inlineSide ? sideWidth : min(sideWidth, max(0, geometry.size.width - 24)), trailingInset: inlineSide ? 0 : 12) {
                    CodeSideChatPanel().modifier(CodePaneCard(floating: !inlineSide))
                        .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 0.5).opacity(inlineSide ? 1 : 0) }
                }
                .frame(height: inlineSide ? geometry.size.height : panelHeight)
                .padding(.top, inlineSide ? 0 : 50)
            }
            .animation(reduceMotion ? nil : AppMotion.layout, value: inlineSide)
            .animation(reduceMotion ? nil : AppMotion.layout, value: inlineRail)
        }
        .animation(reduceMotion ? nil : AppMotion.panel, value: panels)
        .animation(reduceMotion ? nil : AppMotion.panel, value: store.showInspector)
        .animation(reduceMotion ? nil : AppMotion.panel, value: store.showCodeChanges)
        .animation(reduceMotion ? nil : AppMotion.panel, value: store.showCodeTerminal)
        .animation(reduceMotion ? nil : AppMotion.panel, value: store.showCodeSubagents)
        .animation(reduceMotion ? nil : AppMotion.layout, value: store.showCodeEnvironment)
        .animation(reduceMotion ? nil : AppMotion.layout, value: store.codeSideChat.isPresented)
        .animation(reduceMotion ? nil : AppMotion.panel, value: store.codeExpandedPane)
        .task(id: store.workspace) { await workspace.refresh(root: store.workspace) }
        .task(id: store.profile) { store.refreshDesktopMods() }
        .sheet(isPresented: $store.showDesktopMods) { DesktopModsView(manager: true).frame(width: 720, height: 480) }
        .onChange(of: store.sessionID) { _, _ in store.codeExpandedPane = nil }
        .onChange(of: store.showCodeEnvironment) { _, open in if !open && store.codeExpandedPane == "environment" { store.codeExpandedPane = nil } }
        .onChange(of: store.showCodeSubagents) { _, open in if !open && store.codeExpandedPane == "subagents" { store.codeExpandedPane = nil } }
        .onChange(of: store.activeCodexSubagents.isEmpty) { _, empty in
            if empty && store.showCodeSubagents {
                if store.codeExpandedPane == "subagents" { store.codeExpandedPane = nil }
                store.showCodeSubagents = false
            }
        }
        .onChange(of: store.showCodeChanges) { _, open in if !open && store.codeExpandedPane == "changes" { store.codeExpandedPane = nil } }
        .onChange(of: store.showInspector) { _, open in if !open && store.codeExpandedPane == "files" { store.codeExpandedPane = nil } }
        .onChange(of: store.showCodeTerminal) { _, open in if !open && store.codeExpandedPane == "terminal" { store.codeExpandedPane = nil } }
        .onChange(of: store.previewFile?.id) { _, file in
            guard file == nil, store.codeExpandedPane == "preview" else { return }
            store.codeExpandedPane = nil
        }
        .onChange(of: store.isRunning) { old, new in if old && !new { Task { await workspace.refresh(root: store.workspace) } } }
        .animation(reduceMotion ? nil : .timingCurve(0.25, 0.1, 0.35, 1, duration: 0.3), value: home)
    }
    @ViewBuilder private var conversationArea: some View {
        if store.codePaneSessionIDs.count > 1 {
            GeometryReader { geometry in
                if geometry.size.width < 720 && geometry.size.height < CGFloat(store.codePaneSessionIDs.count) * 220 {
                    VStack(spacing: 0) {
                        ScrollView(.horizontal) {
                            HStack(spacing: 4) {
                                ForEach(store.codePaneSessionIDs, id: \.self) { id in
                                    Button { Task { await store.focusCodePane(id) } } label: { Text(store.codeConversationSnapshot(id).sessionTitle).font(Theme.sans(12)).lineLimit(1).frame(maxWidth: 180).padding(.horizontal, 10).frame(height: 28) }
                                        .buttonStyle(ReferenceButtonStyle(selected: id == store.sessionID)).accessibilityIdentifier("code.compact-pane." + id)
                                }
                            }.padding(.horizontal, 8)
                        }.scrollIndicators(.hidden).frame(height: 34)
                        if let id = store.sessionID, store.codePaneSessionIDs.contains(id) { splitPane(id) }
                    }
                } else if geometry.size.width < 720 {
                    VSplitView { ForEach(store.codePaneSessionIDs, id: \.self) { id in splitPane(id).frame(minHeight: 180) } }
                } else if store.codePaneSessionIDs.count == 2 {
                    HSplitView { ForEach(store.codePaneSessionIDs, id: \.self) { id in splitPane(id).frame(minWidth: 300) } }
                } else {
                    VSplitView {
                        HSplitView { ForEach(Array(store.codePaneSessionIDs.prefix(2)), id: \.self) { id in splitPane(id).frame(minWidth: 300) } }.frame(minHeight: 180)
                        HSplitView { ForEach(Array(store.codePaneSessionIDs.dropFirst(2)), id: \.self) { id in splitPane(id).frame(minWidth: 300) } }.frame(minHeight: 180)
                    }
                }
            }.accessibilityIdentifier("code.split-workspace")
        } else { primary }
    }
    private func splitPane(_ id: String) -> some View {
        let active = id == store.sessionID, display = store.codeConversationSnapshot(id)
        return GeometryReader { geometry in
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { Task { await store.focusCodePane(id) } } label: {
                    Text(display.sessionTitle).font(Theme.sans(14, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain).help(display.sessionTitle)
                if !display.permissions.isEmpty || !display.questions.isEmpty { CDSIcon(symbol: "Hand", size: 14).foregroundStyle(Theme.clay) }
                if display.isRunning {
                    let paneProviderKind: CodeProviderMark.Kind = switch display.codeProvider {
                    case .codex: .codex
                    case .antigravity: .antigravity
                    case .pi: .pi
                    }
                    ProviderLoadingView(kind: paneProviderKind, label: "处理中", size: 13, delay: 0)
                }
                if active {
                    callButton
                    if store.codeProvider == .codex, !store.activeCodexSubagents.isEmpty {
                        panelButton("AgentsSimple", CodexSubagentPresentation.buttonTooltip(subagents: store.activeCodexSubagents, locale: store.interfaceLocale), selected: store.showCodeSubagents) { store.showCodeSubagents.toggle() }
                    }
                    panelButton("CommandLinePrompt", "终端", selected: store.showCodeTerminal) { store.showCodeTerminal.toggle() }
                    panelButton("Folder", "文件", selected: store.showInspector) { store.showInspector.toggle() }
                    panelButton("ListCard", "会话栏", selected: store.showCodeEnvironment, neutral: true) { store.showCodeEnvironment.toggle() }
                }
                Button { store.closeCodePane(id) } label: { CDSIcon(symbol: "X", size: 14).frame(width: 24, height: 28) }
                    .buttonStyle(SidebarButtonStyle()).help("关闭分屏").accessibilityLabel("关闭分屏")
            }.padding(.horizontal, 12).frame(height: 46).background(Theme.canvas)
            .overlay(alignment: .bottom) { Rectangle().fill(active ? Theme.secondary.opacity(0.25):Theme.border).frame(height: 0.5) }
            if active { CodeCallDeck(available: max(60, geometry.size.height - dockHeight - 100)) }
            ZStack(alignment: .bottom) {
                ChatTranscriptSurface(bottomInset: active ? dockHeight:0, dockTopInset: active ? 10:0, conversationID: id, sendMotionMode: .code)
                if active { composerDock.background(ConversationDockBackdrop(topInset: 10)) }
            }
            .overlay(alignment: .topTrailing) {
                if active && panels {
                    GeometryReader { geometry in
                        CodePaneStack(state: workspace, availableHeight: max(0, geometry.size.height - dockHeight - 16), includeEnvironment: true)
                            .frame(width: min(store.codeExpandedPane == nil ? 380:780, max(0, geometry.size.width - 24)))
                            .padding(.trailing, 12).padding(.top, 4)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                }
            }
        }.environment(\.plaudeContentWidth, geometry.size.width)
            .background(Theme.canvas)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { if !active { Task { await store.focusCodePane(id) } } })
            .accessibilityIdentifier("code.pane." + id)
        }
    }
    private var primary: some View {
        VStack(spacing: 0) {
            header
            CodeCallDeck()
            ZStack(alignment: .bottom) {
            ChatTranscriptSurface(bottomInset: home ? 0 : dockHeight, dockTopInset: 10, sendMotionMode: .code)
                .frame(maxHeight: .infinity)
                .opacity(home ? 0 : 1)
                .allowsHitTesting(!home)
                .accessibilityHidden(home)
                .clipped()
            if home {
                GeometryReader { geometry in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 26) {
                            HStack(spacing: 9) {
                                ZStack {
                                    if store.codeProvider == .codex {
                                        CodeProviderMark(kind: .codex, size: 23, hero: true)
                                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.88)))
                                    } else if store.codeProvider == .antigravity {
                                        CodeProviderMark(kind: .antigravity, size: 24, accent: true, hero: true)
                                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.88)))
                                    } else {
                                        ConversationMotionAnchor(motion: store.conversationSendMotion, mode: .code, kind: .welcome)
                                            .frame(width: 23, height: 23)
                                            .launchDestination()
                                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.88)))
                                    }
                                }
                                .frame(width: 24, height: 24)
                                .accessibilityHidden(true)

                                HomeGreetingText(
                                    text: store.codeProvider == .codex
                                        ? codexHomePrompt
                                        : store.codeProvider == .antigravity
                                            ? store.antigravityHomeGreeting
                                            : store.homeGreeting,
                                    font: Theme.sans(20, weight: .medium),
                                    tracking: -0.3,
                                    maximumLines: nil
                                )
                                .id(store.codeProvider)
                                .launchReveal(.greeting)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 2)))
                            }

                            ZStack(alignment: .topLeading) {
                                if store.codeProvider == .codex {
                                    CodexHomeView()
                                        .id(CodeProvider.codex)
                                        .transition(AppMotion.detail(reduced: reduceMotion, forward: true))
                                } else if store.codeProvider == .antigravity {
                                    AntigravityHomeView()
                                        .id(CodeProvider.antigravity)
                                        .transition(AppMotion.detail(reduced: reduceMotion, forward: true))
                                } else {
                                    CodeActivityOverview()
                                        .id(CodeProvider.pi)
                                        .transition(AppMotion.detail(reduced: reduceMotion, forward: false))
                                }
                            }.launchReveal(.details)
                        }
                        .animation(reduceMotion ? nil : AppMotion.layout, value: store.codeProvider)
                        .frame(maxWidth: .infinity, minHeight: max(0, geometry.size.height - 24), alignment: .topLeading)
                        .padding(.horizontal, horizontalInset).padding(.top, 9).padding(.bottom, 30)
                    }.scrollIndicators(.hidden)
                    .safeAreaInset(edge: .bottom, spacing: 0) { composerDock.launchReveal(.composer) }
                }
                .transition(.identity)
            } else {
                composerDock
                    .frame(maxWidth: .infinity)
                    .background(ConversationDockBackdrop(topInset: 10))
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .identity))
            }
            }.overlay(alignment: .topTrailing) {
                GeometryReader { geometry in
                    let available = max(0, geometry.size.height - dockHeight - 16)
                    let width = min(store.codeExpandedPane == nil ? 380 : 780, max(0, geometry.size.width - 24))
                    CodePaneStack(state: workspace, availableHeight: available, includeEnvironment: true)
                        .frame(width: width)
                        .padding(.trailing, 12).padding(.top, 4)
                        .scaleEffect(floatingPanels || reduceMotion ? 1 : 0.96, anchor: .topTrailing)
                        .offset(x: floatingPanels || reduceMotion ? 0 : 8, y: floatingPanels || reduceMotion ? 0 : -6)
                        .opacity(floatingPanels ? 1 : 0)
                        .allowsHitTesting(floatingPanels)
                        .accessibilityHidden(!floatingPanels)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .clipped()
                }
            }.animation(reduceMotion ? nil : AppMotion.layout, value: floatingPanels)

        }
    }

    private var composerDock: some View {
        CodeComposerDock(home: home, branch: workspace.isGit ? workspace.branch : "", heightChanged: { dockHeight = $0 })
            .background {
                ConversationMotionAnchor(motion: store.conversationSendMotion, mode: .code, kind: .composer)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
    }
    private var codexHomePrompt: String {
        let workspace = store.workspaceName
        let template = store.codexHomeGreeting.isEmpty
            ? HomeCopy.providerGreeting(for: .codex, locale: store.interfaceLocale)
            : store.codexHomeGreeting
        let target = (workspace != "未选择文件夹" && !workspace.isEmpty) ? workspace : "Plaude"
        return template.replacingOccurrences(of: "{project}", with: target)
    }

    private var header: some View {
        GeometryReader { geometry in
        let contentWidth = geometry.size.width
        ZStack {
            WindowDragArea()
            HStack(spacing: 4) {
                if !store.sidebarVisible {
                    Color.clear.frame(width: 77)
                    SidebarToggleButton()
                } else {
                    Color.clear.frame(width: 10)
                }
                if !home {
                    SessionTabsView().padding(.leading, 4).frame(minWidth: 50).layoutPriority(-1)
                    if contentWidth >= 560 {
                        Button { store.requestNewConversation() } label: { CDSIcon(symbol:"Add",size:16).frame(width:26,height:28) }
                            .buttonStyle(SidebarButtonStyle()).help("新建 Code 会话").accessibilityLabel("新建 Code 会话")
                            .disabled(!store.canCreateConversation || store.hasBlockingDialog)
                    }
                    Spacer(minLength: 4)
                    callButton
                    if contentWidth >= 340 {
                    panelButton("ListCard", store.codeProvider == .codex ? "环境与上下文" : "会话栏", selected: store.showCodeEnvironment, neutral: true) { store.codeExpandedPane = nil; store.showCodeEnvironment.toggle() }
                    Rectangle().fill(Theme.border).frame(width: 1, height: 18).padding(.horizontal, 2)
                    if store.codeProvider == .codex, !store.activeCodexSubagents.isEmpty {
                        panelButton("AgentsSimple", CodexSubagentPresentation.buttonTooltip(subagents: store.activeCodexSubagents, locale: store.interfaceLocale), selected: store.showCodeSubagents) {
                            store.codeExpandedPane = nil
                            store.showCodeSubagents.toggle()
                        }
                        .accessibilityIdentifier("code.subagents-toggle")
                    }
                    panelButton("CommandLinePrompt", "终端", selected: store.showCodeTerminal) { store.codeExpandedPane = nil; store.showCodeTerminal.toggle() }
                    panelButton("FileDiff", "改动", selected: store.showCodeChanges) { store.codeExpandedPane = nil; store.showCodeChanges.toggle() }
                    panelButton("Play", "预览", selected: store.previewFile != nil) {
                        store.codeExpandedPane = nil
                        if store.previewFile != nil { store.previewFile = nil }
                        else { store.previewFile = LocalArtifact.discover(in: store.transcript.items, workspace: store.workspace).first }
                    }.disabled(store.previewFile == nil && LocalArtifact.discover(in: store.transcript.items, workspace: store.workspace).isEmpty)
                    }
                    panelButton("Folder", "文件", selected: store.showInspector) { store.codeExpandedPane = nil; store.showInspector.toggle() }
                    Menu {
                        Picker("AI 工具", selection: Binding(get: { store.codeProvider }, set: { store.selectCodeProvider($0) })) {
                            Text("Code").tag(CodeProvider.pi)
                        }.disabled(store.isLoading || store.isSubmitting || store.isConnecting)
                        Divider()
                        Button("界面模组…") { store.showDesktopMods = true }
                        Button("侧聊") { store.toggleCodeSideChat() }.disabled(!store.codeSideChatAvailable)
                        if store.codePaneSessionIDs.count > 1 { Button("关闭其他分屏") { store.closeOtherCodePanes() } }
                        Divider()
                        if contentWidth < 560 {
                            Button("新建 Code 会话") { store.requestNewConversation() }.disabled(!store.canCreateConversation || store.hasBlockingDialog)
                            Divider()
                        }
                        if contentWidth < 340 {
                            Button("环境与上下文") { store.showCodeEnvironment.toggle() }
                            if store.codeProvider == .codex, !store.activeCodexSubagents.isEmpty {
                                Button("子代理") { store.showCodeSubagents.toggle() }
                            }
                            Button("终端") { store.showCodeTerminal.toggle() }
                            Button("工作区改动") { store.showCodeChanges.toggle() }
                            Button("预览交付文件") { store.previewFile = LocalArtifact.discover(in: store.transcript.items, workspace: store.workspace).first }
                            Button("切换工作区…") { store.chooseWorkspace() }.disabled(store.busy)
                            Divider()
                        }
                        if let current = store.currentSession {
                            NavigationSessionMenu(row:current)
                            if store.codeProvider == .pi {
                                Button("创建会话分支") { Task { await store.forkCurrentSession() } }.disabled(store.busy)
                                if store.desktopState["canUndo"] == .bool(true) { Button("撤销文件恢复") { Task { await store.undoFileRestore() } }.disabled(store.busy) }
                            }
                            Divider()
                        }
                        Toggle("仅在此会话保持电脑唤醒", isOn: $store.keepCodeAwake)
                        Picker("对话视图", selection: $codeTranscriptMode) {
                            Text("Normal").tag("normal"); Text("Thinking").tag("thinking"); Text("Verbose").tag("verbose")
                        }
                        Divider()
                        Button("导出对话…") { store.exportConversation() }
                        Button("在访达中显示工作区") { NSWorkspace.shared.open(URL(fileURLWithPath: store.workspace)) }
                    } label: { CDSIcon(symbol: "DotsVertical", size: 18).frame(width: 24, height: 28) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                } else {
                    if !store.workspaceSessions.isEmpty {
                        SessionTabsView().padding(.leading, 4)
                        Button { store.requestNewConversation() } label: { CDSIcon(symbol:"Add",size:16).frame(width:26,height:28) }.buttonStyle(SidebarButtonStyle()).help("新建 Code 会话").accessibilityLabel("新建 Code 会话")
                    }
                    else { Spacer() }
                    callButton
                }
            }.padding(.trailing, 12)
        }
        }.frame(height: 46)
    }
    @ViewBuilder private var callButton: some View {
        if store.isWorkspaceVoiceTarget && store.conversationVoice == nil {
            let owner = store.composerQuoteKey
            let title = InterfaceLanguage.text("语音通话", locale: store.interfaceLocale)
            panelButton("Phone", title, selected: false) {
                guard store.mode == .code, store.composerQuoteKey == owner else { return }
                store.startConversationVoice()
            }.disabled(!store.canStartConversationVoice).accessibilityIdentifier("workspace.call.start")
        }
    }
    private func panelButton(_ icon: String, _ title: String, selected: Bool, neutral: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CDSIcon(symbol: icon, size: 18).frame(width: 26, height: 28)
        }.buttonStyle(ReferenceButtonStyle(selected: selected && !neutral, expanded: selected && neutral, radius: 7)).foregroundStyle(selected && !neutral ? Theme.adaptive(0x275681, 0x7AA7D9) : Theme.secondary).help(title).accessibilityLabel(title)
    }
}

private struct CodeComposerDock: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeContentWidth) private var contentWidth
    let home: Bool
    let branch: String
    let heightChanged: (CGFloat) -> Void
    var body: some View {
        VStack(spacing: 8) {
                PlanReviewCard()
                if store.desktopState["canUndo"] == .bool(true) {
                    HStack { Text("已恢复文件检查点").font(Theme.sans(12)).foregroundStyle(Theme.quiet); Spacer(); Button("撤销文件恢复") { Task { await store.undoFileRestore() } }.disabled(store.busy) }.font(Theme.sans(12))
                }
                if let session = store.sessionID, let request = store.codexApprovalRequests(for: session).first {
                    let requestID = request["id"].string
                    CodeProviderPermissionDock(provider: .codex, session: session, requestID: requestID).id(requestID)
                } else if store.codeProvider == .pi, let permission = store.permissions.first(where: { $0.antigravityOwner == nil }) {
                    PermissionCard(request: permission)
                }
                if let error = store.error {
                    let modelResolutionFailed = error == RPCError.modelResolutionMessage
                    HStack(spacing: 8) {
                        CDSIcon(symbol: "WarningCircle", size: 16).foregroundStyle(Theme.clay)
                        Text(InterfaceLanguage.text(error, locale: store.interfaceLocale)).font(Theme.sans(12)).lineLimit(3).plaudeSelectableText()
                        Spacer()
                        Button(InterfaceLanguage.text(modelResolutionFailed ? "配置模型…" : "重新连接", locale: store.interfaceLocale)) {
                            if modelResolutionFailed { store.showModelCLI = true }
                            else { Task { await store.connect() } }
                        }.buttonStyle(MotionButtonStyle()).disabled(store.busy)
                    }.padding(12).background(Theme.softClay.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
                if !home { QuestionDockView() }
                if let session = store.sessionID, let request = store.antigravityApprovalRequests(for: session).first {
                    let requestID = request["id"].string
                    CodeProviderPermissionDock(provider: .antigravity, session: session, requestID: requestID).id(requestID)
                }
                CodeComposerView(home: home, branch: branch)
            }.frame(maxWidth: 1100).padding(.horizontal, contentWidth < 560 ? 16:40).padding(.top, 10).padding(.bottom, 8)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heightChanged($0) }
    }
 }

struct CodeComposerView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeContentWidth) private var contentWidth
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    let home: Bool
    let branch: String
    @ViewState private var composerFocused = false
    @ViewState private var height: CGFloat = 32
    @ViewState private var commandIndex = 0
    @ViewState private var commandsDismissed = false
    private var primaryMode: ComposerPrimaryMode {
        let value = ComposerPrimaryMode.resolve(running:(store.isRunning || store.workSessionRunning(store.sessionID)) && !store.canReplyToQuestion,text:store.draft,
                 hasAttachments:!store.attachments.isEmpty,dictating:store.isDictating,answering:store.activeQuestionPayload != nil)
        return value == .call && (!store.isWorkspaceVoiceTarget || store.conversationVoice != nil) ? .send : value
    }
    private var matchingCommands: [JSON] {
        guard !commandsDismissed, !store.isRunning, store.draft.hasPrefix("/"), !store.draft.contains(where: \.isWhitespace) else { return [] }
        return Array(store.desktopCodeCommands.filter { ("/" + $0["name"].string).localizedCaseInsensitiveContains(store.draft) }.prefix(8))
    }
    private var prompt: String {
        if store.activeQuestionPayload != nil { return InterfaceLanguage.text("或者直接回复…") }
        if store.callBackgroundTasks.contains(where:{ $0.sessionID == store.sessionID }) { return InterfaceLanguage.text("补充任务…") }
        if store.planning { return store.homeCopy.codePlanning.text }
        if home {
            if store.codeProvider == .codex, !store.codexHomePrompt.isEmpty { return store.codexHomePrompt }
            if store.codeProvider == .antigravity, !store.antigravityHomePrompt.isEmpty { return store.antigravityHomePrompt }
            return store.homePrompt
        }
        return store.isRunning ? store.homeCopy.codeRunning.text : store.homeCopy.codeFollowUp.text
    }
    var body: some View {
        let editProfile = store.profile, editOwner = store.composerQuoteKey
        VStack(alignment: .leading, spacing: 8) {
            if store.hasEnabledDesktopMods { DesktopModsView().frame(height: store.desktopModsHeight).id(store.profile + ":" + String(store.desktopModsRevision)) }
            if !store.queuedPrompts.isEmpty { CodePromptQueue() }
            if home {
                CodeContextFlow {
                        ReferenceMenuButton(accessibilityLabel: "选择运行环境", items: [
                            .init(id: "local", title: "这台电脑", symbol: "Laptop", checked: true),
                            .divider,
                            .init(id: "manage", title: "环境与上下文", symbol: "ListCard"),
                            .init(id: "save", title: "保存环境", symbol: "Add")
                        ], kind: .secondary, onSelect: { id in
                            if id == "save" { CodeEnvironmentArchive.save(store: store) }
                            else { store.showCodeEnvironment = true; store.codeExpandedPane = nil }
                        }) { pillLabel("Local", icon: "Laptop").padding(.horizontal, 7).frame(height: 24) }
                            .fixedSize().help("选择运行环境").accessibilityIdentifier("code.environment-picker")
                        ReferenceMenuButton(accessibilityLabel:"选择工作区",items:store.userProjects.enumerated().map { index,path in
                            ReferenceMenuItem(id:"project-"+String(index),title:URL(fileURLWithPath:path).lastPathComponent,symbol:"Folder",checked:path == store.workspace)
                        } + CodeEnvironmentArchive.environments.map { ReferenceMenuItem(id: "environment-" + $0.id, title: $0.name, symbol: "Computer") } + [.divider,.init(id:"choose",title:"选择文件夹…",symbol:"FolderPlus"),.init(id:"finder",title:"在访达中显示",symbol:"Folder")],kind: .secondary,onSelect:{ id in
                            guard !store.busy else { return }
                            if id.hasPrefix("environment-") { CodeEnvironmentArchive.apply(String(id.dropFirst(12)), store: store) }
                            else if id == "choose" { store.chooseWorkspace() }
                            else if id == "finder" { NSWorkspace.shared.open(URL(fileURLWithPath:store.workspace)) }
                            else if let index=Int(id.dropFirst(8)),store.userProjects.indices.contains(index) { store.useWorkspace(store.userProjects[index]) }
                        }) { pillLabel(store.workspaceName,icon:"Folder").padding(.horizontal,7).frame(height:24) }
                            .fixedSize().disabled(store.busy).help("选择工作区").accessibilityIdentifier("code.workspace-picker")
                            .codeClawdTarget("code.project", scene: .project)
                        if !branch.isEmpty {
                            if store.codeProvider == .codex {
                                HStack(spacing: 5) {
                                    CDSIcon(symbol: "GitBranch", size: 14)
                                    Text(branch).lineLimit(1)
                                }
                                .font(Theme.sans(12))
                                .foregroundStyle(Theme.quiet)
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 0.6))
                            } else {
                                CodeBranchWorktree(branch: branch)
                            }
                        }
                        if store.codeProvider == .pi {
                            ForEach(store.codeAdditionalFolders, id: \.self) { path in
                                HStack(spacing: 4) {
                                    CDSLabel(title: URL(fileURLWithPath: path).lastPathComponent, symbol: "Folder", size: 14)
                                    Button { store.codeAdditionalFolders.removeAll { $0 == path } } label: { CDSIcon(symbol: "X", size: 11) }.buttonStyle(MotionButtonStyle()).accessibilityLabel("移除文件夹 \(path)")
                                }.font(Theme.sans(12)).padding(.horizontal, 7).frame(height: 24).background(Theme.hover, in: RoundedRectangle(cornerRadius: 6)).help(path)
                            }
                            Button { store.addCodeFolder() } label: { CDSIcon(symbol: "FolderPlus", size: 15).frame(width: 27, height: 24) }
                                .buttonStyle(ReferenceButtonStyle(kind: .secondary)).disabled(store.busy).help("添加其他文件夹").accessibilityLabel("添加其他文件夹").accessibilityIdentifier("code.add-folder")
                        }
                }.padding(.vertical, 1)
            }
            if !matchingCommands.isEmpty {
                VStack(spacing: 1) {
                    ForEach(Array(matchingCommands.enumerated()), id: \.offset) { index, command in
                        Button { completeCommand(command) } label: {
                            HStack(spacing: 10) {
                                Text("/" + command["name"].string).font(Theme.sans(12, design: .monospaced)).frame(minWidth: 95, alignment: .leading)
                                Text(command["description"].string).font(Theme.sans(11)).foregroundStyle(Theme.quiet).lineLimit(1)
                                Spacer(minLength: 0)
                                if commandIndex == index { CDSIcon(symbol: "ArrowReturn", size: 13).foregroundStyle(Theme.quiet) }
                            }.padding(.horizontal, 10).frame(height: 29).background(commandIndex == index ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 5))
                        }.buttonStyle(.plain).accessibilityLabel("/" + command["name"].string + " · " + command["description"].string).onHover { if $0 { commandIndex = index } }
                    }
                }.padding(5).background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.6)).accessibilityElement(children: .contain).accessibilityLabel("Plaude 命令建议")
            }
            VStack(alignment: .leading, spacing: 6) {
                ComposerQuotes()
                ComposerAttachmentStrip(files: store.attachments, draft: store.draft, previews: store.videoLinkPreviews,
                    spacing: 8, insets: .init(top: 10, leading: 10, bottom: 10, trailing: 10),
                    allowsVideoActions: !store.isLoading,
                    removeFile: { item in store.attachments.removeAll { $0.id == item.id } },
                    removeVideo: { link in
                        guard store.profile == editProfile, store.composerQuoteKey == editOwner,
                              store.mode == .code, store.page == .conversation else { return }
                        store.removeComposerVideoLink(link)
                    })
                HStack(alignment: .bottom, spacing: 4) {
                    Menu {
                        Button("添加文件…") { store.attachFiles() }
                        Button("选择文件夹…") { store.chooseWorkspace() }
                    } label: { CDSIcon(symbol: "Add", size: 20).frame(width: 32, height: 32) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(width: 32, height: 32).modifier(ReferenceHoverSurface()).accessibilityLabel("添加")
                    NativeComposer(text: $store.draft, height: $height, enabled: !store.isLoading,
                                   placeholder: prompt, fontSize: 16, minimumHeight: 32, verticalInset: 5, focusRevision: store.composerFocusRevision,
                                   editIdentity: editProfile + "\n" + editOwner,
                                   onQueue: { if store.isRunning && store.activeQuestionPayload == nil { store.queueCodePrompt() } else { Task { await store.send() } } },
                                   onCommandKey: handleCommandKey,
                                   onPasteAttachments:store.pasteAttachments, onFocusChange: { composerFocused = $0 },
                                   onTextEdit: { before, after, range in
                                       guard store.profile == editProfile, store.composerQuoteKey == editOwner, store.mode == .code, store.page == .conversation else { return }
                                       store.applyComposerEdit(before: before, after: after, range: range)
                                   }, onSubmit: { if store.isRunning && store.activeQuestionPayload == nil { store.queueCodePrompt(sendNow: true) } else { Task { await store.send() } } }).frame(height: height)
                        .codeClawdTarget("code.prompt", scene: .prompt, contentWidth: (prompt as NSString).size(withAttributes: [.font: Theme.nsSans(16)]).width + 8)
                    ComposerPrimaryAction(running: primaryMode == .stop, submitting: store.isSubmitting,
                                          stopping: store.isCancelling, canSend: primaryMode == .call ? store.canStartConversationVoice : store.canSend,
                                          code:true,providerKind:store.codeProvider == .codex ? .codex : store.codeProvider == .antigravity ? .antigravity : .pi,voiceCall:primaryMode == .call) {
                        switch primaryMode {
                        case .stop: store.cancel()
                        case .call: if store.mode == .code, store.profile == editProfile, store.composerQuoteKey == editOwner { store.startConversationVoice() }
                        case .send: Task { await store.send() }
                        }
                    }
                }.padding(.horizontal, 12).padding(.vertical, 8)
            }.modifier(ComposerSurface(focused: composerFocused, radius: 16))
                .codeClawdTarget("code.input", scene: .patrol)
            HStack(spacing: 6) {
                ApprovalPickerButton()
                Spacer(minLength: 6)
                let loadingModel = store.codexCatalogLoading || store.antigravityCatalogLoading
                let activeProviderKind: CodeProviderMark.Kind = store.codeProvider == .codex ? .codex : store.codeProvider == .antigravity ? .antigravity : .pi
                let activeModelText = store.modelName.isEmpty
                    ? InterfaceLanguage.text(loadingModel ? "读取中…" : "选择模型", locale: store.interfaceLocale)
                    : store.modelName
                Button {
                    store.showApprovalPicker = false
                    store.showEffortPicker = false; store.showContextUsage = false; store.showModelPicker.toggle()
                    if store.showModelPicker { Task { await store.prepareModelPicker() } }
                } label: {
                    HStack(spacing: 5) {
                        if loadingModel && store.modelName.isEmpty {
                            ProviderLoadingView(kind: activeProviderKind, label: "读取中…", size: 13, delay: 0)
                        }
                        Text(activeModelText)
                            .font(Theme.sans(12, weight: .medium))
                            .foregroundStyle(store.modelName.isEmpty ? Theme.quiet : Theme.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .contentTransition(.opacity)
                            .animation(reduceMotion ? nil : AppMotion.state, value: activeModelText)
                        CDSIcon(symbol: "CaretDown", size: 9)
                            .foregroundStyle(Theme.quiet)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                    .frame(maxWidth: contentWidth < 460 ? 136 : 210, alignment: .trailing)
                }
                .buttonStyle(ReferenceButtonStyle(expanded: store.showModelPicker, radius: 6))
                .disabled(store.busy)
                .anchorPreference(key: ModelPickerAnchorKey.self, value: .bounds) { $0 }
                .help(activeModelText)
                .accessibilityLabel("选择模型：\(activeModelText)")
                .codeClawdTarget("code.model", scene: .model)

                let effortLevel = store.reasoning?.level
                let effortTheme = EffortPeakTheme(provider: store.codeProvider)
                let peakEffort = effortLevel.map { level in
                    store.reasoningLevels.last == level && ["xhigh", "max", "ultra"].contains(level)
                } ?? false
                let effortLabel = effortLevel.map { InterfaceLanguage.text(effortName($0), locale: store.interfaceLocale) }
                    ?? InterfaceLanguage.text("思考强度", locale: store.interfaceLocale)
                Button {
                    store.showApprovalPicker = false
                    store.showModelPicker = false; store.showContextUsage = false; store.showEffortPicker.toggle()
                    if store.showEffortPicker { Task { await store.prepareEffortPicker() } }
                } label: {
                    HStack(spacing: 4) {
                        CDSIcon(symbol: "ExtendedThinking", size: 13)
                            .foregroundStyle(peakEffort ? effortTheme.accentColor : Theme.quiet)
                        if contentWidth >= 380 {
                            Text(effortLabel)
                                .font(Theme.sans(12, weight: peakEffort ? .medium : .regular))
                                .foregroundStyle(peakEffort ? effortTheme.accentColor : Theme.secondary)
                                .lineLimit(1)
                                .contentTransition(.opacity)
                                .animation(reduceMotion ? nil : AppMotion.state, value: effortLevel)
                            CDSIcon(symbol: "CaretDown", size: 9)
                                .foregroundStyle(Theme.quiet)
                        }
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 26)
                }
                .buttonStyle(ReferenceButtonStyle(expanded: store.showEffortPicker, radius: 6))
                .disabled(store.busy)
                .anchorPreference(key: EffortPickerAnchorKey.self, value: .bounds) { $0 }
                .accessibilityLabel("调整思考强度")
                .help(effortLabel)
                .codeClawdTarget("code.effort", scene: .effort)

                ContextUsageView()
            }
            .foregroundStyle(Theme.secondary)
            .padding(.horizontal, 4)
        }.onChange(of: store.draft) { _, draft in
            commandIndex = 0; commandsDismissed = false
            if draft.hasPrefix("/"), store.commands.isEmpty, store.isConnected, !store.busy { Task { await store.prepareSession() } }
        }
    }
    private func completeCommand(_ command: JSON) {
        store.draft = "/" + command["name"].string + " "; store.composerFocusRevision += 1
    }
    private func handleCommandKey(_ key: UInt16) -> Bool {
        let commands = matchingCommands
        if key == 53, commands.isEmpty { return store.codeEscape() }
        guard !commands.isEmpty else { return false }
        switch key {
        case 125: commandIndex = (commandIndex + 1) % commands.count
        case 126: commandIndex = (commandIndex - 1 + commands.count) % commands.count
        case 36, 76, 48: completeCommand(commands[min(commandIndex, commands.count - 1)])
        case 53: commandsDismissed = true
        default: return false
        }
        return true
    }
    private func pillLabel(_ title: String, icon: String) -> some View {
        HStack(spacing: 6) { CDSIcon(symbol: icon, size: 15); Text(title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 160, alignment: .leading) }.font(Theme.sans(12))
    }
}

private struct CodeContextPill: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 7).frame(height: 24)
            .modifier(ReferenceMenuTrackingSurface())
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 0.6))
            .shadow(color: .black.opacity(0.04), radius: 1, y: 1)
    }
}


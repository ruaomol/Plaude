import SwiftUI
import PiKit

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject private var preferences: InterfacePreferences
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ViewState private var conversationDockHeight: CGFloat = 0
    @AppStorage("sidebarPreferredWidth") private var preferredSidebarWidth = 288.0
    @ViewState private var liveSidebarWidth: Double?
    private var reducedMotion: Bool { InterfaceMotion.reduced(mode:preferences.motion,system:systemReduceMotion) }
    private var navigationMotion: Animation? { reducedMotion ? nil : AppMotion.navigation }
    private var panelMotion: Animation? { reducedMotion ? nil : AppMotion.panel }
    private var sidebarInteractionEnabled: Bool { !store.showSettings && !store.showSearch && store.attachmentPreview == nil && store.sessionDeletion.isEmpty }
    private var visibleChrome: Set<String> {
        var active = Set<String>()
        if store.sidebarVisible { active.insert("sidebar") }
        if store.showModelPicker || store.showEffortPicker || store.showApprovalPicker || store.showContextUsage {
            active.insert("composer-menu")
        }
        if store.showChatActivity || store.showInspector || store.dot.panelOpen { active.insert("side-panel") }
        if store.mode == .code {
            if store.showCodeTerminal { active.insert("code-terminal") }
            if store.showCodeChanges { active.insert("code-changes") }
            if store.showCodeSubagents { active.insert("code-subagents") }
            if store.showCodeEnvironment { active.insert("code-environment") }
        }
        if store.showMobileRemote { active.insert("remote") }
        if store.attachmentPreview != nil { active.insert("preview") }
        return active
    }
    private var codePanelsVisible: Bool {
        guard store.mode == .code else { return false }
        return store.showCodeEnvironment || store.showCodeSubagents || store.showCodeChanges ||
            store.showCodeTerminal || store.showInspector || store.previewFile != nil
    }
    private var showingBotConversationOverlay: Bool {
        store.botPrivateExchangeSelection == nil && store.botConversationPreview != nil
    }
    var body: some View {
        GeometryReader { window in
        let sidebarMaximum = SidebarInteraction.maximum(windowWidth: window.size.width)
        let sidebarChromeWidth = SidebarInteraction.clamped(liveSidebarWidth ?? preferredSidebarWidth, maximum: sidebarMaximum)
        let sidebarWidth: CGFloat = store.mode == .bot ? 88 : sidebarChromeWidth
        let contentWidth = window.size.width - (store.sidebarVisible ? sidebarWidth + 0.5 : 0)
        WorkspaceSidebarLayout(railWidth: sidebarWidth,
            occupiedWidth: store.sidebarVisible ? sidebarWidth + 0.5 : 0,
            sidebarOffset: store.sidebarVisible || store.sidebarPreview ? 0 : -sidebarChromeWidth - 20) {
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                if store.mode == .bot && ![.scheduled, .customize, .artifacts].contains(store.page) {
                    BotWorkspaceView()
                } else if store.mode == .duet && store.page == .conversation {
                    DotWorkspace { errorBanner($0) }
                } else if store.mode == .chat && store.page == .conversation {
                    ChatWorkspace { header(contentWidth: contentWidth, sidebarChromeWidth: sidebarChromeWidth, sidebarWidth: sidebarWidth) }
                        conversation: { chatConversation(contentWidth: contentWidth) }
                } else {
                    if store.page != .customize && (store.mode != .code || store.page != .conversation) {
                        header(contentWidth: contentWidth, sidebarChromeWidth: sidebarChromeWidth, sidebarWidth: sidebarWidth)
                    }
                    if store.page == .sessions { SessionLibraryView() }
                    else if store.page == .projects { ProjectLibraryView() }
                    else if store.page == .artifacts { ArtifactsLibraryView() }
                    else if store.page == .scheduled { ScheduledTasksView(tasks: store.scheduledTasks) }
                    else if store.page == .customize { CustomizationView(catalog: store.skillLibrary) }
                    else if store.mode == .code { CodeWorkspaceView() }
                    else { chatConversation(contentWidth: contentWidth) }
                }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .id("\(store.mode)-\(store.page)")
                    .modifier(WorkspacePageInteraction(mode: store.mode, page: store.page))
                    .transition(AppMotion.workspaceTransition(reduced: reducedMotion))
                    .allowsHitTesting(store.botPrivateExchangeSelection == nil)
                    .accessibilityHidden(store.botPrivateExchangeSelection != nil)
                    .disabled(store.botPrivateExchangeSelection != nil)
                if let exchange = store.botPrivateExchangeSelection {
                    BotPrivateExchangeView(selection: exchange, viewerID: exchange.viewerID,
                        dismiss: store.closeBotPrivateExchange, retry: store.retryBotPrivateExchange)
                        .id(exchange.id)
                        .transition(reducedMotion ? .identity : .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 8)),
                            removal: .opacity.combined(with: .offset(y: 4))
                        ))
                        .zIndex(1)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(navigationMotion, value: store.mode).animation(navigationMotion, value: store.page)
                .animation(panelMotion, value: store.botPrivateExchangeSelection?.id)
        SidebarView(chromeWidth: sidebarChromeWidth, preferredWidth: $preferredSidebarWidth,
            maximum: sidebarMaximum, interactive: sidebarInteractionEnabled, onResize: { liveSidebarWidth = $0 })
            .background {
                if store.sidebarPreview {
                    (store.mode == .bot ? Theme.canvas : Color(nsColor: .windowBackgroundColor))
                        .shadow(color: .black.opacity(0.13), radius: 14, x: 5, y: 0)
                }
            }
            .allowsHitTesting(store.sidebarVisible || store.sidebarPreview)
            .disabled(!store.sidebarVisible && !store.sidebarPreview)
            .accessibilityHidden(!store.sidebarVisible && !store.sidebarPreview)
            .launchReveal(.sidebar)
            .zIndex(2)
        }
        .animation(sidebarMotion, value: store.sidebarVisible)
        .animation(sidebarMotion, value: store.sidebarPreview)
        .animation(navigationMotion, value: store.mode)
        .clipped()
        .modifier(ConversationWelcomePresentation(reduced: reducedMotion))
        .overlayPreferenceValue(CallNoticeAnchor.self) { anchor in
            GeometryReader { geometry in
                PotsAttention(callBottom: anchor.map { geometry[$0].maxY } ?? 0)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .overlay(alignment:.leading) {
            if store.mode != .bot {
            SidebarResizeHandle(width:$preferredSidebarWidth,maximum:sidebarMaximum,expanded:false,interactive:sidebarInteractionEnabled && !store.sidebarVisible && !store.sidebarPreview,
                onResize:{ liveSidebarWidth = $0 },onVisibilityChange:store.setSidebarVisible,onToggle:store.toggleSidebar)
                .frame(width:8).opacity(store.sidebarVisible ? 0 : 1)
                .allowsHitTesting(!store.sidebarVisible && !store.sidebarPreview)
                .accessibilityHidden(store.sidebarVisible || store.sidebarPreview)
            }
        }
        .background(SidebarPeekMonitor(width: sidebarWidth).environmentObject(store).allowsHitTesting(false))
        .onChange(of: store.page) { previous, page in
            let directoryTabs: Set<SidebarPage> = [.botTeam, .botTasks]
            store.playInterfaceCue(directoryTabs.contains(previous) && directoryTabs.contains(page) ? .workspaceTab : .pageTurn)
            store.dismissSidebarPreview(); store.homeSuggestion = nil; store.draftPreview = nil
            if page != .conversation { store.showChatActivity = false }
        }
        .modifier(WorkspaceMenuAudio(store: store))
        .onChange(of: store.sessionID) { _, _ in store.dismissSidebarPreview() }
        .onChange(of: store.showSettings) { _, shown in
            store.dismissSidebarPreview()
            store.playInterfaceCue(shown ? .panelOpen : .panelClose)
            if shown { store.homeSuggestion = nil; store.draftPreview = nil; store.showModelPicker = false; store.showEffortPicker = false; store.showApprovalPicker = false }
        }
        .onChange(of: store.showSearch) { _, shown in
            store.playInterfaceCue(shown ? .panelOpen : .panelClose)
            if shown { store.dismissMobileRemote(restoreFocus: false) }
        }
        .onChange(of: visibleChrome) { previous, current in
            let added = current.subtracting(previous)
            let removed = previous.subtracting(current)
            if added.contains("sidebar") || removed.contains("sidebar") {
                store.playInterfaceCue(.sidebarToggle)
            } else if added.contains("composer-menu") {
                store.playInterfaceCue(.menuOpen)
            } else {
                store.playInterfaceCue(added.isEmpty ? .panelClose : .panelOpen)
            }
        }
        .overlayPreferenceValue(ClawdPlayTargetKey.self) { targets in
            ZStack {
                if store.clawdAllowed && preferences.desktopClawdEnabled && !preferences.desktopClawdDetached {
                    ClawdMischiefLayer(targets: targets).environmentObject(store)
                        .transition(reducedMotion ? .opacity : .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 8)).animation(.timingCurve(0.22, 0.75, 0.25, 1, duration: 0.22).delay(0.05)),
                            removal: .opacity.animation(.easeOut(duration: 0.09))
                        ))
                }
            }.animation(panelMotion, value: store.clawdAllowed)
        }
        .overlay {
            if preferences.clawdDropTargetActive {
                RoundedRectangle(cornerRadius: 16).stroke(Color.accentColor.opacity(0.7), lineWidth: 2).padding(5).allowsHitTesting(false)
            }
        }
        .overlayPreferenceValue(ModelPickerAnchorKey.self) { anchor in
            if store.showModelPicker, let anchor { ModelPickerLayer(anchor: anchor).environmentObject(store).transition(.opacity) }
        }
        .overlayPreferenceValue(EffortPickerAnchorKey.self) { anchor in
            if store.showEffortPicker, let anchor { EffortPickerLayer(anchor: anchor).environmentObject(store).transition(.opacity) }
        }
        .overlayPreferenceValue(ContextUsageAnchorKey.self) { anchor in
            if store.showContextUsage, let anchor { ContextUsageLayer(anchor: anchor).environmentObject(store).transition(.opacity) }
        }
        .disabled(showingBotConversationOverlay)
        .accessibilityHidden(showingBotConversationOverlay)
        .overlay {
            ZStack {
                if let bot = store.botConversationPreview {
                    Color(red: 0.14, green: 0.13, blue: 0.11).opacity(0.18).ignoresSafeArea()
                        .onTapGesture { store.dismissBotConversationPreview() }
                        .accessibilityHidden(true)
                    BotConversationPeek(bot: bot)
                        .frame(width: min(580, max(280, window.size.width - 56)), height: min(500, max(260, window.size.height - 68)))
                        .background {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Theme.canvas)
                                .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
                        }
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.border.opacity(0.9), lineWidth: 0.65).allowsHitTesting(false))
                        .transition(reducedMotion ? .opacity : .asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.975)).combined(with: .offset(y: 6)),
                            removal: .opacity.combined(with: .scale(scale: 0.985))
                        ))
                }
            }.animation(panelMotion, value: store.botPeekID)
                .opacity(showingBotConversationOverlay ? 1 : 0)
                .allowsHitTesting(showingBotConversationOverlay)
                .accessibilityHidden(!showingBotConversationOverlay)
        }
        .modifier(PublicSetupGate(isPublic: PlaudeEdition.isPublic))
        .disabled(store.showSettings || store.showSearch || store.showMobileRemote || store.botEditor != nil || store.attachmentPreview != nil || !store.sessionDeletion.isEmpty)
        .accessibilityHidden(store.showSettings || store.showSearch || store.showMobileRemote || store.botEditor != nil || store.attachmentPreview != nil || !store.sessionDeletion.isEmpty)
        .overlay {
            if store.showSearch {
                if store.mode == .duet { DotGoTo().transition(.opacity) }
                else { SearchLayer().environmentObject(store).transition(.opacity) }
            }
        }
        .overlay {
            if store.showSettings {
                ZStack {
                    Color(red: 0.16, green: 0.15, blue: 0.13).opacity(0.28).onTapGesture { store.showSettings = false }
                    SettingsView().environmentObject(store).padding(.horizontal, 48).padding(.vertical, 40).modifier(PopupEntrance(anchor: .center))
                }
            }
        }
        .overlay {
            if store.showMobileRemote {
                ZStack {
                    Color.black.opacity(0.23).ignoresSafeArea()
                        .onTapGesture { store.dismissMobileRemote() }.accessibilityHidden(true)
                    MobileLANPairingSheet(maximumHeight: max(220, window.size.height - 64))
                        .frame(width: min(424, max(240, window.size.width - 48)))
                        .modifier(PopupEntrance(anchor: .center))
                }.transition(.opacity)
            }
        }
        .overlay {
            if store.botEditor != nil {
                ZStack {
                    Color(red: 0.14, green: 0.13, blue: 0.12)
                        .opacity(0.30)
                        .ignoresSafeArea()
                        .onTapGesture {
                            if !store.botWorking { store.botEditor = nil }
                        }
                        .accessibilityHidden(true)
                    BotEditorView(maximumHeight: max(320, window.size.height - 56))
                        .environmentObject(store)
                        .id(store.botEditor)
                        .frame(width: min(556, max(360, window.size.width - 48)))
                        .modifier(PopupEntrance(anchor: .center))
                }
                .transition(.opacity)
            }
        }
        .overlay {
            ScheduledTaskEditorOverlay(tasks: store.scheduledTasks, windowSize: window.size)
                .environmentObject(store)
        }
        .blur(radius: store.attachmentPreview?.isImage == true && !reduceTransparency ? 40:0)
        .overlay {
            if let file = store.attachmentPreview {
                GeometryReader { geometry in
                    if file.isImage {
                        AttachmentImagePreview(file:file,images:store.attachmentPreviewImages)
                    } else { ZStack {
                        Color.black.opacity(0.4).onTapGesture { store.attachmentPreview = nil }
                        AttachmentPreview(file: file)
                            .frame(width: min(720, geometry.size.width - 96), height: geometry.size.height - 72)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity) }
                }
            }
        }
        .animation(panelMotion, value: store.showModelPicker)
        .animation(panelMotion, value: store.showEffortPicker)
        .animation(panelMotion, value: store.showSearch)
        .animation(panelMotion, value: store.showSettings)
        .animation(panelMotion, value: store.showMobileRemote)
        .animation(panelMotion, value: store.botEditor != nil)
        .animation(panelMotion, value: store.attachmentPreview?.id)
        .background(Theme.canvas).foregroundStyle(Theme.text)
        .wholeWindowFileDrop(store: store)
        .onAppear { AppLaunchMetrics.mark(.workspaceMounted) }
        .environment(\.plaudeContentWidth, contentWidth)
        .environment(\.locale, Locale(identifier:store.interfaceLocale))
        .environment(\.plaudeWindowSize, window.size)
        .environment(\.plaudeSidebarWidth, sidebarWidth)
        .environment(\.plaudeSidebarChromeWidth, sidebarChromeWidth)
        .ignoresSafeArea(.container, edges: .top)
        .overlay {
            if store.accountSheet != nil { SidebarWebSurface(role: "accountDocument") }
        }
        .overlay {
            // Prewarm one original CDS portal. Menu identity changes inside React;
            // opening a menu must not create a web process and parse the UI again.
            SidebarWebSurface(role: "popup")
                .opacity(store.referenceMenu == nil || store.referenceMenu?.externalPresentation == true ? 0 : 1)
                .allowsHitTesting(store.referenceMenu != nil && store.referenceMenu?.externalPresentation != true)
                .accessibilityHidden(store.referenceMenu == nil || store.referenceMenu?.externalPresentation == true)
        }
        .appConfirmationHost()
        .sheet(isPresented: $store.showModelCLI) {
            ModelConfigurationView().environmentObject(store).environment(\.plaudeWindowSize, window.size)
        }
        .sheet(item: $store.cliRequest, onDismiss: { store.skillsRevision += 1 }) { request in
            PiCLIView(arguments: request.arguments, title: request.title).environmentObject(store)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in store.nativeMenuDepth = 1 }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in store.nativeMenuDepth = 0 }
        .onChange(of: store.showArtifacts) { _, show in if show { store.page = .artifacts; store.showArtifacts = false } }
        .onExitCommand {
            if store.confirmation != nil { store.cancelConfirmation() }
            else if !store.sessionDeletion.isEmpty { store.cancelSessionDeletion() }
            else if store.showMobileRemote { store.dismissMobileRemote() }
            else if store.scheduledTasks.isEditing && store.referenceMenu == nil { if store.scheduledTasks.workingID == nil { store.scheduledTasks.editor = nil } }
            else if store.botEditor != nil && store.referenceMenu == nil { if !store.botWorking { store.botEditor = nil } }
            else if store.botPrivateExchangeSelection != nil { store.closeBotPrivateExchange() }
            else if store.botConversationPreview != nil { store.dismissBotConversationPreview() }
            else if store.mode == .duet && store.dot.findOpen { store.dot.findOpen = false }
            else if store.mode == .duet && store.previewFile != nil { store.previewFile = nil }
            else if store.mode == .duet && store.dot.panelOpen { store.dot.panelOpen = false }
            else if store.mode == .bot && store.previewFile != nil { store.previewFile = nil }
            else if store.mode == .bot && store.botInspectorVisible { store.botInspectorVisible = false }
            else if store.homeSuggestion != nil { store.homeSuggestion = nil; store.draftPreview = nil }
            else if codePanelsVisible { store.dismissCodePanels() }
            else if store.showContextUsage { store.showContextUsage = false }
            else if store.showApprovalPicker { store.showApprovalPicker = false }
            else if store.showEffortPicker { store.showEffortPicker = false }
            else if store.showModelPicker { store.showModelPicker = false }
            else if store.showSearch { store.showSearch = false }
            else if store.sidebarPreview { store.dismissSidebarPreview() }
            else if store.attachmentPreview != nil { store.attachmentPreview = nil }
            else if store.showAccountMenu { store.showAccountMenu = false }
            else if store.showSettings { store.showSettings = false }
            else if store.isRunning { store.cancel() }
        }
        .environment(\.plaudeReduceMotion,reducedMotion)
        .environment(\.openURL, OpenURLAction { url in
            let local = url.isFileURL ? url : url.scheme == nil ? URL(fileURLWithPath: store.workspace).appendingPathComponent(url.path) : nil
            if let local, let file = LocalArtifact(url: local) { store.previewFile = file; return .handled }
            return .systemAction
        })
        }.ignoresSafeArea(.container, edges: .top)
    }
    private func header(contentWidth: CGFloat, sidebarChromeWidth: CGFloat, sidebarWidth: CGFloat) -> some View {
        let chat = store.mode == .chat && store.page == .conversation
        let width = chat && store.showChatActivity && contentWidth >= 780 ? contentWidth - 328 : contentWidth
        let call = chat ? store.conversationVoice : nil
        let leading: CGFloat = store.sidebarVisible ? 20 : 128
        let layout = CallHeaderLayout(width: width, leading: leading + 88)
        return ConversationCallHeader(call: call, layout: layout, locale: store.interfaceLocale) { showing in
            let inline = showing && !layout.stacked
            let height: CGFloat = inline ? 60 : 48
            let titleWidth = inline ? max(24, layout.titleEnd - leading) : max(80, width - leading - 100)
            ZStack(alignment: .topLeading) {
                WindowDragArea().frame(height: height)
                HStack(spacing: 0) {
                    if !store.sidebarVisible {
                        Color.clear.frame(width: 84, height: 1)
                        SidebarToggleButton()
                        Color.clear.frame(width: 12, height: 1)
                    } else {
                        Color.clear.frame(width: store.mode == .bot ? sidebarChromeWidth - sidebarWidth + 20 : 20, height: 1)
                    }
                    if store.page == .conversation && !store.workspaceSessions.isEmpty && (store.workspaceSessions.count > 1 || store.showsConversationHome) {
                        SessionTabsView().frame(maxWidth: inline ? max(24, titleWidth - 30) : .infinity)
                        Button { store.requestNewConversation() } label: { CDSIcon(symbol:"Add",size:16).frame(width:28,height:28) }.buttonStyle(SidebarButtonStyle()).help("新建对话").accessibilityLabel("新建对话")
                    } else if store.page == .conversation && !store.showsConversationHome && store.sessionID != nil {
                        let title = store.sessionTitle == "New chat" ? InterfaceLanguage.text("新对话", locale: store.interfaceLocale) : store.sessionTitle
                        Menu {
                            conversationActions
                        } label: {
                            HStack(spacing: 8) {
                                Text(title).font(Theme.sans(14)).lineLimit(1).truncationMode(.tail)
                                    .frame(width: min(max(10, titleWidth - 24), 330, ceil((title as NSString).size(withAttributes: [.font: Theme.nsSans(14)]).width)), alignment: .leading)
                                CDSIcon(symbol: "CaretDown", size: 12)
                            }.frame(height: 32).contentShape(Rectangle())
                        }.menuStyle(.button).buttonStyle(MotionButtonStyle()).menuIndicator(.hidden).fixedSize()
                            .foregroundStyle(Theme.text).accessibilityLabel("对话菜单：" + title)

                    }
                    Spacer()
                    HStack(spacing: 5) {
                        if store.mode == .chat && store.page == .conversation && !store.isStarting && store.isConnecting {
                            HStack(spacing: 6) {
                                Capsule().fill(Theme.clay).frame(width: 10, height: 2).accessibilityHidden(true)
                                Text(InterfaceLanguage.text("正在连接 Pi", locale: store.interfaceLocale))
                                    .font(Theme.sans(12)).foregroundStyle(Theme.secondary).lineLimit(1)
                            }
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("workspace.connecting")
                        }
                        if chat, !showing, !store.showsConversationHome, store.isWorkspaceVoiceTarget {
                            let owner = store.composerQuoteKey
                            let label = InterfaceLanguage.text("语音通话", locale: store.interfaceLocale)
                            Button {
                                guard store.mode == .chat, store.composerQuoteKey == owner else { return }
                                store.startConversationVoice()
                            } label: { CDSIcon(symbol: "Phone", size: 16).frame(width: 28, height: 28) }
                                .buttonStyle(SidebarButtonStyle()).disabled(!store.canStartConversationVoice)
                                .help(label).accessibilityLabel(label).accessibilityIdentifier("workspace.call.start")
                        }
                        if store.mode == .chat && store.page == .conversation && !store.transcript.items.isEmpty {
                            Button { store.showChatActivity.toggle() } label: {
                                CDSIcon(symbol: "SidebarRight", size: 16).frame(width: 28, height: 28)
                                    .background(store.showChatActivity ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(SidebarButtonStyle()).help("任务侧栏（⌥⌘I）").accessibilityLabel(store.showChatActivity ? "隐藏任务侧栏" : "显示任务侧栏")
                        }
                        if store.mode != .chat && store.page == .conversation && !store.transcript.items.isEmpty { Menu {
                            conversationActions
                        } label: { CDSIcon(symbol: "ellipsis").frame(width: 30, height: 30) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Conversation menu") }
                    }.padding(.trailing, 16)
                }.frame(height: height)
            }.frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
    @ViewBuilder private var conversationActions: some View {
        if let session = store.currentSession {
            Button { store.scheduleCurrentConversation() } label: { CDSLabel(title: "定时运行", symbol: "Clock", size: 16) }.disabled(store.busy)
            Button { store.draft = "Turn this task into a skill"; store.composerFocusRevision += 1 } label: { CDSLabel(title: "转为 Skill", symbol: "Scroll", size: 16) }.disabled(store.busy)
            Divider()
            Button { store.toggleSessionPin(session) } label: { CDSLabel(title: store.sessionRecords[session.id]?.pinned == true ? "取消置顶" : "置顶", symbol: "Pin", size: 16) }.keyboardShortcut("p", modifiers: []).disabled(store.busy)
            Button { store.renameSession(session) } label: { CDSLabel(title: "重命名", symbol: "Edit", size: 16) }.keyboardShortcut("r", modifiers: []).disabled(store.busy)
            Divider()
            Button { store.toggleSessionArchive(session) } label: { CDSLabel(title: store.sessionRecords[session.id]?.archived == true ? "取消归档" : "归档", symbol: "Archive", size: 16) }.keyboardShortcut("a", modifiers: []).disabled(store.busy)
            Button(role: .destructive) { store.deleteSession(session) } label: { CDSLabel(title: "删除", symbol: "Trash", size: 16) }.keyboardShortcut("d", modifiers: []).disabled(store.busy)
        }
    }
    private var sidebarMotion: Animation? { reducedMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.23) }
    private var isHome: Bool { store.showsConversationHome }
    private func chatConversation(contentWidth: CGFloat) -> some View {
        // Keep the transcript mounted behind the original full-pane preview.
        // Closing a file restores scroll, text selection and timeline disclosures
        // instead of reloading the web process and replaying every entrance.
        conversation(contentWidth: contentWidth)
            .opacity(store.previewFile == nil ? 1 : 0)
            .allowsHitTesting(store.previewFile == nil)
            .accessibilityHidden(store.previewFile != nil)
            .overlay {
                if let file = store.previewFile {
                    FilePreviewPanel(file: file).transition(.opacity)
                }
            }
            .animation(panelMotion, value: store.previewFile?.id)
    }
    private func conversation(contentWidth: CGFloat) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                ChatTranscriptSurface(bottomInset: isHome ? 0 : conversationDockHeight, dockTopInset: 12, sendMotionMode: .chat)
                    .frame(maxHeight: .infinity)
                    .opacity(isHome ? 0 : 1)
                    .allowsHitTesting(!isHome)
                    .accessibilityHidden(isHome)
                    .clipped()
                if isHome {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 0) {
                                Spacer(minLength: 25)
                                conversationComposer(contentWidth: contentWidth)
                                Spacer(minLength: 24)
                            }.frame(maxWidth: .infinity).frame(minHeight: geometry.size.height)
                        }.scrollIndicators(.hidden)
                            .onChange(of: store.homeSuggestion?.category) { _, value in
                                guard value != nil else { return }
                                withAnimation(systemReduceMotion || preferences.motion == "reduced" ? nil : .smooth(duration: 0.3)) {
                                    proxy.scrollTo("home.suggestions", anchor: .bottom)
                                }
                            }
                    }.transition(.identity)
                } else {
                    conversationComposer(contentWidth: contentWidth)
                        .frame(maxWidth: .infinity)
                        .background(ConversationDockBackdrop(topInset: 12))
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { conversationDockHeight = $0 }
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .identity))
                }
            }.frame(width: geometry.size.width, height: geometry.size.height)
                .animation(systemReduceMotion || preferences.motion == "reduced" ? nil : .timingCurve(0.25, 0.1, 0.35, 1, duration: 0.3), value: isHome)
        }
    }
    private func conversationComposer(contentWidth: CGFloat) -> some View {
                VStack(alignment: .leading, spacing: isHome ? 32 : 12) {
                    if isHome {
                        HStack(spacing: 12) {
                            ConversationMotionAnchor(motion: store.conversationSendMotion, mode: .chat, kind: .welcome)
                                .frame(width: 38, height: 38)
                                .launchDestination()
                                .accessibilityHidden(true)
                            HomeGreetingText(text: greeting, font: Theme.serif(contentWidth < 560 ? 28 : 35), tracking: -0.7)
                                .launchReveal(.greeting)
                        }.frame(maxWidth: .infinity).padding(.bottom, 16)
                            .transition(.opacity)
                    }
                    if let permission = store.permissions.first { PermissionCard(request: permission) }
                    if !isHome { PlanReviewCard() }
                    if !isHome, let error = store.error { errorBanner(error) }
                    if !isHome { QuestionDockView() }
                    ComposerView().background {
                        ConversationMotionAnchor(motion: store.conversationSendMotion, mode: .chat, kind: .composer)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }.launchReveal(.composer)
                    if isHome {
                        if store.mode == .code { codeContext }
                        else { HomeSuggestions().id("home.suggestions").launchReveal(.details) }
                        if let error = store.error { errorBanner(error) }
                    }
                }.frame(maxWidth: isHome ? 640 : 734)
                    .padding(.horizontal, contentWidth < 560 ? 20 : 32).padding(.top, isHome ? 0 : 12).padding(.bottom, isHome ? 0 : 13)
                    .zIndex(1)
    }
    private var greeting: String {
        store.homeGreeting
    }
    private func suggestion(_ title: String, icon: String, prompt: String) -> some View {
        Button { store.draft = prompt } label: {
            CDSLabel(title: title, symbol: icon, size: 18).font(Theme.sans(13)).padding(.horizontal, 10).padding(.vertical, 7)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border.opacity(0.8), lineWidth: 0.5))
        }.buttonStyle(MotionButtonStyle()).foregroundStyle(Theme.secondary)
    }
    private var codeContext: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                CDSIcon(symbol: "folder", size: 16).foregroundStyle(Theme.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.workspaceName).font(Theme.sans( 13, weight: .medium))
                    Text(store.workspace.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")).font(Theme.sans( 11)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("Change…") { store.chooseWorkspace() }.buttonStyle(MotionButtonStyle()).font(Theme.sans( 12)).foregroundStyle(Theme.secondary).disabled(store.busy)
            }.padding(14).background(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 0.7))
            HStack(spacing: 8) {
                suggestion("Understand this project", icon: "text.magnifyingglass", prompt: "Explore this workspace and explain its architecture. Read files first; do not make changes.")
                suggestion("Review changes", icon: "arrow.triangle.branch", prompt: "Review the current Git diff. Identify actionable bugs with file and line references. Do not edit files.")
            }
        }
    }
    private func errorBanner(_ text: String) -> some View {
        let modelResolutionFailed = text == RPCError.modelResolutionMessage
        let chooseAlternative = text == RPCError.providerBalanceMessage && store.isConnected && !store.busy
        return HStack(alignment: .top, spacing: 8) {
            CDSIcon(symbol: "exclamationmark.circle").foregroundStyle(Theme.clay)
            Text(InterfaceLanguage.text(text, locale: store.interfaceLocale)).font(Theme.sans( 12)).plaudeSelectableText().lineLimit(5)
            Spacer(minLength: 4)
            Button(InterfaceLanguage.text(chooseAlternative ? "切换模型" : modelResolutionFailed ? "配置模型…" : "设置", locale: store.interfaceLocale)) {
                if chooseAlternative {
                    store.showEffortPicker = false; store.showContextUsage = false; store.showModelPicker = true
                    Task { await store.prepareModelPicker() }
                } else if modelResolutionFailed { store.showModelCLI = true }
                else { store.openSettings() }
            }.buttonStyle(MotionButtonStyle()).foregroundStyle(Theme.clay)
            IconButton(icon: "xmark", label: "Dismiss error") { store.error = nil }
        }.padding(12).background(Theme.softClay.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct AccountSheetID: Identifiable {
    let id: String
}


/// Scope presentation feedback to one state owner instead of sounding both
/// the trigger and the overlay (including WebKit's validated rail requests).
private struct WorkspaceMenuAudio: ViewModifier {
    @ObservedObject var store: AppStore
    func body(content: Content) -> some View {
        content
            .onChange(of: store.referenceMenu?.id) { _, current in
                if current != nil { store.playInterfaceCue(.menuOpen) }
            }
            .onChange(of: store.botEditor != nil) { _, presented in
                store.playInterfaceCue(presented ? .panelOpen : .panelClose)
            }
            .onChange(of: store.error) { previous, current in
                if let current, !current.isEmpty, current != previous {
                    store.playInterfaceCue(.errorSoft)
                }
            }
            .onChange(of: store.previewFile?.url) { previous, current in
                if current != nil && current != previous {
                    store.playInterfaceCue(.artifactInsert)
                }
            }
    }
}

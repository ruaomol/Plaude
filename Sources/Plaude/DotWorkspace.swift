import PiriAssistant
import SwiftUI
import AppKit
import PiKit

struct DotProgress: View {
    @Environment(\.plaudeReduceMotion) private var reduced
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduced)) { tick in
            Circle().trim(from: 0, to: 0.72).stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .rotationEffect(.degrees(reduced ? 0 : tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
        }.frame(width: 13, height: 13).foregroundStyle(Theme.secondary)
    }
}

struct DotWorkspace<Banner: View>: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var editing: DotChannel?
    @ViewState private var previewTaskID: String?
    @ViewState private var showingMark = false
    @ViewBuilder var banner: (String) -> Banner
    static var paper: Color { Theme.adaptive(0xffffff, 0x191919) }
    private var welcome: Bool { store.conversationVoice == nil && store.showsConversationHome && !store.dot.findOpen && store.previewFile == nil }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }

    var body: some View {
        Group {
            if let history = store.dot.callHistory {
                DotCallHistoryView(history: history)
            } else {
                workspace
            }
        }
    }

    private var workspace: some View {
        GeometryReader { bounds in
            let width = bounds.size.width
            let inline = width >= 820
            let panelWidth = min(420, width)
            let open = store.dot.panelOpen
            let task = previewTaskID.flatMap { id in store.dotTasks.first { $0.id == id } }
            let reading = store.previewFile != nil || task != nil
            let conversationWidth = width - (open && inline ? panelWidth : 0)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    header(width: conversationWidth)
                    conversation
                }
                .overlayPreferenceValue(DuetMarkTargets.self) { slots in
                    GeometryReader { geometry in
                        if store.conversationVoice == nil, let slot = (welcome ? slots.welcome : nil) ?? slots.header {
                            let rect = geometry[slot]
                            DuetMark(target: rect, activity: .current(store, welcome: welcome),
                                     locale: store.interfaceLocale, session: store.sessionID,
                                     completion: store.lastStopReason == "end_turn" ? store.lastCompletedAt : nil,
                                     paused: showingMark || reading || store.showSearch || store.dot.findOpen ||
                                         (open && !inline) || (welcome && (!store.draft.isEmpty || store.isDictating)))
                        }
                    }.allowsHitTesting(false)
                }
                .overlayPreferenceValue(DuetMarkTargets.self) { slots in
                    GeometryReader { geometry in
                        if showingMark && !reading && store.conversationVoice == nil, let anchor = slots.header {
                            headerCallPopup(anchor: geometry[anchor], width: geometry.size.width)
                                .transition(headerPopupTransition)
                        }
                    }
                    .animation(reduced ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.22), value: showingMark)
                }
                .environment(\.plaudeContentWidth, conversationWidth)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Color.clear.frame(width: inline && open ? panelWidth : 0)
            }.overlay(alignment: .trailing) {
                if open && !inline {
                    Color.black.opacity(0.08).contentShape(Rectangle()).onTapGesture { store.dot.panelOpen = false }
                }
                RetainedSidePanel(presented: open, width: panelWidth) {
                    DotPanel(tasks: store.scheduledTasks, compact: !inline, preview: { previewTaskID = $0 })
                        .background(Self.paper).overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 0.5) }
                }
            }
            .allowsHitTesting(!reading).accessibilityHidden(reading)
            .overlay {
                let file = store.previewFile
                let identity = file.map { store.artifactPreviewIdentity(for: $0) }
                DuetDocumentLayer(size: bounds.size, visible: reading, dismiss: {
                    if let identity { store.closeArtifactPreview(identity) }
                    else if previewTaskID == task?.id { previewTaskID = nil }
                }) {
                    if let file {
                        FilePreviewPanel(file: file)
                    } else if let task {
                        DuetTaskDocument(task: task) {
                            if previewTaskID == task.id { previewTaskID = nil }
                        }
                    }
                }
            }
            .onChange(of: store.previewFile?.id) { _, file in
                if file != nil { previewTaskID = nil; showingMark = false }
            }
            .onChange(of: store.dot.panel) { _, _ in previewTaskID = nil }
            .onChange(of: previewTaskID) { _, task in if task != nil { showingMark = false } }
            .onChange(of: store.profile) { _, _ in previewTaskID = nil; showingMark = false }
            .onChange(of: store.showSearch) { _, visible in if visible { showingMark = false } }
            .onChange(of: store.canStartConversationVoice) { _, available in if !available { showingMark = false } }
            .onChange(of: open) { _, visible in
                showingMark = false
                if !visible { previewTaskID = nil }
            }
            .onAppear { if !inline { store.dot.panelOpen = false } }
            .onChange(of: store.dot.findOpen) { _, visible in
                if visible { showingMark = false }
                if visible && !inline { store.dot.panelOpen = false }
            }
            .animation(reduced ? nil : AppMotion.layout, value: open)
            .animation(reduced ? nil : AppMotion.layout, value: inline)
        }.background(Self.paper)
        .onChange(of: store.sessionID) { _, _ in previewTaskID = nil; showingMark = false }
        .onChange(of: store.dot.requestedTaskID, initial: true) { _, requested in
            guard let requested else { return }
            store.dot.requestedTaskID = nil
            if store.dotTasks.contains(where: { $0.id == requested && $0.channel.id == store.dotChannel.id }) {
                previewTaskID = requested
            }
        }

        .sheet(item: $editing) { channel in
            DotChannelEditor(channel: channel, owner: store.profile).environmentObject(store)
        }
    }

    private func header(width: CGFloat) -> some View {
        let leading: CGFloat = store.sidebarVisible ? 24 : 114
        let layout = CallHeaderLayout(width: width, leading: leading + 84)
        let call = store.conversationVoice
        let center = layout.stacked ? min(width - 84, max(width / 2, leading + 90)) : layout.center
        return ConversationCallHeader(call: call, layout: layout, locale: store.interfaceLocale) { showing in
            let limit = showing ? layout.titleEnd : center - DuetMark.diameter / 2 - 10
            channelBar(limit: max(36, limit - leading - 32))
                .overlay(alignment: .leading) {
                    if !welcome, !showing {
                        markButton.offset(x: center - DuetMark.diameter / 2)
                    }
                }
        }
    }

    private var markButton: some View {
        Button { showingMark.toggle(); store.playInterfaceCue(showingMark ? .panelOpen : .panelClose) } label: {
            Color.clear.frame(width: DuetMark.diameter, height: DuetMark.diameter).contentShape(Circle())
        }.buttonStyle(.plain)
            .anchorPreference(key: DuetMarkTargets.self, value: .bounds) { .init(header: $0) }
            .accessibilityLabel("Duet").accessibilityIdentifier("duet.mark")
            .accessibilityAddTraits(showingMark ? .isSelected : [])
            .disabled(!store.canStartConversationVoice)
    }

    private var headerPopupTransition: AnyTransition {
        if reduced { return .identity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(y: -5)),
                           removal: .opacity.animation(.easeOut(duration: 0.12)))
    }

    private func headerCallPopup(anchor: CGRect, width: CGFloat) -> some View {
        let panelWidth = max(0, min(216, width - 24))
        let x = min(max(panelWidth / 2 + 12, anchor.midX), width - panelWidth / 2 - 12)
        return ZStack(alignment: .topLeading) {
            Color.clear.contentShape(Rectangle())
                .onTapGesture { showingMark = false }
                .accessibilityHidden(true)
            DuetHeaderCallPopup(width: panelWidth) { showingMark = false }
                .position(x: x, y: anchor.maxY + 7 + 28)
        }.ignoresSafeArea(.container, edges: .bottom)
            // State retires synchronously; a fading snapshot never owns the pointer.
            .allowsHitTesting(showingMark)
            .accessibilityHidden(!showingMark)
    }

    private func channelBar(limit: CGFloat) -> some View {
        let channel = store.dotChannel
        return HStack(spacing: 8) {
            if !store.sidebarVisible { Color.clear.frame(width: 76); SidebarToggleButton() }
            DotGlyph(channel: channel)
            Menu {
                if store.sessionID != nil {
                    Button(channel.title(store.interfaceLocale)) { store.openDotChannel(channel, userInitiated: true) }
                }
                Button(ui("新建会话")) { store.newDotConversation() }
                Button(ui("通话记录")) { _ = store.showDotCallHistory() }
                Button("Cuet · " + ui("唤起语音助手")) { store.summonAssistant() }.disabled(!store.canSummonAssistant)
                Button("Cuet · " + ui("助手设置")) { store.assistant?.showSettings() }
                Button(ui(store.sessionID == nil ? "在频道中查找" : "在会话中查找")) { store.dot.findOpen.toggle(); store.playInterfaceCue(store.dot.findOpen ? .panelOpen : .panelClose) }
                if channel.id != DotChannel.main.id {
                    Button(ui("编辑频道")) { editing = channel }
                }
                Button(ui("新建频道")) { editing = .init(name: "", glyph: "briefcase", color: .blue) }
                Menu(ui("选择形象")) {
                    ForEach(DotState.shapes, id: \.self) { name in
                        Button { store.selectDotMascot(name) } label: {
                            Label { Text(name) } icon: { DotArtwork.image("mascotShape" + name).renderingMode(.template) }
                        }
                    }
                }
                Button(ui("导出对话")) { store.exportConversation() }.disabled(store.transcript.items.isEmpty)
            } label: {
                Text(store.dotTitle).font(Theme.sans(16, weight: .semibold)).lineLimit(1)
            }.menuStyle(.borderlessButton).fixedSize().frame(maxWidth: min(220, limit), alignment: .leading).clipped()
            Spacer(minLength: 4)
            IconButton(icon: "Checklist", label: "Toggle Task Sidebar") { store.dot.panelOpen.toggle() }
                .accessibilityIdentifier("dot.panel.toggle")
        }.padding(.leading, store.sidebarVisible ? 24 : 0).padding(.trailing, 14).frame(height: 60)
            .background(WindowDragArea())
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            ZStack {
                ChatTranscriptSurface(sendMotionMode: .duet)
                if welcome {
                    Color.clear.frame(maxWidth: 510).frame(height: 120)
                        .anchorPreference(key: DuetMarkTargets.self, value: .bounds) { .init(welcome: $0) }
                        .padding(.horizontal, 20).padding(.bottom, 40)
                        .allowsHitTesting(false)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let cuet = store.assistant, store.sessionID == nil, store.dotThread?.task == nil, cuet.hasHandoffs(store.dotChannel.id) {
                cuet.handoffShelf(store.dotChannel.id)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }
            DuetActionCard()
            VStack(spacing: 8) {
                if let permission = store.permissions.first { PermissionCard(request: permission) }
                PlanReviewCard()
                if let error = store.error { banner(error) }
                QuestionDockView()
                DotComposer(task: false)
                    .background(ConversationMotionAnchor(motion: store.conversationSendMotion, mode: .duet, kind: .composer))
            }.frame(maxWidth: 808).padding(.horizontal, 16).padding(.bottom, 16)
        }
    }
}


private struct DuetHeaderCallPopup: View {
    @EnvironmentObject private var store: AppStore
    let width: CGFloat
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Duet").font(Theme.sans(14, weight: .semibold)).foregroundStyle(Theme.text)
                Text(InterfaceLanguage.text("语音通话", locale: store.interfaceLocale))
                    .font(Theme.sans(11)).foregroundStyle(CallPaper.quiet)
            }.lineLimit(1).accessibilityHidden(true)
            Spacer(minLength: 2)
            DuetTalkButton(dismiss: dismiss)
        }
        .padding(.horizontal, 13)
        .frame(width: width, height: 56)
        .callPaper(radius: 17)
        .contentShape(RoundedRectangle(cornerRadius: 17, style: .circular))
        .background(DuetPopupEscape(dismiss: dismiss).accessibilityHidden(true))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("duet.mark.call-popup")
    }
}

/// Escape closes the anchored sheet without taking editor focus. Ignore
/// every event outside the one owning window or after popup teardown.
private struct DuetPopupEscape: NSViewRepresentable {
    let dismiss: () -> Void
    final class MonitorView: NSView {
        var dismiss: (() -> Void)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.keyCode == 53, let window = self.window,
                      event.window === window, let dismiss = self.dismiss else { return event }
                dismiss()
                return nil
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
    }
    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.dismiss = dismiss }
    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.dismiss = nil; view.stop() }
}

struct DotComposer: View {
    let task: Bool
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeContentWidth) private var contentWidth
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @StateObject private var voice = VoiceInput()
    @ViewState private var height: CGFloat
    @ViewState private var focused = false
    @ViewState private var hovered = false
    @ViewState private var dictationPrefix = ""
    @ViewState private var dictationIdentity: String?

    init(task: Bool) {
        self.task = task
        _height = ViewState(initialValue: 30)
    }
    private var text: Binding<String> { task ? $store.duetTaskDraft.text : $store.draft }
    private var identity: String { store.profile + "\n" + (task ? "task\n" + store.dotChannel.id : store.composerQuoteKey) }
    private var stop: Bool { !task && store.isRunning && !store.canInterject && !store.canReplyToQuestion }
    private var minimumEditorHeight: CGFloat { 30 }
    private var ready: Bool {
        if stop { return !store.isCancelling }
        if !task { return store.canSend }
        return !store.dot.admitting && store.canCreateConversation && store.isConnected && !store.isStarting &&
            (!text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.duetTaskDraft.files.isEmpty)
    }
    private var dictationDisabled: Bool {
        voice.phase == .finishing || (store.isDictating && !voice.active) || store.companionInCall ||
            store.botVoice?.active == true || store.conversationVoice != nil || store.hasActiveMobileCall
    }

    var body: some View {
        let key = identity
        let placeholder = task ? "添加任务，Duet 会立即开始处理" : "给 Duet 发消息"
        Group {
            if task {
                taskComposer(key: key, placeholder: placeholder)
            } else {
                conversationComposer(key: key, placeholder: placeholder)
            }
        }
        .onChange(of: voice.phase) { _, phase in store.isDictating = phase != .idle }
        .onChange(of: identity) { _, _ in cancelVoice() }
        .onChange(of: store.dot.panelOpen) { _, open in if !open && task { cancelVoice() } }
        .onDisappear { cancelVoice() }
    }

    private func conversationComposer(key: String, placeholder: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
        let lift = focused || hovered
        return VStack(alignment: .leading, spacing: 0) {
            ComposerQuotes()
            ComposerAttachmentStrip(files: store.attachments, draft: store.draft,
                previews: store.videoLinkPreviews, allowsVideoActions: !store.isLoading && !voice.active,
                removeFile: { file in store.attachments.removeAll { $0.id == file.id } },
                removeVideo: { if key == identity { store.removeComposerVideoLink($0) } })
            HStack(alignment: .bottom, spacing: 3) {
                attachButton(key: key)
                editor(key: key, placeholder: placeholder)
                    .frame(height: max(minimumEditorHeight, height))
                    .padding(.horizontal, 3)
                if voice.active {
                    HStack(spacing: 6) {
                        DuetDictationBars(level: voice.level).frame(width: 28, height: 18)
                        Text(InterfaceLanguage.text(voice.status, locale: store.interfaceLocale))
                            .font(Theme.sans(12)).foregroundStyle(Theme.quiet).lineLimit(1)
                        Button { cancelVoice(restore: true) } label: {
                            CDSIcon(symbol: "X", size: 13).frame(width: 26, height: 26)
                        }
                        .buttonStyle(CallPaperButton())
                        .accessibilityLabel(InterfaceLanguage.text("取消听写", locale: store.interfaceLocale))
                    }
                    .frame(height: 30)
                    .padding(.trailing, 2)
                } else {
                    HStack(spacing: 2) {
                        modelPickerButton
                        if store.duetInteractiveApprovalPicker {
                            ApprovalPickerButton()
                                .frame(height: 30)
                        }
                    }
                    .padding(.trailing, 2)
                }
                HStack(spacing: 2) {
                    if store.dotThread?.task == nil {
                        Button { store.summonAssistant() } label: {
                            AssistantMark(size: 19).frame(width: 30, height: 30)
                        }
                        .buttonStyle(CallPaperButton())
                        .help("Cuet").accessibilityLabel("Cuet").accessibilityIdentifier("duet.cuet.summon")
                        .disabled(!store.canSummonAssistant || voice.active)
                    }
                    dictationButton(key: key)
                    if !ready && !stop && !voice.active && store.conversationVoice == nil {
                        DuetTalkButton(compact: true).padding(.leading, 2)
                    } else {
                        sendButton(key).padding(.leading, 2)
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            voiceErrorRow
        }
        .background {
            shape.fill(CallPaper.card)
                .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.03), radius: 1.5, y: 1)
                .shadow(color: .black.opacity(scheme == .dark ? 0.24 : lift ? 0.065 : 0.035), radius: lift ? 11 : 7, y: 2.5)
                .overlay(
                    shape.strokeBorder(
                        focused ? Theme.quiet.opacity(0.38) : CallPaper.outline.opacity(hovered ? 1.05 : 0.78),
                        lineWidth: 0.75
                    )
                )
                .animation(reduced ? nil : AppMotion.state, value: focused)
                .animation(reduced ? nil : AppMotion.state, value: hovered)
                .allowsHitTesting(false)
        }
        .onHover { hovered = $0 }
    }

    private func taskComposer(key: String, placeholder: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            ComposerAttachmentStrip(files: store.duetTaskDraft.files, draft: "",
                previews: store.videoLinkPreviews, allowsVideoActions: false,
                removeFile: { file in store.duetTaskDraft.files.removeAll { $0.id == file.id } },
                removeVideo: { _ in })
            HStack(spacing: 4) {
                attachButton(key: key)
                editor(key: key, placeholder: placeholder)
                    .frame(height: max(minimumEditorHeight, height))
                dictationButton(key: key)
                sendButton(key)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            voiceErrorRow
        }
        .background {
            shape.fill(CallPaper.raised)
                .overlay(
                    shape.strokeBorder(
                        focused ? Theme.quiet.opacity(0.45) : CallPaper.outline.opacity(hovered ? 1.05 : 0.72),
                        lineWidth: 0.8
                    )
                )
                .animation(reduced ? nil : AppMotion.state, value: focused)
                .animation(reduced ? nil : AppMotion.state, value: hovered)
                .allowsHitTesting(false)
        }
        .onHover { hovered = $0 }
    }

    private func editor(key: String, placeholder: String) -> some View {
        NativeComposer(text: text, height: $height, enabled: !store.isLoading && !voice.active,
            placeholder: InterfaceLanguage.text(placeholder, locale: store.interfaceLocale),
            fontSize: task ? 13 : 14.5, minimumHeight: minimumEditorHeight, verticalInset: task ? 6 : 6,
            focusRevision: task ? 0 : store.composerFocusRevision,
            shouldFocus: {
                !task && key == identity && store.mode == .duet && store.page == .conversation &&
                !store.hasBlockingDialog && !store.showSearch && !store.dot.findOpen && store.previewFile == nil
            }, editIdentity: key, onPasteAttachments: paste, onFocusChange: { focused = $0 },
            onTextEdit: { before, after, range in
                guard key == identity else { return }
                if task { store.duetTaskDraft.text = after; return }
                store.applyComposerEdit(before: before, after: after, range: range)
            }, accessibilityID: task ? "dot.task.editor" : "dot.editor",
            onSubmit: { if !stop { submit(key) } })
    }

    private func attachButton(key: String) -> some View {
        let side: CGFloat = task ? 28 : 30
        return Button {
            if task {
                let picker = NSOpenPanel()
                picker.allowsMultipleSelection = true
                if picker.runModal() == .OK && key == identity { add(picker.urls) }
            } else { store.attachFiles() }
        } label: {
            CDSIcon(symbol: "Add", size: task ? 16 : 17).foregroundStyle(Theme.secondary).frame(width: side, height: side)
        }
        .buttonStyle(CallPaperButton())
        .accessibilityLabel(InterfaceLanguage.text("添加文件或照片…", locale: store.interfaceLocale))
        .help(InterfaceLanguage.text("添加文件或照片…", locale: store.interfaceLocale))
        .disabled(store.isLoading || voice.active)
    }

    private var modelPickerButton: some View {
        let showTitle = contentWidth >= 520
        let maxTitleWidth: CGFloat = contentWidth < 640 ? 68 : 96
        let measured = ceil((store.modelName as NSString).size(withAttributes: [.font: Theme.nsSans(12)]).width)
        return Button {
            store.showApprovalPicker = false
            store.showEffortPicker = false
            store.showContextUsage = false
            store.showModelPicker.toggle()
            if store.showModelPicker { Task { await store.prepareModelPicker() } }
        } label: {
            HStack(spacing: 3) {
                if showTitle {
                    Text(store.modelName)
                        .font(Theme.sans(12))
                        .foregroundStyle(store.showModelPicker ? Theme.text : Theme.quiet)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(width: min(maxTitleWidth, measured))
                }
                CDSIcon(symbol: "CaretDown", size: 9)
                    .foregroundStyle(Theme.quiet.opacity(0.85))
            }
            .padding(.horizontal, showTitle ? 7 : 5)
            .frame(height: 30)
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(CallPaperButton(selected: store.showModelPicker))
        .help(store.modelName)
        .accessibilityLabel("\(InterfaceLanguage.text("选择模型", locale: store.interfaceLocale))：\(store.modelName)")
        .anchorPreference(key: ModelPickerAnchorKey.self, value: .bounds) { $0 }
        .disabled(store.busy || voice.active)
    }

    private func dictationButton(key: String) -> some View {
        let side: CGFloat = task ? 28 : 30
        let label = InterfaceLanguage.text(voice.active ? "完成听写" : "语音输入", locale: store.interfaceLocale)
        return Button {
            if voice.active { Task { await voice.finish() } }
            else {
                let prefix = text.wrappedValue
                dictationPrefix = prefix
                dictationIdentity = key
                voice.start { value in
                    guard key == identity, store.mode == .duet, store.page == .conversation else { return }
                    text.wrappedValue = prefix + (prefix.isEmpty || prefix.last?.isWhitespace == true ? "" : " ") + value
                }
            }
        } label: {
            CDSIcon(symbol: voice.active ? "StopCircle" : "Microphone", size: task ? 16 : 16.5)
                .foregroundStyle(voice.active ? Theme.clay : Theme.secondary)
                .frame(width: side, height: side)
        }
        .buttonStyle(CallPaperButton(selected: voice.active))
        .accessibilityLabel(label)
        .help(label)
        .disabled(dictationDisabled)
    }

    @ViewBuilder private var voiceErrorRow: some View {
        if let error = voice.error {
            HStack(spacing: 8) {
                Text(InterfaceLanguage.text(error, locale: store.interfaceLocale))
                    .font(Theme.sans(12)).foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                IconButton(icon: "X", label: "关闭听写错误") { voice.error = nil }
            }
            .padding(.horizontal, task ? 8 : 14)
            .padding(.bottom, 6)
        }
    }

    private func sendButton(_ key: String) -> some View {
        let side: CGFloat = task ? 28 : 30
        return Button { submit(key) } label: {
            CDSIcon(symbol: stop ? "Stop" : "ArrowUp", size: stop ? 13 : 15)
                .frame(width: side, height: side)
        }
        .buttonStyle(CallPaperButton(selected: stop, primary: !stop))
        .accessibilityLabel(InterfaceLanguage.text(stop ? "停止" : "发送", locale: store.interfaceLocale))
        .help(InterfaceLanguage.text(stop ? "停止回复（Esc）" : "发送（Return）· 换行（Shift-Return）", locale: store.interfaceLocale))
        .disabled(!ready || voice.phase == .finishing)
    }

    private func cancelVoice(restore: Bool = false) {
        if voice.active {
            voice.cancel()
            if restore, dictationIdentity == identity { text.wrappedValue = dictationPrefix }
            dictationIdentity = nil
            dictationPrefix = ""
            store.isDictating = false
        }
    }
    private func submit(_ key: String) {
        guard ready, key == identity else { return }
        if stop { store.cancel(); return }
        let profile = store.profile, channel = store.dotChannel.id
        Task {
            if voice.active { await voice.finish() }
            guard store.mode == .duet, store.page == .conversation, identity == key, !store.hasBlockingDialog else { return }
            if task { await store.startDotTask(owner: profile, channelID: channel) }
            else { await store.send() }
        }
    }
    private func paste(_ board: NSPasteboard) -> Bool {
        if !task { return store.pasteAttachments(from: board) }
        do {
            let directory = PiRuntime.root.appendingPathComponent("Attachments/Pasted", isDirectory: true)
            guard let urls = try ComposerClipboard.files(from: board, directory: directory) else { return false }
            add(urls)
        } catch { store.error = error.localizedDescription }
        return true
    }
    private func add(_ urls: [URL]) {
        for url in urls where !store.duetTaskDraft.files.contains(where: { $0.url == url }) {
            do { store.duetTaskDraft.files.append(try Attachment.read(url)) }
            catch { store.error = error.localizedDescription }
        }
    }
}

private struct DuetDictationBars: View {
    let level: Float
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<7, id: \.self) { index in
                let gain = CGFloat(min(1, level * 12))
                let peak = 16 - CGFloat(abs(index - 3)) * 2.5
                Capsule().fill(Theme.clay).frame(width: 2, height: 3 + gain * peak)
            }
        }.accessibilityHidden(true)
    }
}

/// The deck's .win.sheet rises from below the phone; the desktop .win lifts
/// 28pt into a centered reading surface. Keep the live document in one host:
/// width changes while reading must not reset its tab, scroll or web process.
private struct DuetDocumentLayer<Content: View>: View {
    let size: CGSize
    let visible: Bool
    let dismiss: () -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let sheet = size.width < 660
        let inset = min(68, max(20, size.height * 0.085))
        let width = sheet ? size.width : min(820, size.width - 72)
        let height = sheet ? max(0, size.height - inset) : max(0, min(860, size.height - 2 * inset))
        let radius = sheet ? min(40, size.width * 0.078) : 24
        let shape = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: sheet ? 0 : radius,
                                           bottomTrailingRadius: sheet ? 0 : radius, topTrailingRadius: radius)
        let travel = sheet ? Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.65)
                           : Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.8)
        let enter = AnyTransition.offset(y: sheet ? height * 1.04 : 28).animation(travel)
        let fade = AnyTransition.opacity.animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.5))
        let leave = AnyTransition.offset(y: sheet ? height * 1.04 : 14)
            .combined(with: sheet ? .identity : .opacity).animation(.easeInOut(duration: sheet ? 0.32 : 0.2))
        ZStack(alignment: sheet ? .bottom : .center) {
            if visible {
                Button(action: dismiss) {
                    Color(hex: 0x141413).opacity(scheme == .dark ? 0.45 : 0.22).contentShape(Rectangle())
                }.buttonStyle(.plain).focusable(false)
                    .accessibilityLabel(InterfaceLanguage.text("关闭"))
                    .accessibilityIdentifier("duet.document.backdrop")
                    .transition(reduced ? .identity : .opacity.animation(.easeOut(duration: 0.3)))
                content()
                    .frame(width: width, height: height)
                    .background(Theme.adaptive(0xfaf9f7, 0x262624))
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Theme.border.opacity(0.65), lineWidth: 0.75).allowsHitTesting(false))
                    .shadow(color: .black.opacity(0.15), radius: 24, y: sheet ? -9 : 12)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("duet.document")
                    .transition(reduced ? .identity : .asymmetric(insertion: sheet ? enter : enter.combined(with: fade), removal: leave))
                    .zIndex(1)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .allowsHitTesting(visible).accessibilityHidden(!visible)
        .animation(reduced ? nil : travel, value: visible)
    }
}

struct DuetDocumentHeader<Trailing: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        HStack(spacing: 12) {
            Button(action: close) {
                CDSIcon(symbol: "X", size: 18).frame(width: 38, height: 38)
            }.buttonStyle(CallPaperButton()).callPaper(radius: 19, fill: CallPaper.card)
                .accessibilityIdentifier("duet.document.close")
                .accessibilityLabel(InterfaceLanguage.text("关闭"))
                .keyboardShortcut(.cancelAction)
            Text(verbatim: title).font(Theme.sans(17, weight: .semibold)).lineLimit(1)
                .truncationMode(.middle).frame(maxWidth: .infinity)
            trailing().frame(width: 38, height: 38).callPaper(radius: 19, fill: CallPaper.card)
        }.padding(.horizontal, 16).frame(height: 62)
            .background(Theme.adaptive(0xfaf9f7, 0x262624))
    }
}

/// Only project the authorized task's own live answer, never a hidden tool
/// payload. Approvals and restored/suspended sessions stay in their owner.
private struct DuetTaskDocument: View {
    @EnvironmentObject private var store: AppStore
    let task: DotTaskRow
    let close: () -> Void
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private func open() {
        close()
        if let item = task.cuet {
            if item.active { store.assistant?.manageTask(item.id) }
            else { store.openDotChannel(task.channel) }
        } else { Task { await store.openDotTask(task.id) } }
    }
    var body: some View {
        let snapshot = store.codeConversationSnapshot(task.id)
        let text = task.cuet.map { $0.request + ($0.result.isEmpty ? "" : "\n\n" + $0.result) } ?? snapshot.transcript.items.last(where: { $0.kind == .assistant && !$0.text.isEmpty })?.text ?? ""
        VStack(spacing: 0) {
            DuetDocumentHeader(title: task.title, close: close) {
                if task.cuet == nil { Button(action: open) { CDSIcon(symbol: "ArrowOutSquare", size: 18).frame(width: 38, height: 38) }
                    .buttonStyle(CallPaperButton()).accessibilityLabel(ui("打开任务"))
                    .disabled(!store.canCreateConversation) }
            }
            HStack(spacing: 8) {
                DotGlyph(channel: task.channel, size: 14)
                Text("#" + task.channel.title(store.interfaceLocale)).lineLimit(1)
                Spacer()
                if task.phase == .working { DotProgress() }
                Text(ui(task.phase.title)).fontWeight(.medium)
            }.font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 22).padding(.bottom, 14)
            Divider()
            ScrollView {
                if text.isEmpty {
                    Text(ui(task.phase == .working ? "工作中" : "打开任务查看详情"))
                        .font(Theme.sans(14)).foregroundStyle(Theme.secondary).padding(.top, 40)
                } else {
                    MarkdownView(text: text, streaming: task.phase == .working, document: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(24)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Button(action: open) {
                Text(ui(task.cuet != nil ? (task.phase == .working ? "停止任务" : "全部消息") : task.phase == .needsInput ? "处理确认" : "打开任务"))
                    .padding(.horizontal, 18).frame(height: 36)
            }.buttonStyle(CallPaperButton(primary: true)).disabled(!store.canCreateConversation)
                .padding(.vertical, 14)
        }
    }
}

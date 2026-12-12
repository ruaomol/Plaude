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
    @ViewState private var hoveringMark = false
    @ViewBuilder var banner: (String) -> Banner
    static var paper: Color { Theme.adaptive(0xffffff, 0x191919) }
    private var welcome: Bool { store.duetVoice == nil && store.showsConversationHome && !store.dot.findOpen && store.previewFile == nil }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }

    var body: some View {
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
                        if store.duetVoice == nil, let slot = (welcome ? slots.welcome : nil) ?? slots.header {
                            let rect = geometry[slot]
                            let expand = hoveringMark && !welcome && !reduced
                            DuetMark(target: expand ? rect.insetBy(dx: -4, dy: -4) : rect, activity: .current(store, welcome: welcome),
                                     locale: store.interfaceLocale, session: store.sessionID,
                                     completion: store.lastStopReason == "end_turn" ? store.lastCompletedAt : nil,
                                     paused: showingMark || reading || store.showSearch || store.dot.findOpen ||
                                         (open && !inline) || (welcome && (!store.draft.isEmpty || store.isDictating)))
                                .animation(reduced ? nil : AppMotion.hover, value: expand)
                        }
                    }.allowsHitTesting(false)
                }
                .overlayPreferenceValue(DuetMarkTargets.self) { slots in
                    GeometryReader { geometry in
                        if showingMark && !reading && store.duetVoice == nil, let anchor = slots.header {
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
            .onChange(of: store.canStartDuetVoice) { _, available in if !available { showingMark = false } }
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
        .onChange(of: store.sessionID) { _, _ in previewTaskID = nil; showingMark = false; hoveringMark = false }
        .onDisappear { store.duetVoice?.end() }
        .sheet(item: $editing) { channel in
            DotChannelEditor(channel: channel, owner: store.profile).environmentObject(store)
        }
    }

    private func header(width: CGFloat) -> some View {
        let leading: CGFloat = store.sidebarVisible ? 24 : 114
        let center = min(width - 75, max(width / 2, leading + 146))
        let stacked = width / 2 < leading + 288
        let limit = store.duetVoice != nil && !stacked ? center - 193 : center - 64
        return ZStack(alignment: .top) {
            channelBar(limit: max(42, limit - leading))
                .overlay(alignment: .leading) {
                    if !welcome, store.duetVoice == nil {
                        markButton.offset(x: center - 23)
                    }
                }
            if let call = store.duetVoice {
                DuetCallDock(call: call, locale: store.interfaceLocale)
                    .frame(minHeight: 52).padding(.top, stacked ? 48 : 7)
                    .padding(.bottom, 4)
                    .transition(reduced ? .identity : .opacity.combined(with: .scale(scale: 0.88, anchor: .top)))
            }
        }
        .animation(reduced ? nil : AppMotion.layout, value: store.duetVoice != nil)
    }

    private var markButton: some View {
        Button { showingMark.toggle() } label: {
            Color.clear.frame(width: 46, height: 46).contentShape(Circle())
        }.buttonStyle(.plain)
            .anchorPreference(key: DuetMarkTargets.self, value: .bounds) { .init(header: $0) }
            .accessibilityLabel("Duet").accessibilityIdentifier("duet.mark")
            .onHover { hoveringMark = $0 }
            .accessibilityAddTraits(showingMark ? .isSelected : [])
            .disabled(!store.canStartDuetVoice)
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
                if store.dotThread?.task != nil {
                    Button(channel.title(store.interfaceLocale)) { store.openDotChannel(channel) }
                }
                Button(ui("在频道中查找")) { store.dot.findOpen.toggle() }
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
        }.padding(.leading, store.sidebarVisible ? 24 : 0).padding(.trailing, 14).frame(height: 52)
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
            DuetActionCard()
            VStack(spacing: 6) {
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
    @StateObject private var voice = VoiceInput()
    @ViewState private var height: CGFloat = 31
    @ViewState private var focused = false
    private var text: Binding<String> { task ? $store.duetTaskDraft.text : $store.draft }
    private var identity: String { store.profile + "\n" + (task ? "task\n" + store.dotChannel.id : store.composerQuoteKey) }
    private var stop: Bool { !task && store.isRunning && !store.canInterject && !store.canReplyToQuestion }
    private var ready: Bool {
        if stop { return !store.isCancelling }
        if !task { return store.canSend }
        return !store.dot.admitting && store.canCreateConversation && store.isConnected && !store.isStarting &&
            (!text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.duetTaskDraft.files.isEmpty)
    }

    var body: some View {
        let key = identity
        let placeholder = task ? "添加任务，Duet 会立即开始处理" : "给 Duet 发消息"
        VStack(spacing: 0) {
            if !task { ComposerQuotes() }
            ComposerAttachmentStrip(files: task ? store.duetTaskDraft.files : store.attachments, draft: task ? "" : store.draft,
                previews: store.videoLinkPreviews, allowsVideoActions: !task && !store.isLoading && !voice.active,
                removeFile: { file in
                    if task { store.duetTaskDraft.files.removeAll { $0.id == file.id } }
                    else { store.attachments.removeAll { $0.id == file.id } }
                }, removeVideo: { if !task && key == identity { store.removeComposerVideoLink($0) } })
            HStack(spacing: 0) {
                IconButton(icon: "Add", label: "添加文件或照片…") {
                    if task {
                        let picker = NSOpenPanel()
                        picker.allowsMultipleSelection = true
                        if picker.runModal() == .OK && key == identity { add(picker.urls) }
                    } else { store.attachFiles() }
                }.padding(.leading, task ? -7 : 4)
                NativeComposer(text: text, height: $height, enabled: !store.isLoading && !voice.active,
                    placeholder: InterfaceLanguage.text(placeholder, locale: store.interfaceLocale),
                    fontSize: task ? 13 : 15, minimumHeight: 31, verticalInset: 6,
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
                    .frame(height: height).padding(.horizontal, 4)
                if !task {
                    Button {
                        store.showEffortPicker = false
                        store.showContextUsage = false
                        store.showModelPicker.toggle()
                        if store.showModelPicker { Task { await store.prepareModelPicker() } }
                    } label: { CDSIcon(symbol: "CaretDown", size: 13).frame(width: 22, height: 28) }
                        .buttonStyle(ReferenceButtonStyle(expanded: store.showModelPicker))
                        .help(store.modelName).accessibilityLabel(InterfaceLanguage.text("选择模型"))
                        .anchorPreference(key: ModelPickerAnchorKey.self, value: .bounds) { $0 }
                        .disabled(store.busy || voice.active)
                }
                IconButton(icon: voice.active ? "StopCircle" : "Microphone", label: voice.active ? "完成听写" : "语音输入") {
                    if voice.active { Task { await voice.finish() } }
                    else {
                        let prefix = text.wrappedValue
                        voice.start { value in
                            guard key == identity, store.mode == .duet, store.page == .conversation else { return }
                            text.wrappedValue = prefix + (prefix.isEmpty || prefix.last?.isWhitespace == true ? "" : " ") + value
                        }
                    }
                }.disabled(voice.phase == .finishing || store.isDictating && !voice.active || store.companionInCall || store.botVoice?.active == true || store.duetVoice != nil || store.hasActiveMobileCall)
                if !task && !ready && !stop && !voice.active && store.duetVoice == nil {
                    DuetTalkButton().padding(.leading, 3).padding(.trailing, 6)
                } else {
                    sendButton(key)
                }
            }.padding(.vertical, task ? 1 : 5)
            if let error = voice.error {
                HStack {
                    Text(InterfaceLanguage.text(error)).font(Theme.sans(12)).foregroundStyle(Theme.clay)
                    IconButton(icon: "X", label: "关闭听写错误") { voice.error = nil }
                }
            }
        }
        .background {
            if !task {
                RoundedRectangle(cornerRadius: 21).fill(Theme.adaptive(0xf1f1f1, 0x303030))
                    .overlay { RoundedRectangle(cornerRadius: 21).strokeBorder(Theme.border.opacity(focused ? 0.75 : 0)) }
            }
        }
        .onChange(of: voice.phase) { _, phase in store.isDictating = phase != .idle }
        .onChange(of: identity) { _, _ in cancelVoice() }
        .onChange(of: store.dot.panelOpen) { _, open in if !open && task { cancelVoice() } }
        .onDisappear { cancelVoice() }
    }

    private func sendButton(_ key: String) -> some View {
        Button { submit(key) } label: {
            CDSIcon(symbol: stop ? "Stop" : "ArrowUp", size: 17)
                .frame(width: 28, height: 28).foregroundStyle(ready ? Theme.text : Theme.quiet.opacity(0.55))
        }.buttonStyle(ReferenceButtonStyle()).padding(.trailing, task ? -8 : 6)
            .accessibilityLabel(InterfaceLanguage.text(stop ? "停止" : "发送"))
            .disabled(!ready || voice.phase == .finishing)
    }

    private func cancelVoice() {
        if voice.active { voice.cancel(); store.isDictating = false }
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
        Task { await store.openDotTask(task.id) }
    }
    var body: some View {
        let snapshot = store.codeConversationSnapshot(task.id)
        let text = snapshot.transcript.items.last(where: { $0.kind == .assistant && !$0.text.isEmpty })?.text ?? ""
        VStack(spacing: 0) {
            DuetDocumentHeader(title: task.title, close: close) {
                Button(action: open) { CDSIcon(symbol: "ArrowOutSquare", size: 18).frame(width: 38, height: 38) }
                    .buttonStyle(CallPaperButton()).accessibilityLabel(ui("打开任务"))
                    .disabled(!store.canCreateConversation)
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
                Text(ui(task.phase == .needsInput ? "处理确认" : "打开任务"))
                    .padding(.horizontal, 18).frame(height: 36)
            }.buttonStyle(CallPaperButton(primary: true)).disabled(!store.canCreateConversation)
                .padding(.vertical, 14)
        }
    }
}

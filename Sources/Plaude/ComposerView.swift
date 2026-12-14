import SwiftUI
import AppKit
import UniformTypeIdentifiers
import PiKit

private struct ComposerDestination: Equatable {
    let profile: String
    let mode: WorkspaceMode
    let session: String?
    let room: String?
}

struct ComposerView: View {
    @EnvironmentObject var store: AppStore
    @ViewState private var composerFocused = false
    @ViewState private var editorHeight: CGFloat = 50
    @StateObject private var voice = VoiceInput()
    @ViewState private var dictationPrefix = ""
    @ViewState private var dictationOwner: ComposerDestination?
    @Environment(\.plaudeContentWidth) private var contentWidth
    private var primaryMode: ComposerPrimaryMode {
        let room=store.mode == .bot ? store.activeBotRoom:nil
        let running=room.map{store.botRoomIsWorking($0) || store.botRoomIsStopping($0)} ?? (store.isRunning && !store.canReplyToQuestion && !store.canInterject)
        let value = ComposerPrimaryMode.resolve(running:running,text:store.draft,
                 hasAttachments:!store.attachments.isEmpty,dictating:voice.active,answering:store.activeQuestionPayload != nil)
        return value == .call && (!store.isWorkspaceVoiceTarget || store.conversationVoice != nil) ? .send : value
    }
    private var canDictate: Bool { !store.companionInCall && store.botVoice?.active != true && store.conversationVoice == nil && !store.hasActiveMobileCall }
    private var destination: ComposerDestination { .init(profile: store.profile, mode: store.mode, session: store.sessionID, room: store.botRoomID) }
    var body: some View {
        let owner = destination, draftKey = store.composerQuoteKey
        VStack(alignment: .leading, spacing: 0) {
            ComposerQuotes()
            ComposerAttachmentStrip(files: store.attachments, draft: store.draft, previews: store.videoLinkPreviews,
                allowsVideoActions: !store.isLoading && !voice.active,
                removeFile: { item in
                    store.attachments.removeAll { $0.id == item.id }
                    store.playInterfaceCue(.attachmentRemove)
                },
                removeVideo: { link in
                    guard destination == owner, store.composerQuoteKey == draftKey, store.page == .conversation else { return }
                    store.removeComposerVideoLink(link)
                    store.playInterfaceCue(.attachmentRemove)
                })
            NativeComposer(text: $store.draft, height: $editorHeight, enabled: !store.isLoading && !voice.active,
                           placeholder: store.activeQuestionPayload != nil ? InterfaceLanguage.text("或者直接回复…") : store.mode == .bot ? InterfaceLanguage.text("交给团队的事情…") : store.draftPreview ?? (store.showsConversationHome ? store.homePrompt : store.homeCopy.chatFollowUp.text), focusRevision: store.composerFocusRevision,
                           shouldFocus: { destination == owner && store.page == .conversation && !store.hasBlockingDialog && !store.showSearch && !store.showMobileRemote && store.accountSheet == nil && store.referenceMenu == nil && store.previewFile == nil && store.botEditor == nil && !store.scheduledTasks.isEditing && store.botConversationPreview == nil && store.botPrivateExchangeSelection == nil },
                           editIdentity: owner.profile + "\n" + draftKey,
                           onPasteAttachments:store.pasteAttachments, onFocusChange: { composerFocused = $0 },
                           onTextEdit: { before, after, range in
                               guard destination == owner, store.page == .conversation else { return }
                               store.applyComposerEdit(before: before, after: after, range: range)
                           }, onSubmit: { Task { await store.send() } })
                .frame(height: editorHeight).padding(.horizontal, 12).padding(.top, 8)
            if let error = voice.error {
                HStack(alignment: .top, spacing: 8) {
                    Text(InterfaceLanguage.text(error,locale:store.interfaceLocale)).font(Theme.sans(12)).foregroundStyle(Theme.clay).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { voice.error = nil } label: { CDSIcon(symbol: "X", size: 14) }.buttonStyle(MotionButtonStyle()).accessibilityLabel("关闭听写错误")
                }.padding(.horizontal, 16).padding(.vertical, 8)
            }
            if store.draft.hasPrefix("/"), !store.draft.contains(" "), !store.commands.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(store.commands.filter { ("/" + $0["name"].string).hasPrefix(store.draft) }.prefix(5).enumerated()), id: \.offset) { _, command in
                        Button { store.draft = "/" + command["name"].string + " " } label: {
                            HStack {
                                Text("/" + command["name"].string).font(Theme.sans( 12, design: .monospaced))
                                Text(command["description"].string).font(Theme.sans( 11)).foregroundStyle(Theme.secondary).lineLimit(1)
                            }.padding(.horizontal, 16).padding(.vertical, 6)
                        }.buttonStyle(MotionButtonStyle())
                    }
                }.padding(.vertical, 6)
            }
            HStack(spacing: 4) {
                Menu {
                    Button(InterfaceLanguage.text("添加文件或照片…")) { store.attachFiles() }
                    Button(InterfaceLanguage.text("选择工作文件夹…")) { store.chooseWorkspace() }
                } label: { CDSIcon(symbol: "Add", size: 20).frame(width: 32, height: 32) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(InterfaceLanguage.text("添加文件与文件夹")).disabled(store.isLoading || store.isConnecting || store.isStarting || voice.active)
                if store.mode == .code {
                    Menu {
                        Button("Choose folder…") { store.chooseWorkspace() }
                        ForEach(store.userProjects, id: \.self) { path in Button(path) { store.useWorkspace(path) } }
                    } label: {
                        CDSLabel(title: store.workspaceName, symbol: "Folder", size: 16).font(Theme.sans(12)).lineLimit(1).frame(maxWidth: 130)
                    }.menuStyle(.borderlessButton).fixedSize().disabled(store.busy).foregroundStyle(Theme.secondary)
                }
                if voice.active {
                    DictationLevel(level: voice.level).frame(width: 36, height: 18)
                    Text(InterfaceLanguage.text(voice.status,locale:store.interfaceLocale)).font(Theme.sans(12)).foregroundStyle(Theme.quiet).lineLimit(1)
                    Button {
                        voice.cancel(); if dictationOwner == destination { store.draft = dictationPrefix }
                        ClaudeUIAudio.shared.play(.dictationStop)
                    } label: { CDSIcon(symbol: "X", size: 14).frame(width: 24, height: 28) }.buttonStyle(MotionButtonStyle()).accessibilityLabel("取消听写")
                }
                Spacer(minLength: 4)
                if store.mode == .code { ApprovalPickerButton() }
                if store.mode == .bot {
                    let title = store.activeBotRoom != nil ? "成员模型" : "聊天模型"
                    let value = store.activeBot.map { $0.piModel.isEmpty ? "跟随对话模型" : $0.piModel } ?? title
                    Button {
                        guard destination == owner else { return }
                        store.openBotComposerModelSettings()
                    } label: {
                        modelLabel(InterfaceLanguage.text(value, locale: store.interfaceLocale), symbol: "CaretRight")
                    }
                    .buttonStyle(ReferenceButtonStyle()).disabled(voice.active || store.activeBot == nil && store.activeBotRoom == nil)
                    .accessibilityLabel(InterfaceLanguage.text(title, locale: store.interfaceLocale))
                    .accessibilityIdentifier("bot.composer.model")
                } else {
                    Button {
                        store.showApprovalPicker = false
                        store.showEffortPicker = false; store.showContextUsage = false; store.showModelPicker.toggle()
                        if store.showModelPicker { Task { await store.prepareModelPicker() } }
                    } label: { modelLabel(store.modelName, symbol: "CaretDown") }
                        .buttonStyle(ReferenceButtonStyle(expanded: store.showModelPicker)).disabled(store.busy || voice.active)
                        .anchorPreference(key: ModelPickerAnchorKey.self, value: .bounds) { $0 }
                        .accessibilityLabel("选择模型：\(store.modelName)").help(InterfaceLanguage.text("选择模型"))
                }
                IconButton(icon: voice.active ? "StopCircle" : "Microphone", label: voice.active ? "完成听写" : "语音输入（⌘D）") {
                    toggleDictation()
                }.disabled(store.isLoading || voice.phase == .finishing || !canDictate).keyboardShortcut("d", modifiers: .command)
                ComposerPrimaryAction(running: primaryMode == .stop, submitting: store.isSubmitting || voice.phase == .finishing,
                                      stopping: store.mode == .bot ? (store.activeBotRoom.map{store.botRoomIsStopping($0)} ?? store.isCancelling):store.isCancelling, canSend: primaryMode == .call ? store.canStartConversationVoice : store.canSend,
                                      voiceCall: primaryMode == .call) {
                    switch primaryMode {
                    case .stop: store.cancel()
                    case .call: if destination == owner, store.composerQuoteKey == draftKey { store.startConversationVoice() }
                    case .send: Task { if voice.active { await voice.finish() }; await store.send() }
                    }
                }
            }.padding(.horizontal, 11).padding(.top, 3).padding(.bottom, 10)
        }
        .modifier(ComposerSurface(focused: composerFocused))
        .onChange(of: voice.phase) { _, phase in store.isDictating = phase != .idle }
        .onChange(of: destination) { _, _ in voice.cancel(); dictationOwner = nil; dictationPrefix = ""; store.isDictating = false }
        .onDisappear { voice.cancel(); dictationOwner = nil; store.isDictating = false }
    }
    private func modelLabel(_ name: String, symbol: String) -> some View {
        HStack(spacing: 4) {
            Text(name).font(Theme.sans(14)).lineLimit(1).truncationMode(.middle)
                .frame(width: min(contentWidth < 560 ? 120 : 190, ceil((name as NSString).size(withAttributes: [.font: Theme.nsSans(14)]).width)))
            CDSIcon(symbol: symbol, size: 11)
        }.padding(.horizontal, 6).frame(height: 32).fixedSize(horizontal: true, vertical: false)
    }
    private func toggleDictation() {
        guard canDictate else { return }
        if voice.active {
            ClaudeUIAudio.shared.play(.dictationStop)
            Task { await voice.finish() }
        }
        else {
            ClaudeUIAudio.shared.play(.dictationStart)
            dictationPrefix = store.draft
            let prefix = dictationPrefix, owner = destination
            dictationOwner = owner
            voice.start { text in
                guard destination == owner else { return }
                store.draft = prefix + (prefix.isEmpty || prefix.hasSuffix(" ") || prefix.hasSuffix("\n") ? "" : " ") + text
            }
        }
    }
}

private struct DictationLevel: View {
    let level: Float
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<7) { index in
                Capsule().fill(Theme.clay).frame(width: 2, height: 3 + CGFloat(min(1, level * 12)) * CGFloat(18 - abs(index - 3) * 3))
            }
        }.accessibilityHidden(true)
    }
}

/// Focus changes the paint only. Keep the editor and the hit region stationary.
struct ComposerSurface: ViewModifier {
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @ViewState private var hovered = false
    var focused = false
    var radius: CGFloat = 14
    func body(content: Content) -> some View {
        let outline = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let lift = focused || hovered
        content.background {
            outline.fill(Theme.surface)
                .shadow(color: .black.opacity(scheme == .dark ? 0.14 : 0.035), radius: 1.5, y: 1)
                .shadow(color: .black.opacity(scheme == .dark ? 0.16 : lift ? 0.055 : 0.035), radius: lift ? 11 : 7, y: 3)
                .overlay(outline.strokeBorder(focused ? Theme.quiet.opacity(0.52) : Theme.border.opacity(hovered ? 1 : 0.85), lineWidth: 0.85))
                .animation(reduced ? nil : AppMotion.state, value: focused)
                .animation(reduced ? nil : AppMotion.state, value: hovered)
                .allowsHitTesting(false)
        }.onHover { hovered = $0 }
    }
}

struct NativeComposer: NSViewRepresentable {
    @Environment(\.isEnabled) private var environmentEnabled
    @Binding var text: String
    @Binding var height: CGFloat
    var enabled: Bool
    var placeholder: String = HomeCopy.catalog(for: InterfaceLanguage.current).defaultPrompt.text
    var fontSize: CGFloat = 15
    var minimumHeight: CGFloat = 50
    var verticalInset: CGFloat? = nil
    var focusRevision = 0
    var shouldFocus: (() -> Bool)? = nil
    var editIdentity = ""
    var submitOnReturn = true
    var onQueue: (() -> Void)? = nil
    var onCommandKey: ((UInt16) -> Bool)? = nil
    var onPasteAttachments:((NSPasteboard)->Bool)?=nil
    var onFocusChange: ((Bool) -> Void)? = nil
    var onTextEdit: ((String, String, NSRange) -> Void)? = nil
    var accessibilityID = "pi-composer"
    var onSubmit: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(), editor = ComposerTextView()
        editor.isRichText = false; editor.importsGraphics = false; editor.allowsUndo = true
        // Let the hosting window's single file destination handle file drops.
        // Otherwise NSTextView inserts a path and bypasses the attachment curtain.
        editor.unregisterDraggedTypes()
        editor.drawsBackground = false; editor.font = Theme.nsSans(fontSize); editor.textColor = NSColor(Theme.text)
        editor.placeholder = placeholder; editor.placeholderColor = NSColor(Theme.quiet)
        editor.textContainerInset = NSSize(width: 0, height: verticalInset ?? (minimumHeight < 40 ? 7 : 8))
        editor.isVerticallyResizable = true; editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]; editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.lineFragmentPadding = 4
        editor.minSize = NSSize(width: 0, height: minimumHeight); editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.delegate = context.coordinator
        editor.submit = submitOnReturn ? { context.coordinator.parent.onSubmit() } : nil
        editor.compositionWillChange = { [weak coordinator = context.coordinator] editor, range in coordinator?.beginComposition(editor, range: range) }
        editor.compositionDidChange = { [weak coordinator = context.coordinator] editor in coordinator?.finishComposition(editor) }
        editor.onFocusChange = { [weak coordinator = context.coordinator] value in coordinator?.parent.onFocusChange?(value) }
        editor.queue = onQueue == nil ? nil : { context.coordinator.parent.onQueue?() }
        editor.commandKey = onCommandKey
        editor.pasteAttachments = onPasteAttachments
        editor.registerForDraggedTypes(Array(Set(editor.registeredDraggedTypes + [.fileURL])))
        editor.setAccessibilityLabel("Message Pi"); editor.setAccessibilityIdentifier(accessibilityID)
        editor.setAccessibilityHelp(placeholder + " " + InterfaceLanguage.text("发送（Return）· 换行（Shift-Return）"))
        scroll.documentView = editor; scroll.drawsBackground = false
        scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .allowed
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? ComposerTextView else { return }
        editor.commandKey = onCommandKey
        editor.pasteAttachments = onPasteAttachments
        editor.queue = onQueue == nil ? nil : { context.coordinator.parent.onQueue?() }
        let acceptsInput=enabled && environmentEnabled
        if editor.isEditable != acceptsInput { editor.isEditable=acceptsInput }
        if editor.isSelectable != acceptsInput { editor.isSelectable=acceptsInput }
        let inset: CGFloat = verticalInset ?? (minimumHeight < 40 ? 7 : 8)
        if editor.textContainerInset.height != inset { editor.textContainerInset.height = inset }
        if editor.font?.pointSize != fontSize { editor.font = Theme.nsSans(fontSize) }
        if editor.textColor != NSColor(Theme.text) { editor.textColor = NSColor(Theme.text) }
        if editor.placeholder != placeholder {
            editor.placeholder = placeholder
            editor.setAccessibilityHelp(placeholder + " " + InterfaceLanguage.text("发送（Return）· 换行（Shift-Return）"))
        }
        if context.coordinator.sync(editor) { context.coordinator.measure(editor) }
        if acceptsInput,context.coordinator.focusRevision != focusRevision,shouldFocus?() != false {
            let revision = focusRevision, coordinator = context.coordinator
            DispatchQueue.main.async { [weak editor, weak coordinator] in
                guard let editor, let coordinator, coordinator.parent.focusRevision == revision,
                      coordinator.parent.shouldFocus?() != false, editor.isEditable,
                      let window = editor.window, window.isVisible,
                      !editor.isHiddenOrHasHiddenAncestor, !editor.visibleRect.isEmpty else { return }
                if window.makeFirstResponder(editor) { coordinator.focusRevision = revision }
            }
        }
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeComposer
        var focusRevision = 0
        private typealias ApplyEdit = (String, String, NSRange) -> Void
        private var pendingRange: NSRange?
        private var projection: ComposerVideoDraft
        // Marked text changes text storage without publishing textDidChange.
        // Commit against the document before composition, never temporary pinyin.
        private struct Composition {
            let projection: ComposerVideoDraft
            let owner: String
            var range: NSRange
            let apply: ApplyEdit?
        }
        private var composition: Composition?
        init(_ parent: NativeComposer) { self.parent = parent; projection = ComposerVideoDraft(parent.text) }

        func sync(_ editor: ComposerTextView, caret: Int? = nil) -> Bool {
            if projection.raw != parent.text { projection = ComposerVideoDraft(parent.text) }
            return editor.applyModelText(projection.visible, caret: caret)
        }

        func beginComposition(_ editor: ComposerTextView, range: NSRange) {
            pendingRange = nil
            if composition == nil {
                composition = Composition(projection: projection, owner: parent.editIdentity, range: range, apply: parent.onTextEdit)
            } else { includeCompositionEdit(range, in: editor.string) }
        }
        private func includeCompositionEdit(_ range: NSRange, in current: String) {
            guard var edit = composition, range.location != NSNotFound else { return }
            // Map the union of actual AppKit replacement ranges back through
            // the marked span to the original, committed UTF-16 document.
            let delta = current.utf16.count - edit.projection.visible.utf16.count
            let lower = min(edit.range.location, range.location)
            let upper = max(NSMaxRange(edit.range), NSMaxRange(range) - delta)
            edit.range = NSRange(location: lower, length: upper - lower)
            composition = edit
        }
        func finishComposition(_ editor: ComposerTextView) {
            guard editor.textInputDepth == 0, !editor.hasMarkedText(), let edit = composition else { return }
            composition = nil; pendingRange = nil
            // A model/target change during composition wins over its old edit.
            // The captured callback retains the original destination guard.
            guard parent.editIdentity == edit.owner, parent.text == edit.projection.raw else {
                sync(editor); measure(editor); return
            }
            if let change = edit.projection.edit(to: editor.string, replacing: edit.range) {
                write(change.text, replacing: edit.projection.raw, range: change.range, apply: edit.apply)
                sync(editor, caret: change.caret)
            }
            measure(editor)
        }
        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            pendingRange = nil
            if composition != nil { includeCompositionEdit(affectedCharRange, in: textView.string); return true }
            pendingRange = affectedCharRange
            guard let editor = textView as? ComposerTextView, !editor.hasMarkedText(),
                  let replacementString, replacementString.contains("://") || textView.string.contains("://"),
                  let range = Range(affectedCharRange, in: textView.string) else { return true }
            let before = projection.raw == parent.text ? projection : ComposerVideoDraft(parent.text)
            let expected = textView.string.replacingCharacters(in: range, with: replacementString)
            guard before.visible == textView.string,
                  let change = before.edit(to: expected, replacing: affectedCharRange),
                  ComposerVideoDraft(change.text).visible != expected else { return true }
            // AppKit's undo range would refer to the pasted URL's characters,
            // which never enter the visible editor. Register this edit on the raw draft.
            let apply = parent.onTextEdit
            write(change.text, replacing: before.raw, range: change.range, apply: apply)
            if parent.text == change.text {
                editor.breakUndoCoalescing()
                registerUndo(editor, before: before.raw, after: change.text, range: change.range,
                             owner: parent.editIdentity, apply: apply)
            }
            pendingRange = nil
            sync(editor, caret: change.caret); measure(editor)
            return false
        }
        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? ComposerTextView else { return }
            if composition != nil {
                finishComposition(editor); measure(editor); return
            }
            let range = pendingRange; pendingRange = nil
            if projection.raw == parent.text,
               let change = projection.edit(to: editor.string, replacing: range) {
                write(change.text, replacing: projection.raw, range: change.range, apply: parent.onTextEdit)
                sync(editor, caret: change.caret)
            } else { sync(editor) }
            measure(editor)
        }

        private func write(_ after: String, replacing before: String, range: NSRange, apply: ApplyEdit?) {
            guard parent.text == before, before != after else { return }
            if let apply { apply(before, after, range) }
            else { parent.text = after }
        }

        private func registerUndo(_ editor: ComposerTextView, before: String, after: String,
                                  range: NSRange, owner: String, apply: ApplyEdit?) {
            let inverse = NSRange(location: range.location, length: after.utf16.count - before.utf16.count + range.length)
            editor.undoManager?.registerUndo(withTarget: self) { [weak editor] coordinator in
                guard let editor, !editor.hasMarkedText(), coordinator.parent.editIdentity == owner,
                      coordinator.parent.text == after else { return }
                coordinator.write(before, replacing: after, range: inverse, apply: apply)
                guard coordinator.parent.text == before else { return }
                coordinator.registerUndo(editor, before: after, after: before, range: inverse, owner: owner, apply: apply)
                coordinator.sync(editor); coordinator.measure(editor)
            }
        }

        func measure(_ editor: NSTextView) {
            guard let layout = editor.layoutManager, let container = editor.textContainer else { return }
            layout.ensureLayout(for: container)
            let measured = min(190, max(parent.minimumHeight, layout.usedRect(for: container).height + editor.textContainerInset.height * 2))
            if abs(parent.height - measured) > 1 { DispatchQueue.main.async { self.parent.height = measured } }
        }
    }
}

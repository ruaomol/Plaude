import AppKit
import Combine

@MainActor
final class PiriAttachmentPreviewSession: ObservableObject {
    enum HTMLMode: Hashable { case page, source }
    enum EditScope: String, CaseIterable, Hashable { case wholeDocument, selection, insertion }

    enum TurnState: Codable, Equatable {
        case waiting
        case streaming(String)
        case answer(String)
        case replacement(String)
        case applied(String)
        case failed(String)
        case stopped(String)
    }

    struct Turn: Identifiable, Codable, Equatable {
        let id: UUID
        let prompt: String
        let scopeLabel: String?
        var state: TurnState
    }

    private(set) var attachment: PiriChatAttachment
    private(set) var url: URL
    private let imageURL: URL?
    private let draftID: UUID?
    private let originatingThreadID: UUID?
    private let originatingComposerID: UUID
    let image: NSImage?
    let htmlAssetsRoot: URL?
    let hasHTMLPreview: Bool
    let isEditable: Bool
    private var savedText: String
    private let settings: PiriSettings
    private weak var chat: PiriChatController?
    private weak var controller: PiriController?

    @Published var documentText: String
    @Published var selection = NSRange(location: 0, length: 0)
    @Published private var requestedEditScope: EditScope?
    @Published var htmlMode: HTMLMode = .page
    @Published private var mediaSelection = ""
    @Published private(set) var imageRegion: PiriAttachmentImageRegion?
    @Published var instruction = ""
    @Published private(set) var liveSpeech = ""
    @Published private(set) var isListening = false
    @Published private(set) var isListeningReady = false
    @Published private(set) var isGenerating = false
    @Published private(set) var turns: [Turn] = []
    @Published private(set) var actionRevealSerial = 0
    @Published private(set) var actionDismissSerial = 0
    @Published private(set) var notice: String?
    @Published var visibility: Double = 0

    private(set) var dialogueHistoryID: UUID?
    private var retrySource: (turnID: UUID, source: RequestSource)?
    private var pendingReplacements: [UUID: PiriAttachmentEditing.Target] = [:]
    private var targetForSpeech: RequestSource?
    private var recognitionID = UUID()
    private var captureTimeout: Task<Void, Never>?
    private var requestID: UUID?
    private var activeTurnID: UUID?
    private var requestTask: Task<Void, Never>?
    private var requestBackend: PiriBackend?
    private lazy var audioGraph = CallAudioGraph()
    private lazy var capture = VoiceCapture(graph: audioGraph)

    private struct RequestSource: Sendable {
        var text: String = ""
        var target: PiriAttachmentEditing.Target?
        var imageURL: URL?
        var imageRegion: PiriAttachmentImageRegion?
        var isSelection = false
        var isInsertion = false
        var usesDraft = false
        var showsScannedPage = false

        var scopeLabel: String? {
            if imageRegion != nil { return "圈选区域" }
            if isInsertion { return "光标位置" }
            if isSelection { return "选中的文字" }
            return showsScannedPage ? "扫描件首页" : nil
        }

        func imageData() -> Data? {
            guard let imageURL else { return nil }
            if let imageRegion { return imageRegion.imageData(from: imageURL) }
            return try? Data(contentsOf: imageURL, options: .mappedIfSafe)
        }
    }

    init(attachment: PiriChatAttachment, url: URL, imageURL: URL?, htmlAssetsRoot: URL? = nil,
         image: NSImage?, plainText: String?, draftID: UUID?,
         chat: PiriChatController, controller: PiriController?, settings: PiriSettings,
         dialogueArchive: PiriAttachmentDialogueArchive? = nil) {
        self.attachment = attachment
        self.url = url
        self.imageURL = imageURL
        self.htmlAssetsRoot = htmlAssetsRoot
        self.draftID = draftID
        originatingThreadID = chat.activeThreadID
        originatingComposerID = chat.attachmentDraftID
        self.image = image
        hasEditor = plainText != nil
        hasHTMLPreview = attachment.isHTML && plainText.map { !$0.hasSuffix(PiriGestureAttachment.truncatedTextMarker) } == true
        isEditable = draftID != nil && plainText != nil
        savedText = plainText ?? ""
        documentText = plainText ?? ""
        self.chat = chat
        self.controller = controller
        self.settings = settings
        if let dialogueArchive, dialogueArchive.attachment.id == attachment.id {
            dialogueHistoryID = dialogueArchive.id
            turns = Self.restoredTurns(dialogueArchive.turns)
        }
    }

    let hasEditor: Bool

    var previewKind: PiriChatAttachment.Kind {
        url.pathExtension.lowercased() == "pdf" ? .pdf : attachment.kind
    }

    var isScannedPDF: Bool {
        imageURL != nil && (previewKind == .pdf || (attachment.displayName as NSString).pathExtension.lowercased() == "pdf")
    }

    var hasUnsavedChanges: Bool {
        isEditable && !savedText.utf8.elementsEqual(documentText.utf8)
    }

    var isCurrentDraft: Bool {
        guard let draftID, let chat else { return false }
        return chat.attachmentDraftID == draftID && chat.canEditPendingAttachment(attachment)
    }

    var canSave: Bool { hasUnsavedChanges && isCurrentDraft }

    var showsHTMLPage: Bool { hasHTMLPreview && htmlMode == .page }

    private var activeTextSelection: NSRange { showsHTMLPage ? NSRange(location: 0, length: 0) : selection }

    var editScope: EditScope {
        if let requestedEditScope, canUseEditScope(requestedEditScope) { return requestedEditScope }
        return canUseEditScope(.selection) ? .selection : .wholeDocument
    }

    func canUseEditScope(_ scope: EditScope) -> Bool {
        guard hasEditor else { return false }
        switch scope {
        case .wholeDocument: return true
        case .selection:
            return activeTextSelection.length > 0 && PiriAttachmentEditing.textRange(activeTextSelection, in: documentText) != nil
        case .insertion:
            return !showsHTMLPage && isCurrentDraft && selection.length == 0
                && PiriAttachmentEditing.textRange(selection, in: documentText) != nil
        }
    }

    func setEditScope(_ scope: EditScope) {
        guard canUseEditScope(scope) else { return }
        requestedEditScope = scope
    }

    var selectedText: String {
        if !hasEditor { return mediaSelection }
        let selection = activeTextSelection
        guard selection.length > 0, let range = PiriAttachmentEditing.textRange(selection, in: documentText) else { return "" }
        return String(documentText[range])
    }

    var canRequest: Bool {
        if hasEditor || attachment.hasReadableText || !mediaSelection.isEmpty || imageRegion != nil { return true }
        return imageURL != nil && supportsImages
    }

    private var supportsImages: Bool { settings.backend != .openAI || settings.apiSupportsImages }

    func setMediaSelection(_ text: String) {
        if !text.isEmpty { imageRegion = nil }
        mediaSelection = text
    }

    func setImageSelection(_ region: PiriAttachmentImageRegion?) {
        guard region != imageRegion else { return }
        if region != nil { mediaSelection = "" }
        imageRegion = region
    }

    func playCue(_ cue: PiriEarcon, scale: Double = 1) {
        controller?.playInterfaceCue(cue, scale: scale)
    }

    func save() {
        guard hasUnsavedChanges, let chat else { return }
        guard isCurrentDraft else {
            notice = "附件已离开原草稿，可以把当前修改存储为副本。"
            controller?.playInterfaceCue(.failure, scale: 0.62)
            return
        }
        do {
            let saved = try chat.savePendingAttachmentEdits(documentText, for: attachment)
            attachment = saved
            if let savedURL = chat.attachmentPreviewURL(saved) { url = savedURL }
            savedText = documentText
            if dialogueHistoryID != nil { persistDialogue() }
            notice = "已保存到当前草稿附件。"
            controller?.playInterfaceCue(.actionDone, scale: 0.58)
        } catch {
            notice = error.localizedDescription
            controller?.playInterfaceCue(.failure, scale: 0.65)
        }
    }

    func exportCopy(in window: NSWindow?) {
        guard let window else { return }
        let bytes: Data
        if hasUnsavedChanges {
            let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
            let hadBOM = (try? Data(contentsOf: url, options: .mappedIfSafe))?.starts(with: bom) == true
            bytes = Data(hadBOM ? bom : []) + Data(documentText.utf8)
        } else {
            guard let stored = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                notice = "附件无法读取。"
                controller?.playInterfaceCue(.failure, scale: 0.65)
                return
            }
            bytes = stored
        }
        controller?.playInterfaceCue(.messageTap, scale: 0.52)
        let picker = NSSavePanel()
        let name = attachment.displayName as NSString
        let extensionMatches = name.pathExtension.lowercased() == url.pathExtension.lowercased()
            || (hasHTMLPreview && ["html", "htm"].contains(name.pathExtension.lowercased()))
        picker.nameFieldStringValue = extensionMatches ? attachment.displayName : name.deletingPathExtension + "." + url.pathExtension
        picker.prompt = "存储副本"
        picker.beginSheetModal(for: window) { [weak self, weak picker] response in
            guard let self, let destination = picker?.url, response == .OK else { return }
            do {
                try bytes.write(to: destination, options: .atomic)
                notice = "已存储副本。"
                controller?.playInterfaceCue(.actionDone, scale: 0.56)
            } catch {
                notice = "存储失败。\(error.localizedDescription)"
                controller?.playInterfaceCue(.failure, scale: 0.65)
            }
        }
    }

    func quoteSelection() -> Bool {
        let text = selectedText
        guard let chat, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let sameConversation = originatingThreadID.map { chat.activeThreadID == $0 }
            ?? (chat.attachmentDraftID == originatingComposerID)
        guard sameConversation else {
            notice = "对话已切换。请从要引用的对话重新打开附件。"
            controller?.playInterfaceCue(.failure, scale: 0.62)
            return false
        }
        chat.setQuote(.init(speakerName: attachment.displayName, snippet: text))
        controller?.playInterfaceCue(.attach, scale: 0.62)
        return true
    }

    func submit() {
        let prompt = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isGenerating, !isListening, let source = requestSource() else { return }
        generate(prompt, source: source, consumeInstruction: true)
    }

    func canRetry(_ id: UUID) -> Bool {
        guard !isGenerating, !isListening, retrySource?.turnID == id,
              let turn = turns.last, turn.id == id else { return false }
        switch turn.state {
        case .failed, .stopped: return true
        default: return false
        }
    }

    func retry(_ id: UUID) {
        guard canRetry(id), let turn = turns.last, let source = retrySource?.source else { return }
        generate(turn.prompt, source: source, retrying: id)
    }

    func canApply(_ id: UUID) -> Bool {
        guard !isGenerating, !isListening, isCurrentDraft, let target = pendingReplacements[id] else { return false }
        return target.document.utf8.elementsEqual(documentText.utf8)
    }

    func applyResult(_ id: UUID) {
        guard let index = turns.firstIndex(where: { $0.id == id }), case .replacement(let replacement) = turns[index].state,
              let target = pendingReplacements[id] else { return }
        guard canApply(id), let change = target.applying(replacement, to: documentText) else {
            notice = "正文或草稿已变动，请重新选中要修改的内容。"
            return
        }
        documentText = change.text
        selection = change.selection
        pendingReplacements.removeValue(forKey: id)
        turns[index].state = .applied(replacement)
        persistDialogue()
        notice = "已应用修改。存储前还可以继续编辑。"
        controller?.playInterfaceCue(.actionDone, scale: 0.50)
    }

    func discardDocumentEdits() {
        documentText = savedText
        selection = NSRange(location: 0, length: 0)
    }

    func revealActions() { actionRevealSerial &+= 1 }

    func hideActions() { actionDismissSerial &+= 1 }

    func restoreDialogue(from previous: PiriAttachmentPreviewSession) {
        guard let id = dialogueHistoryID, id == previous.dialogueHistoryID,
              attachment.id == previous.attachment.id, !isGenerating else { return }
        turns = Self.restoredTurns(previous.turns)
        retrySource = nil
        pendingReplacements.removeAll()
    }

    private static func restoredTurns(_ snapshot: [Turn]) -> [Turn] {
        snapshot.map { turn in
            var restored = turn
            switch turn.state {
            case .waiting: restored.state = .stopped("")
            case .streaming(let reply): restored.state = .stopped(reply)
            default: break
            }
            return restored
        }
    }

    func clearDialogueHistory(_ id: UUID) {
        guard dialogueHistoryID == id else { return }
        stopListening()
        clearRequest(abort: true)
        dialogueHistoryID = nil
        turns = []
        retrySource = nil
        pendingReplacements.removeAll()
        notice = nil
    }

    private func persistDialogue() {
        guard let chat else { return }
        if let id = chat.persistAttachmentDialogue(attachment: attachment, turns: turns, historyID: dialogueHistoryID) {
            dialogueHistoryID = id
        } else if let existing = dialogueHistoryID {
            clearDialogueHistory(existing)
        }
    }

    func showNotice(_ message: String) { notice = message }

    func toggleListening() {
        if isListening {
            stopListening(audible: true)
            return
        }
        guard !isGenerating, let source = requestSource() else { return }
        chat?.stopDictation()
        chat?.stopReadAloud()
        let id = UUID()
        recognitionID = id
        targetForSpeech = source
        isListening = true
        notice = nil
        Task { [weak self] in
            let denial = await VoiceCapture.requestPermissions()
            guard let self, recognitionID == id, isListening else { return }
            if let denial {
                stopListening()
                notice = denial
                controller?.playInterfaceCue(.failure, scale: 0.65)
                return
            }
            controller?.playInterfaceCue(.dictationStart, scale: 0.64)
            startCapture()
        }
    }

    func stopListening(audible: Bool = false) {
        guard isListening else { return }
        let wasReady = isListeningReady
        recognitionID = UUID()
        captureTimeout?.cancel()
        captureTimeout = nil
        targetForSpeech = nil
        isListening = false
        isListeningReady = false
        liveSpeech = ""
        capture.cancel()
        audioGraph.finishCall()
        if audible && wasReady {
            controller?.playInterfaceCue(.dictationStop, scale: 0.56)
        }
    }

    func stopGenerating() {
        guard let id = activeTurnID, let turn = turns.last, turn.id == id else { return }
        let partial: String
        if case .streaming(let answer) = turn.state { partial = answer }
        else { partial = "" }
        clearRequest(abort: true)
        setTurnState(.stopped(partial), for: id)
        persistDialogue()
        controller?.playInterfaceCue(.cancel, scale: 0.54)
    }

    private func clearRequest(abort: Bool) {
        requestID = nil
        activeTurnID = nil
        if abort {
            requestTask?.cancel()
            requestBackend?.abort()
        }
        requestTask = nil
        requestBackend?.reset()
        requestBackend = nil
        isGenerating = false
    }

    func stopActivity() {
        stopListening()
        stopGenerating()
    }

    private func startCapture() {
        capture.onReady = { [weak self] in self?.isListeningReady = true }
        capture.onPartial = { [weak self] snapshot in self?.liveSpeech = snapshot.text }
        capture.onError = { [weak self] error in
            self?.stopListening()
            self?.notice = error
        }
        capture.onUtterance = { [weak self] text, _ in
            guard let self, let source = targetForSpeech else { return }
            stopListening()
            let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty else { return }
            generate(prompt, source: source)
        }
        capture.start()
        captureTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(28)) } catch { return }
            guard let self, isListening else { return }
            stopListening()
            notice = "语音聆听已结束，可以重新说一次或键入要求。"
        }
    }

    private func requestSource() -> RequestSource? {
        guard canRequest else { return nil }
        if let imageRegion {
            guard supportsImages else {
                notice = "请切换到支持图片的模型，再就圈选区域提问。"
                return nil
            }
            return RequestSource(imageURL: url, imageRegion: imageRegion, isSelection: true)
        }
        let selected = selectedText
        let editable = isCurrentDraft
        if hasEditor {
            let scope = editScope
            let range = scope == .wholeDocument ? NSRange(location: 0, length: documentText.utf16.count) : activeTextSelection
            let target = editable ? PiriAttachmentEditing.Target(document: documentText, selection: range) : nil
            let text = scope == .wholeDocument ? documentText : selected
            return RequestSource(text: text, target: target, isSelection: scope == .selection,
                                 isInsertion: scope == .insertion, usesDraft: editable)
        }

        if !selected.isEmpty { return RequestSource(text: selected, isSelection: true) }
        if let imageURL, supportsImages { return RequestSource(imageURL: imageURL, showsScannedPage: isScannedPDF) }

        return RequestSource(text: attachment.extractedText ?? "")
    }

    private func generate(_ prompt: String, source: RequestSource, consumeInstruction: Bool = false,
                          retrying existingTurnID: UUID? = nil) {
        if source.usesDraft && !isCurrentDraft
            || source.target.map({ !documentText.utf8.elementsEqual($0.document.utf8) }) == true {
            notice = "正文或草稿已变动，请重新提出修改要求。"
            return
        }
        guard source.imageURL == nil || supportsImages else {
            notice = "请切换到支持图片的模型或启用图像输入。"
            return
        }

        let input: String
        let filename = attachment.displayName
        let scopedPrompt = source.showsScannedPage ? "\(prompt)\n随附图片只显示扫描 PDF 的第一页。" : prompt
        do {
            input = try PiriAttachmentEditing.request(scopedPrompt, filename: filename, excerpt: source.text,
                                                      target: source.target, isSelection: source.isSelection,
                                                      editable: source.usesDraft, imageRegion: source.imageRegion,
                                                      isInsertion: source.isInsertion, history: priorTurns(excluding: existingTurnID))
        } catch {
            notice = "无法准备这份附件。"
            return
        }

        let id = UUID()
        let turnID = existingTurnID ?? UUID()
        requestID = id
        activeTurnID = turnID
        retrySource = (turnID, source)
        notice = nil
        isGenerating = true
        if existingTurnID == nil {
            turns.append(Turn(id: turnID, prompt: prompt, scopeLabel: source.scopeLabel, state: .waiting))
        } else {
            setTurnState(.waiting, for: turnID)
        }
        persistDialogue()
        guard requestID == id else { return }
        if consumeInstruction { instruction = "" }
        controller?.playInterfaceCue(.confirm, scale: 0.60)

        let systemPrompt = PiriAttachmentEditing.systemPrompt
        let backend: PiriBackend = settings.backend == .pi
            ? PiBackend(settings: settings, sessionKey: "piri-attachment-preview-\(id.uuidString)",
                        systemPrompt: systemPrompt, allowedTools: [])
            : OpenAIBackend(settings: settings, systemPrompt: systemPrompt, allowedTools: [])
        requestBackend = backend
        requestTask = Task { [weak self] in
            let timeout = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(45)) } catch { return }
                guard let self, requestID == id else { return }
                finishRequest(id, turnID: turnID, source: source, output: nil, failure: "请求超时，请重试。")
            }
            defer { timeout.cancel() }
            var image: Data?
            if source.imageURL != nil {
                image = await Task.detached(priority: .userInitiated) { source.imageData() }.value
                guard let self, !Task.isCancelled, requestID == id else { return }
                guard image?.isEmpty == false else {
                    let message = source.imageRegion == nil ? "无法读取这张图片。" : "无法读取这块图片，请重新圈选。"
                    finishRequest(id, turnID: turnID, source: source, output: nil, failure: message)
                    return
                }
            }
            let imageAttachment = image.map { PiriGestureAttachment.droppedImage($0, name: filename) }
            do {
                var output = ""
                let clock = ContinuousClock()
                var nextUpdate = clock.now
                let stream = backend.send(input, context: "", attachment: imageAttachment) { _, _ in
                    .init(text: "附件预览中的请求只生成文字。", ok: false)
                }
                for try await event in stream {
                    guard !Task.isCancelled, self?.requestID == id else { return }
                    guard case .text(let text) = event else { continue }
                    output += text
                    guard output.utf16.count <= PiriAttachmentEditing.outputLimit else {
                        self?.finishRequest(id, turnID: turnID, source: source, output: nil,
                                            failure: "回复超过可显示的长度，请试着缩小问题范围。")
                        return
                    }
                    let now = clock.now
                    if now >= nextUpdate {
                        if let partial = PiriAttachmentEditing.streamingAnswer(from: output), !partial.isEmpty {
                            self?.setTurnState(.streaming(partial), for: turnID)
                        }
                        nextUpdate = now + .milliseconds(40)
                    }
                }
                self?.finishRequest(id, turnID: turnID, source: source, output: output)
            } catch PiRuntimeError.unsupportedImageModel, PiriAPIError.imagesDisabled {
                self?.finishRequest(id, turnID: turnID, source: source, output: nil,
                                    failure: "请切换到支持图片的模型或启用图像输入。")
            } catch PiriAPIError.notConfigured {
                self?.finishRequest(id, turnID: turnID, source: source, output: nil,
                                    failure: "请在 Plaude 设置中填写 API 地址、模型和密钥。")
            } catch {
                self?.finishRequest(id, turnID: turnID, source: source, output: nil)
            }
        }
    }

    private func setTurnState(_ state: TurnState, for id: UUID) {
        guard let index = turns.indices.last, turns[index].id == id, turns[index].state != state else { return }
        turns[index].state = state
    }

    private func finishRequest(_ id: UUID, turnID: UUID, source: RequestSource, output: String?, failure: String? = nil) {
        guard requestID == id, activeTurnID == turnID else { return }
        clearRequest(abort: output == nil)
        let next: TurnState
        switch output.flatMap(PiriAttachmentEditing.response(from:)) {
        case .replacement(let replacement):
            if let target = source.target {
                if !isCurrentDraft || !documentText.utf8.elementsEqual(target.document.utf8) {
                    next = .failed("正文或草稿已变动，请重新提出修改要求。")
                } else if replacement.utf8.elementsEqual(target.excerpt.utf8) {
                    next = .answer("这次没有生成改动。你可以调整修改要求或选区。")
                } else {
                    pendingReplacements[turnID] = target
                    next = .replacement(replacement)
                }
            } else {
                next = .answer(source.usesDraft ? "请划选需要修改的段落后再试。" : "这份附件可预览和提问。")
            }
        case .answer(let answer):
            next = .answer(answer)
        case nil:
            next = .failed(failure ?? "没能取得完整回复，请重试。")
        }
        switch next {
        case .failed:
            controller?.playInterfaceCue(.failure, scale: 0.65)
        default:
            retrySource = nil
            controller?.playInterfaceCue(.ready, scale: 0.56)
        }
        setTurnState(next, for: turnID)
        persistDialogue()
    }

    private func priorTurns(excluding id: UUID?) -> [PiriAttachmentEditing.PriorTurn] {
        var history: [PiriAttachmentEditing.PriorTurn] = []
        for turn in turns.reversed() where turn.id != id {
            let reply: String
            let kind: String
            switch turn.state {
            case .answer(let text): (reply, kind) = (text, "answer")
            case .replacement(let text): (reply, kind) = (text, "proposed_change")
            case .applied(let text): (reply, kind) = (text, "applied_change")
            default: continue
            }
            let question = String(decoding: turn.prompt.utf8.prefix(1200), as: UTF8.self)
            let shortReply = String(decoding: reply.utf8.prefix(2200), as: UTF8.self)
            history.append(.init(question: question, reply: shortReply, kind: kind))
            if history.count == 4 { break }
        }
        return Array(history.reversed())
    }
}

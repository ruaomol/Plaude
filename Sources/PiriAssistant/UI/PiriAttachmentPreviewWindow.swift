import AppKit
import Combine
import SwiftUI

@MainActor
private final class PiriAttachmentPreviewBackdrop: ObservableObject {
    @Published var style: PiriBackdropStyle

    init(style: PiriBackdropStyle) {
        self.style = style
    }
}

@MainActor
final class PiriAttachmentPreviewWindowController: NSObject, NSWindowDelegate {
    private var window: PiriAttachmentPreviewWindow?
    private var session: PiriAttachmentPreviewSession?
    private var backdrop: PiriAttachmentPreviewBackdrop?
    private let backdropMonitor = PiriBackdropMonitor()
    private weak var sourceWindow: NSWindow?
    private var closing = false

    func present(_ model: PiriAttachmentPreviewSession, from source: NSWindow?, style: PiriBackdropStyle,
                 revealDialogue: Bool = false) {
        if let window, let session, !closing {
            let sameFile = session.attachment.id == model.attachment.id
                && session.attachment.storedFileName == model.attachment.storedFileName
                && session.isEditable == model.isEditable
                && session.isCurrentDraft == model.isCurrentDraft
            if sameFile || session.hasUnsavedChanges {
                if session.attachment.id != model.attachment.id {
                    session.showNotice("当前附件有未保存的修改。保存或关闭后可打开其他附件。")
                }
                if sameFile, revealDialogue { session.revealActions() }
                window.makeKeyAndOrderFront(nil)
                return
            }
            session.stopActivity()
            model.restoreDialogue(from: session)
            sourceWindow = source
            backdrop?.style = style
            install(model, in: window, style: style)
            if revealDialogue { model.revealActions() }
            window.makeKeyAndOrderFront(nil)
            backdropMonitor.requestSample(force: true)
            return
        }

        let mainScreen = source?.screen ?? NSScreen.main
        let available = mainScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 900, height: 700)
        let frame = Self.placement(near: source?.frame, on: available)
        let window = PiriAttachmentPreviewWindow(
            contentRect: frame, styleMask: [.borderless, .closable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false, screen: mainScreen
        )
        window.setFrame(frame, display: false)
        window.minSize = NSSize(width: 360, height: 384)
        window.maxSize = NSSize(width: 1180, height: 1100)
        window.isMovable = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.tabbingMode = .disallowed
        window.animationBehavior = .none
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.level = source?.level ?? .floating
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.onClose = { [weak self] in self?.requestClose() }
        window.onCancel = { [weak self] in
            guard let self, let session else { return }
            if session.isGenerating { session.stopGenerating() }
            else if session.isListening { session.stopListening() }
            else { requestClose() }
        }
        self.window = window
        sourceWindow = source
        closing = false
        install(model, in: window, style: style)
        if revealDialogue { model.revealActions() }
        window.makeKeyAndOrderFront(nil)
        startBackdropMonitoring(for: window)
    }

    func requestClose() {
        guard let window, let session, !closing, window.attachedSheet == nil else { return }
        session.stopListening()
        if session.hasUnsavedChanges {
            let alert = NSAlert()
            alert.messageText = "保存对「\(session.attachment.displayName)」的修改？"
            alert.informativeText = "保存会更新当前草稿里的附件。"
            let primary = alert.addButton(withTitle: session.canSave ? "保存并关闭" : "继续编辑")
            let discard = alert.addButton(withTitle: "放弃修改")
            discard.hasDestructiveAction = true
            if session.canSave {
                alert.addButton(withTitle: "继续编辑").keyEquivalent = "\u{1b}"
            } else {
                primary.keyEquivalent = "\u{1b}"
            }
            let canSave = session.canSave
            alert.beginSheetModal(for: window) { [weak self, weak session] response in
                Task { @MainActor in
                    guard let self, let session, self.session === session else { return }
                    if response == .alertSecondButtonReturn {
                        self.dismiss()
                    } else if response == .alertFirstButtonReturn, canSave {
                        session.save()
                        if !session.hasUnsavedChanges { self.dismiss() }
                    }
                }
            }
        } else {
            dismiss()
        }
    }

    func stopListening() { session?.stopListening() }

    func clearDialogueHistory(_ id: UUID) { session?.clearDialogueHistory(id) }

    func windowDidResignKey(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        stopListening()
        if window?.attachedSheet == nil { session?.hideActions() }
    }

    func windowDidMove(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        backdropMonitor.requestSample(minInterval: 0.24)
    }

    func windowDidResize(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        backdropMonitor.requestSample(minInterval: 0.24)
    }

    private func startBackdropMonitoring(for window: NSWindow) {
        backdropMonitor.start(
            target: { [weak self, weak window] in
                guard let self, !self.closing, let window, window.isVisible,
                      let screen = window.screen ?? NSScreen.main else { return nil }
                let rect = window.frame.intersection(screen.visibleFrame)
                guard !rect.isEmpty else { return nil }
                return PiriBackdropMonitor.Target(screenRect: rect, screen: screen)
            },
            currentStyle: { [weak self] in
                self?.backdrop?.style ?? .cuetDefault
            },
            onUpdate: { [weak self, weak window] style in
                guard let self, !self.closing, let backdrop = self.backdrop else { return }
                let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                window?.appearance = NSAppearance(named: style.isDark ? .darkAqua : .aqua)
                withAnimation(PiriBackdropStyle.transitionAnimation(reduceMotion: reduceMotion)) {
                    backdrop.style = style
                }
            }
        )
    }

    private func install(_ model: PiriAttachmentPreviewSession, in window: NSWindow, style: PiriBackdropStyle) {
        session = model
        let backdrop = self.backdrop ?? PiriAttachmentPreviewBackdrop(style: style)
        backdrop.style = style
        self.backdrop = backdrop
        window.title = "附件预览 — \(model.attachment.displayName)"
        window.appearance = NSAppearance(named: style.isDark ? .darkAqua : .aqua)
        let view = PiriAttachmentPreviewView(
            model: model,
            backdrop: backdrop,
            onClose: { [weak self] in self?.requestClose() },
            onExport: { [weak self, weak model] in model?.exportCopy(in: self?.window) },
            onQuote: { [weak self, weak model] in
                if model?.quoteSelection() == true {
                    self?.sourceWindow?.makeKeyAndOrderFront(nil)
                }
            }
        )
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        window.makeFirstResponder(nil)
    }

    private func dismiss() {
        guard let oldWindow = window, let oldSession = session, !closing else { return }
        closing = true
        backdropMonitor.stop()
        oldSession.stopActivity()
        oldSession.playCue(.panelCollapse, scale: 0.52)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduceMotion ? .easeOut(duration: 0.10) : .timingCurve(0.32, 0, 0.67, 0, duration: 0.15)) {
            oldSession.visibility = 0
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 105 : 155))
            let restoreSource = oldWindow.isKeyWindow && NSApp.isActive
            oldWindow.close()
            guard let self, window === oldWindow else { return }
            window = nil
            session = nil
            backdrop = nil
            closing = false
            if restoreSource, let sourceWindow, sourceWindow.isVisible { sourceWindow.makeKeyAndOrderFront(nil) }
        }
    }

    private static func placement(near parent: CGRect?, on screen: CGRect) -> CGRect {
        let width = min(584, max(360, screen.width - 28))
        let height = min(620, max(384, screen.height - 28))
        guard let parent else {
            return CGRect(x: screen.midX - width / 2, y: screen.midY - height / 2, width: width, height: height)
        }
        let right = parent.maxX + 14
        let left = parent.minX - width - 14
        let x = if right + width <= screen.maxX - 12 { right }
        else if left >= screen.minX + 12 { left }
        else { min(screen.maxX - width - 12, max(screen.minX + 12, parent.midX - width / 2)) }
        let y = min(screen.maxY - height - 12, max(screen.minY + 12, parent.midY - height / 2))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

private final class PiriAttachmentPreviewWindow: NSWindow {
    var onClose: (() -> Void)?
    var onCancel: (() -> Void)?
    weak var titleDragArea: NSView?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, event.window === self, attachedSheet == nil, isMovable,
           let titleDragArea, titleDragArea.window === self,
           titleDragArea.bounds.contains(titleDragArea.convert(event.locationInWindow, from: nil)) {
            if !NSApp.isActive { NSApp.activate() }
            if !isKeyWindow { makeKeyAndOrderFront(nil) }
            if event.clickCount == 2 {
                zoom(nil)
            } else {
                performDrag(with: event)
            }
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if modifiers == .command && event.charactersIgnoringModifiers == "w" {
            onClose?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override func performClose(_ sender: Any?) { onClose?() }
}

private struct PiriAttachmentPreviewDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) {}

    final class Marker: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? PiriAttachmentPreviewWindow)?.titleDragArea = self
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

@MainActor
private struct PiriAttachmentPreviewView: View {
    @ObservedObject var model: PiriAttachmentPreviewSession
    @ObservedObject var backdrop: PiriAttachmentPreviewBackdrop
    let onClose: () -> Void
    let onExport: () -> Void
    let onQuote: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var htmlModeNS

    @ViewState private var focusTrigger = 0
    @ViewState private var toolVisible = false
    @ViewState private var toolExpanded = false
    @ViewState private var selectionAnchor: CGPoint? = nil
    @ViewState private var selectionVoice = false
    @ViewState private var hoveredHeaderOrb = false
    @ViewState private var headerOrbTilt: CGPoint = .zero
    @ViewState private var hoveredAction: String? = nil
    @ViewState private var openedHTMLSource = false
    @ViewState private var htmlStatus: PiriLocalHTMLPreview.Status = .loading
    @ViewState private var htmlRevision = 0

    private let outerRadius: CGFloat = 28
    private let stageInset: CGFloat = 10
    private var stageRadius: CGFloat { outerRadius - stageInset }

    private var style: PiriBackdropStyle { backdrop.style }
    private var isDark: Bool { style.isDark }
    private var frosted: Bool { reduceTransparency || contrast == .increased || style.prefersFrosted }
    private var frostLevel: CGFloat { frosted ? 1 : 0 }
    private var palette: PiriChatPalette { PiriChatPalette(dark: isDark, frosted: frosted) }
    private var motion: Animation? {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.30, dampingFraction: 0.86)
    }
    private var microMotion: Animation? {
        reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.82)
    }
    private var hasSelection: Bool { !model.selectedText.isEmpty }
    private var hasImageRegion: Bool { model.imageRegion != nil }
    private var isCode: Bool { model.attachment.kind == .code || model.attachment.isHTML }
    private var isImage: Bool { model.previewKind == .image }

    var body: some View {
        let outline = RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
        let vis = model.visibility

        ZStack {
            PiriAdaptiveGlassSurface(
                style: style,
                cornerRadius: outerRadius,
                clearBorderOpacity: 1,
                hitTestFloor: true
            )

            attachmentStage
                .padding(.horizontal, stageInset)
                .padding(.bottom, stageInset)
                .safeAreaInset(edge: .top, spacing: 0) {
                    header
                }
                .clipShape(outline)
                .environment(\.colorScheme, style.colorScheme)
        }
        .environment(\.piriReplySoundCue) { cue, scale in
            model.playCue(cue, scale: scale)
        }
        .opacity(vis)
        .scaleEffect(reduceMotion ? 1 : 0.972 + 0.028 * vis, anchor: .center)
        .offset(y: reduceMotion ? 0 : (1 - vis) * 7)
        .animation(motion, value: model.notice)
        .animation(motion, value: model.hasUnsavedChanges)
        .onChange(of: model.imageRegion) { _, region in
            if region != nil {
                model.playCue(.orbTouch, scale: 0.58)
                if !toolVisible {
                    withAnimation(motion) {
                        toolVisible = true
                        toolExpanded = false
                    }
                }
            } else if isImage {
                dismissTool()
            }
        }
        .onChange(of: hasSelection) { _, selected in
            if !selected, selectionVoice {
                model.stopListening()
                selectionVoice = false
                if !toolExpanded { dismissTool() }
            }
        }
        .onChange(of: model.turns.last?.id) { _, id in
            if id != nil {
                withAnimation(motion) {
                    toolVisible = true
                    toolExpanded = true
                }
            } else if !hasSelection, !hasImageRegion {
                dismissTool()
            }
        }
        .onChange(of: model.actionRevealSerial, initial: true) { _, serial in
            guard serial > 0 else { return }
            withAnimation(motion) {
                toolVisible = true
                toolExpanded = true
            }
        }
        .onChange(of: model.actionDismissSerial) { _, _ in dismissCanvasTool() }
        .task(id: model.hasEditor || isImage ? "" : model.selectedText) {
            guard !model.hasEditor, !isImage, hasSelection else { return }
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            selectTextTool(at: nil)
        }
        .ignoresSafeArea()
        .task {
            await Task.yield()
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.86)) {
                model.visibility = 1
            }
        }
    }

    // MARK: - Apple Siri Liquid Glass Header

    private var header: some View {
        HStack(spacing: 8) {
            PiriAttachmentGlassCircleButton(
                symbol: "xmark",
                title: "关闭附件预览",
                isDark: isDark,
                frost: frostLevel,
                size: 30,
                symbolSize: 11.5,
                action: onClose
            )

            HStack(spacing: 7) {
                let kind = model.previewKind
                Image(systemName: kind == model.attachment.kind ? model.attachment.symbol : kind.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                Text(model.attachment.displayName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .piriLegibilityShadow(opacity: palette.textShadowOpacity * 0.65, radius: 1.4, y: 0.5)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.attachment.displayName)
                    .accessibilityAddTraits(.isHeader)

                if model.isEditable && model.hasUnsavedChanges {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 5, height: 5)
                        Text("未保存")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(.primary.opacity(isDark ? 0.10 : 0.065), in: Capsule(style: .continuous))
                    .fixedSize()
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.86)))
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { PiriAttachmentPreviewDragArea().accessibilityHidden(true) }

            if model.hasHTMLPreview {
                htmlModePill
            }

            HStack(spacing: 2) {
                if model.showsHTMLPage {
                    PiriAttachmentToolbarItem(
                        symbol: "arrow.clockwise",
                        title: "重新载入网页",
                        isDark: isDark,
                        action: reloadHTML
                    )
                }

                if model.isEditable {
                    PiriAttachmentToolbarItem(
                        symbol: "tray.and.arrow.down",
                        title: model.hasUnsavedChanges ? "保存修改（⌘S）" : "无未保存修改",
                        isDark: isDark,
                        emphasized: model.hasUnsavedChanges,
                        disabled: !model.hasUnsavedChanges
                    ) {
                        withCommittedText(model.save)
                    }
                    .keyboardShortcut("s", modifiers: [.command])
                }

                PiriAttachmentToolbarItem(
                    symbol: "square.and.arrow.up",
                    title: "存储附件副本",
                    isDark: isDark,
                    action: onExport
                )
            }
            .padding(3)
            .piriWorkspaceFloatingLens(in: Capsule(style: .continuous), isDark: isDark, frost: frostLevel, interactive: false)

            if !isImage, model.canRequest {
                headerOrb
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
        .padding(.top, 4)
    }

    private var htmlModePill: some View {
        HStack(spacing: 2) {
            htmlModeSegment(.page, symbol: "eye", title: "网页预览")
            htmlModeSegment(.source, symbol: "chevron.left.forwardslash.chevron.right", title: "查看源码")
        }
        .padding(3)
        .piriWorkspaceFloatingLens(in: Capsule(style: .continuous), isDark: isDark, frost: frostLevel, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("HTML 显示方式")
    }

    private func htmlModeSegment(_ mode: PiriAttachmentPreviewSession.HTMLMode, symbol: String, title: String) -> some View {
        let active = model.htmlMode == mode
        let hovered = hoveredAction == "html-\(mode)"
        return Button {
            selectHTMLMode(mode)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.primary : (hovered ? Color.primary.opacity(0.86) : Color.secondary))
                .frame(width: 28, height: 24)
                .background {
                    if active {
                        Capsule(style: .continuous)
                            .fill(.primary.opacity(isDark ? 0.16 : 0.11))
                            .matchedGeometryEffect(id: "htmlModeThumb", in: htmlModeNS)
                    } else if hovered {
                        Capsule(style: .continuous)
                            .fill(.primary.opacity(0.06))
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.90))
        .onHover { over in
            withAnimation(microMotion) {
                hoveredAction = over ? "html-\(mode)" : (hoveredAction == "html-\(mode)" ? nil : hoveredAction)
            }
        }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var headerOrb: some View {
        let label = model.isEditable ? "Plaude 编辑" : "Plaude 提问"
        return Button(action: openInstruction) {
            SiriOrb(
                mood: .resting,
                softGlow: PiriSettings.shared.orbGlowEnabled,
                staticLevel: 0.22,
                size: 26,
                pointerTilt: headerOrbTilt,
                paused: toolVisible,
                hasGlassBacking: true
            )
            .frame(width: 26, height: 26)
            .scaleEffect(!reduceMotion && hoveredHeaderOrb ? 1.06 : 1)
            .frame(width: 30, height: 30)
            .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.88))
        .piriWorkspaceFloatingLens(
            in: Circle(),
            isDark: isDark,
            frost: frostLevel,
            hovered: hoveredHeaderOrb,
            interactive: true
        )
        .help(label)
        .accessibilityLabel(label)
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let location):
                if !hoveredHeaderOrb {
                    hoveredHeaderOrb = true
                    model.playCue(.orbHover, scale: 0.62)
                }
                headerOrbTilt = CGPoint(
                    x: min(1, max(-1, (location.x / 30 - 0.5) * 2)),
                    y: min(1, max(-1, (location.y / 30 - 0.5) * 2))
                )
            case .ended:
                hoveredHeaderOrb = false
                headerOrbTilt = .zero
            }
        }
        .opacity(toolVisible ? 0 : 1)
        .scaleEffect(toolVisible ? 0.78 : 1)
        .allowsHitTesting(!toolVisible)
        .accessibilityHidden(toolVisible)
        .animation(motion, value: toolVisible)
    }

    // MARK: - Concentric Preview Stage + Isolated Floating Tool Layer

    private var attachmentStage: some View {
        preview
            .overlay {
                if toolVisible {
                    PiriAttachmentFloatingToolHost(
                        model: model,
                        palette: palette,
                        isDark: isDark,
                        frostLevel: frostLevel,
                        isImage: isImage,
                        selectionAnchor: selectionAnchor,
                        toolExpanded: $toolExpanded,
                        focusTrigger: $focusTrigger,
                        onOpenInstruction: openInstruction,
                        onQuote: onQuote,
                        onSubmit: submitAction,
                        onApplyResult: { id in withCommittedText { model.applyResult(id) } },
                        onDismiss: dismissCanvasTool
                    )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .opacity
                                    .combined(with: .scale(scale: 0.94, anchor: .center))
                                    .combined(with: .offset(y: 4)),
                                removal: .opacity
                                    .combined(with: .scale(scale: 0.96, anchor: .center))
                            )
                    )
                }
            }
            .overlay(alignment: .bottom) {
                if !toolVisible, let notice = model.notice {
                    floatingNoticePill(notice)
                        .padding(.bottom, isImage ? 54 : 12)
                        .padding(.horizontal, 16)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .opacity
                                    .combined(with: .move(edge: .bottom))
                                    .combined(with: .scale(scale: 0.94))
                        )
                }
            }
    }

    private func floatingNoticePill(_ message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.9))
                .lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .piriWorkspaceFloatingLens(in: Capsule(style: .continuous), isDark: isDark, frost: frostLevel, interactive: false)
        .allowsHitTesting(false)
    }

    private var preview: some View {
        let shape = RoundedRectangle(cornerRadius: stageRadius, style: .continuous)
        let canvasFill: Color = if model.showsHTMLPage {
            .clear
        } else if model.hasEditor {
            isDark
                ? Color.black.opacity(frosted ? 0.28 : 0.22)
                : Color.white.opacity(frosted ? 0.58 : 0.46)
        } else {
            isDark ? Color.black.opacity(0.18) : Color.black.opacity(0.03)
        }

        return Group {
            if model.hasHTMLPreview {
                htmlPreview
            } else if model.hasEditor {
                textPreview
            } else {
                PiriAttachmentMediaPreview(
                    url: model.url,
                    kind: model.previewKind,
                    image: model.image,
                    isDark: isDark,
                    frostLevel: frostLevel,
                    imageSelection: Binding(
                        get: { model.imageRegion },
                        set: { model.setImageSelection($0) }
                    ),
                    captureSelection: model.setMediaSelection
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvasFill)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    colors: isDark
                        ? [Color.white.opacity(0.16), Color.white.opacity(0.05)]
                        : [Color.white.opacity(0.68), Color.black.opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.65
            )
            .allowsHitTesting(false)
        }
    }

    private var htmlPreview: some View {
        ZStack {
            if openedHTMLSource || !model.showsHTMLPage {
                textPreview
                    .opacity(model.showsHTMLPage ? 0 : 1)
                    .allowsHitTesting(!model.showsHTMLPage)
                    .accessibilityHidden(model.showsHTMLPage)
            }
            if model.showsHTMLPage {
                PiriLocalHTMLPreview(
                    html: model.documentText,
                    assetsRoot: model.htmlAssetsRoot,
                    revision: htmlRevision,
                    status: $htmlStatus
                )
                .accessibilityLabel("网页预览")

                if htmlStatus == .loading {
                    CuetSpinner(size: 16, lineWidth: 1.8)
                        .accessibilityLabel("正在载入网页")
                        .allowsHitTesting(false)
                } else if htmlStatus == .failed {
                    ContentUnavailableView {
                        Label("网页无法载入", systemImage: "exclamationmark.circle")
                    } actions: {
                        Button(action: reloadHTML) {
                            Text("重新载入")
                                .font(CuetFont.sans(12, weight: .semibold))
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                        }
                        .buttonStyle(CuetPillButtonStyle(primary: true))
                        Button { selectHTMLMode(.source) } label: {
                            Text("查看源码")
                                .font(CuetFont.sans(12, weight: .medium))
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                        }
                        .buttonStyle(CuetPillButtonStyle(primary: false))
                    }
                    .background(.background)
                }
            }
        }
    }

    private var textPreview: some View {
        PiriAttachmentTextPreview(
            text: $model.documentText,
            selection: $model.selection,
            editable: model.isEditable,
            monospaced: isCode,
            wrapsLines: !model.attachment.isHTML,
            onSelectionStarted: selectionStarted,
            onSelectionSettled: selectTextTool
        )
        .accessibilityLabel(model.attachment.isHTML ? "HTML 源码" : "附件正文")
    }

    private func selectHTMLMode(_ mode: PiriAttachmentPreviewSession.HTMLMode) {
        guard mode != model.htmlMode else { return }
        withCommittedText {
            if mode == .source { openedHTMLSource = true }
            if mode == .page { htmlStatus = .loading }
            NSApp.keyWindow?.makeFirstResponder(nil)
            model.playCue(.modeSwitch, scale: 0.52)
            withAnimation(motion) {
                model.htmlMode = mode
            }
        }
    }

    private func reloadHTML() {
        model.playCue(.messageTap, scale: 0.50)
        htmlStatus = .loading
        htmlRevision += 1
    }

    private func submitAction() {
        withCommittedText(model.submit)
    }

    private func openInstruction() {
        if model.isListening { model.stopListening() }
        selectionVoice = false
        if model.isEditable, model.showsHTMLPage { selectHTMLMode(.source) }
        if !toolVisible || !toolExpanded {
            model.playCue(.panelExpand, scale: 0.56)
        }
        withAnimation(motion) {
            toolVisible = true
            toolExpanded = true
        }
        focusTrigger += 1
    }

    private func dismissTool() {
        model.stopListening()
        selectionVoice = false
        withAnimation(motion) {
            toolVisible = false
            toolExpanded = false
            selectionAnchor = nil
        }
    }

    private func dismissCanvasTool() {
        guard toolVisible else { return }
        model.playCue(.panelCollapse, scale: 0.48)
        if isImage { model.setImageSelection(nil) }
        dismissTool()
    }

    private func selectionStarted() {
        guard selectionVoice else { return }
        model.stopListening()
        selectionVoice = false
    }

    private func selectTextTool(at anchor: CGPoint?) {
        guard hasSelection else {
            if toolVisible { dismissTool() }
            selectionAnchor = anchor
            return
        }
        let wasVisible = toolVisible
        withAnimation(motion) {
            selectionAnchor = anchor
            toolVisible = true
        }
        if model.canUseEditScope(.selection) { model.setEditScope(.selection) }
        if !model.isGenerating, !model.isListening {
            selectionVoice = true
            model.toggleListening()
        } else if !wasVisible {
            model.playCue(.messageAppear, scale: 0.54)
        }
    }

    private func withCommittedText(_ action: () -> Void) {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.hasMarkedText() {
            model.showNotice("请先确认输入法正在输入的文字。")
        } else {
            action()
        }
    }
}

// MARK: - Isolated 120fps Draggable Floating Liquid Glass Tool & Reply Card

/// Isolated overlay host so dragging translates via pure GPU `.offset` without re-rendering
/// the document editor, image canvas, or window header on every mouse pixel.
@MainActor
private struct PiriAttachmentFloatingToolHost: View {
    @ObservedObject var model: PiriAttachmentPreviewSession
    let palette: PiriChatPalette
    let isDark: Bool
    let frostLevel: CGFloat
    let isImage: Bool
    let selectionAnchor: CGPoint?
    @Binding var toolExpanded: Bool
    @Binding var focusTrigger: Int
    let onOpenInstruction: () -> Void
    let onQuote: () -> Void
    let onSubmit: () -> Void
    let onApplyResult: (UUID) -> Void
    let onDismiss: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var scopeNS

    @ViewState private var composerHeight = PiriComposerTextView.minHeight
    @ViewState private var toolOrigin: CGPoint? = nil
    @ViewState private var liveDragOffset: CGSize = .zero
    @ViewState private var isDragging = false
    @ViewState private var toolFrame = CGRect.null
    @ViewState private var canvasSize = CGSize.zero
    @ViewState private var hoveredAction: String? = nil
    @ViewState private var orbTilt: CGPoint = .zero
    @ViewState private var hoveringOrb = false
    @ViewState private var reviewedTurnID: UUID? = nil

    private nonisolated static let toolCoordinateSpace = "attachmentToolCanvas"

    private var hasSelection: Bool { !model.selectedText.isEmpty }
    private var hasImageRegion: Bool { model.imageRegion != nil }
    private var hasResults: Bool { !model.turns.isEmpty }
    private var activeTurnIndex: Int? {
        guard !model.turns.isEmpty else { return nil }
        return reviewedTurnID.flatMap { id in model.turns.firstIndex { $0.id == id } }
            ?? model.turns.indices.last
    }
    private var activeTurn: PiriAttachmentPreviewSession.Turn? {
        activeTurnIndex.map { model.turns[$0] }
    }
    private var orbMood: SiriOrb.Mood {
        if model.isGenerating { return .thinking }
        if model.isListening { return model.liveSpeech.isEmpty ? .waiting : .listening }
        return .resting
    }
    private var motion: Animation? {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.30, dampingFraction: 0.86)
    }
    private var microMotion: Animation? {
        reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.82)
    }

    var body: some View {
        PiriAttachmentToolPlacement(
            anchor: selectionAnchor,
            preferredOrigin: toolOrigin,
            expanded: toolExpanded,
            image: isImage
        ) {
            toolSurface
                .offset(x: liveDragOffset.width, y: liveDragOffset.height)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { canvasSize = $0 }
        .background {
            if !model.hasEditor || model.showsHTMLPage {
                PiriAttachmentCanvasClick(
                    protectsImageSelection: isImage && hasImageRegion,
                    shouldDismiss: { point, size in
                        guard !isDragging, !toolFrame.isEmpty else { return false }
                        let liveRect = toolFrame.offsetBy(dx: liveDragOffset.width, dy: liveDragOffset.height)
                        return !liveRect.contains(point) && (!isImage || point.y < size.height - 52)
                    },
                    onDismiss: onDismiss
                )
            }
        }
        .coordinateSpace(name: Self.toolCoordinateSpace)
        .onChange(of: model.turns.last?.id) { _, _ in
            reviewedTurnID = nil
        }
    }

    private var toolSurface: some View {
        let cornerRadius: CGFloat = 20
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        return actionContents
            .padding(.horizontal, toolExpanded ? 12 : 6)
            .padding(.vertical, toolExpanded ? 10 : 6)
            .background {
                if reduceTransparency {
                    shape.fill(Color(white: isDark ? 0.14 : 0.96))
                } else {
                    // Pure native macOS within-window Liquid Glass: optically refracts the document/image
                    // directly behind the card with hardware-accelerated elevation and zero nested NSVisualEffectView stall.
                    Color.clear
                        .piriPaper(in: shape)
                        
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: isDark
                            ? [Color.white.opacity(0.24), Color.white.opacity(0.07)]
                            : [Color.white.opacity(0.86), Color.black.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.65
                )
                .allowsHitTesting(false)
            }
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .named(Self.toolCoordinateSpace))
            } action: { rect in
                if !isDragging {
                    toolFrame = rect
                }
            }
            .animation(isDragging ? nil : motion, value: toolExpanded)
            .animation(isDragging ? nil : motion, value: hasResults)
    }

    private var actionContents: some View {
        VStack(alignment: .leading, spacing: toolExpanded ? 9 : 0) {
            actionToolbar

            if toolExpanded {
                VStack(alignment: .leading, spacing: 9) {
                    if hasResults, let index = activeTurnIndex {
                        PiriAttachmentActionResult(
                            model: model,
                            turnIndex: index,
                            palette: palette,
                            onApply: onApplyResult
                        )
                        .layoutPriority(1)
                    }

                    if let notice = model.notice {
                        HStack(spacing: 5) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 10.5, weight: .medium))
                            Text(notice)
                                .font(.system(size: 11.5))
                                .lineLimit(2)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 2)
                    }

                    if !isImage || hasImageRegion {
                        if hasResults {
                            Rectangle()
                                .fill(.primary.opacity(isDark ? 0.10 : 0.08))
                                .frame(height: 0.5)
                        }

                        if model.hasEditor {
                            scopePicker
                        }
                        instructionField
                    }
                }
                .transition(
                    reduceMotion
                        ? .opacity
                        : .asymmetric(
                            insertion: .opacity
                                .combined(with: .offset(y: -4))
                                .combined(with: .scale(scale: 0.98, anchor: .top)),
                            removal: .opacity
                        )
                )
            }
        }
    }

    private var actionToolbar: some View {
        let primaryLabel = isImage || !model.isEditable ? "提问" : "Plaude 编辑"
        let primaryHovered = hoveredAction == "primary"

        return HStack(spacing: 5) {
            selectionOrb

            if toolExpanded {
                if hasResults, let scope = activeTurn?.scopeLabel {
                    Text(scope)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 21)
                        .background(.primary.opacity(isDark ? 0.11 : 0.065), in: Capsule(style: .continuous))
                        .lineLimit(1)
                } else {
                    Text(model.isListening ? "正在聆听…" : primaryLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .contentTransition(.opacity)
                        .padding(.leading, 2)
                }

                toolDragHandle(expanded: true)

                if hasResults, model.turns.count > 1, let index = activeTurnIndex {
                    HStack(spacing: 1) {
                        PiriMessageIconButton(symbol: "chevron.left", title: "上一项操作") {
                            reviewTurn(index - 1)
                        }
                        .disabled(index == 0)
                        .opacity(index == 0 ? 0.35 : 1)

                        Text("\(index + 1)/\(model.turns.count)")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .frame(minWidth: 22)

                        PiriMessageIconButton(symbol: "chevron.right", title: "下一项操作") {
                            reviewTurn(index + 1)
                        }
                        .disabled(index == model.turns.count - 1)
                        .opacity(index == model.turns.count - 1 ? 0.35 : 1)
                    }
                }
            } else {
                Button(action: onOpenInstruction) {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(primaryHovered ? Color.primary : Color.secondary)
                        Text(primaryLabel)
                            .font(.system(size: 12.5, weight: .medium))
                            .fixedSize()
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background {
                        Capsule(style: .continuous)
                            .fill(.primary.opacity(primaryHovered ? 0.105 : 0))
                        if primaryHovered {
                            Capsule(style: .continuous)
                                .strokeBorder(.primary.opacity(isDark ? 0.14 : 0.09), lineWidth: 0.5)
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
                .onHover { over in
                    withAnimation(microMotion) {
                        hoveredAction = over ? "primary" : (hoveredAction == "primary" ? nil : hoveredAction)
                    }
                }
                .help("输入指令")
                .disabled(isImage && !hasImageRegion)

                toolDragHandle(expanded: false)
            }

            if hasSelection && (!toolExpanded || !hasResults) {
                PiriReplyCopyButton(text: model.selectedText, label: "复制选中文字")
                PiriMessageIconButton(symbol: "quote.bubble", title: "引用到对话", action: onQuote)
            }

            PiriMessageIconButton(symbol: "xmark", title: "收起操作", action: onDismiss)
        }
        .frame(height: 28)
    }

    private func reviewTurn(_ index: Int) {
        guard model.turns.indices.contains(index) else { return }
        model.playCue(.settingTick, scale: 0.54)
        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
            reviewedTurnID = model.turns[index].id
        }
    }

    private func toolDragHandle(expanded: Bool) -> some View {
        let hovered = hoveredAction == "toolDrag"
        return PiriAttachmentToolDragHandle { translation in
            guard let translation else {
                if isDragging, !toolFrame.isEmpty {
                    let inset: CGFloat = isImage ? 12 : 10
                    let bottomInset: CGFloat = isImage ? 54 : inset
                    let rawX = toolFrame.origin.x + liveDragOffset.width
                    let rawY = toolFrame.origin.y + liveDragOffset.height
                    let clampedX = canvasSize.width > 0
                        ? min(max(inset, rawX), max(inset, canvasSize.width - toolFrame.width - inset))
                        : rawX
                    let clampedY = canvasSize.height > 0
                        ? min(max(inset, rawY), max(inset, canvasSize.height - toolFrame.height - bottomInset))
                        : rawY
                    withTransaction(Transaction(animation: nil)) {
                        toolOrigin = CGPoint(x: clampedX, y: clampedY)
                        liveDragOffset = .zero
                        isDragging = false
                    }
                } else {
                    isDragging = false
                    liveDragOffset = .zero
                }
                return
            }

            // Pure GPU translation during active drag: zero layout relayout, zero parent re-render.
            let clamped = clampedDragOffset(translation)
            withTransaction(Transaction(animation: nil)) {
                isDragging = true
                liveDragOffset = clamped
            }
        }
        .frame(minWidth: expanded ? 24 : 12, maxWidth: expanded ? .infinity : 16)
        .frame(height: 28)
        .overlay {
            if expanded {
                Capsule(style: .continuous)
                    .fill(.primary.opacity(hovered || isDragging ? 0.34 : 0.15))
                    .frame(width: 26, height: 3)
                    .allowsHitTesting(false)
            } else {
                Capsule(style: .continuous)
                    .fill(.primary.opacity(hovered || isDragging ? 0.34 : 0.16))
                    .frame(width: 2.5, height: 11)
                    .allowsHitTesting(false)
            }
        }
        .onHover { over in
            withAnimation(microMotion) {
                hoveredAction = over ? "toolDrag" : (hoveredAction == "toolDrag" ? nil : hoveredAction)
            }
        }
        .help("拖动工具条")
        .accessibilityHidden(true)
    }

    private func clampedDragOffset(_ proposed: CGSize) -> CGSize {
        guard !toolFrame.isEmpty, canvasSize.width > 0, canvasSize.height > 0 else { return proposed }
        let inset: CGFloat = isImage ? 12 : 10
        let bottomInset: CGFloat = isImage ? 54 : inset
        let minDX = inset - toolFrame.minX
        let maxDX = max(minDX, canvasSize.width - inset - toolFrame.maxX)
        let minDY = inset - toolFrame.minY
        let maxDY = max(minDY, canvasSize.height - bottomInset - toolFrame.maxY)
        return CGSize(
            width: min(max(proposed.width, minDX), maxDX),
            height: min(max(proposed.height, minDY), maxDY)
        )
    }

    private var selectionOrb: some View {
        let label = model.isGenerating ? "停止生成"
            : (model.isListening ? "暂停语音聆听" : "对当前范围语音提问")
        let diameter: CGFloat = toolExpanded ? 26 : 28
        return Button {
            if model.isGenerating { model.stopGenerating() }
            else if !isImage || hasImageRegion { model.toggleListening() }
        } label: {
            SiriOrb(
                mood: orbMood,
                softGlow: PiriSettings.shared.orbGlowEnabled,
                staticLevel: 0.24,
                size: diameter,
                pointerTilt: orbTilt,
                paused: false,
                hasGlassBacking: true
            )
            .frame(width: diameter, height: diameter)
            .scaleEffect(!reduceMotion && hoveringOrb ? 1.06 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.88))
        .help(label)
        .accessibilityLabel(label)
        .disabled(isImage && !hasImageRegion && !model.isGenerating)
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let location):
                if !hoveringOrb {
                    hoveringOrb = true
                    model.playCue(.orbHover, scale: 0.62)
                }
                orbTilt = CGPoint(
                    x: min(1, max(-1, (location.x / diameter - 0.5) * 2)),
                    y: min(1, max(-1, (location.y / diameter - 0.5) * 2))
                )
            case .ended:
                hoveringOrb = false
                orbTilt = .zero
            }
        }
    }

    private var scopePicker: some View {
        HStack(spacing: 2) {
            scopeButton("选中文字", scope: .selection)
            scopeButton("全文", scope: .wholeDocument)
            if model.isEditable {
                scopeButton("光标插入", scope: .insertion)
            }
        }
        .padding(2.5)
        .background(.primary.opacity(isDark ? 0.08 : 0.055), in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(.primary.opacity(isDark ? 0.10 : 0.065), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82), value: model.editScope)
    }

    private func scopeButton(_ title: String, scope: PiriAttachmentPreviewSession.EditScope) -> some View {
        let selected = model.editScope == scope
        let available = model.canUseEditScope(scope)
        return Button {
            if model.editScope != scope { model.playCue(.settingTick, scale: 0.56) }
            model.setEditScope(scope)
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Color.primary : Color.secondary)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background {
                    if selected {
                        Capsule(style: .continuous)
                            .fill(isDark ? Color.white.opacity(0.16) : Color.white.opacity(0.84))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(.primary.opacity(isDark ? 0.16 : 0.08), lineWidth: 0.5)
                            }
                            .matchedGeometryEffect(id: "scopeActivePill", in: scopeNS)
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
        .disabled(!available || model.isListening)
        .opacity(available ? 1 : 0.38)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var instructionField: some View {
        let canSend = model.canRequest && !model.isListening
            && !model.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let placeholder: String = if hasResults {
            model.isEditable ? "继续追问或修改…" : "继续追问…"
        } else {
            model.isEditable ? "让 Cuet 修改或解释…" : "向 Cuet 提问…"
        }

        return HStack(alignment: .bottom, spacing: 6) {
            Group {
                if model.isListening {
                    HStack(spacing: 7) {
                        Image(systemName: "waveform")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.assistantClay)
                            .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
                        Text(model.liveSpeech.isEmpty ? "请说出你的要求…" : model.liveSpeech)
                            .font(.system(size: 13))
                            .foregroundStyle(model.liveSpeech.isEmpty ? .secondary : .primary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 5)
                    .padding(.vertical, 5)
                } else {
                    PiriComposerTextView(
                        text: $model.instruction,
                        measuredHeight: $composerHeight,
                        placeholder: placeholder,
                        isDark: isDark,
                        focusTrigger: focusTrigger,
                        acceptsAttachments: false,
                        onSubmit: onSubmit,
                        onPasteAttachment: { false },
                        onDropURLs: { _ in },
                        onDropImage: { _ in }
                    )
                    .frame(height: min(64, composerHeight))
                    .accessibilityLabel("附件操作指令")
                }
            }

            if model.isGenerating {
                PiriWorkspaceComposerAction(kind: .stop, isDark: isDark, action: model.stopGenerating)
            } else {
                PiriWorkspaceComposerAction(kind: .send, isDark: isDark, action: onSubmit)
                    .disabled(!canSend)
                    .opacity(canSend ? 1 : 0.36)
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .padding(.vertical, 5)
        .background(.primary.opacity(isDark ? 0.08 : 0.055), in: shape)
        .overlay {
            shape.strokeBorder(.primary.opacity(isDark ? 0.13 : 0.08), lineWidth: 0.55)
                .allowsHitTesting(false)
        }
        .animation(motion, value: model.isListening)
    }
}

// MARK: - Header Glass Controls (Harmonized with PiriWorkspaceWindow)

private struct PiriAttachmentGlassCircleButton: View {
    let symbol: String
    let title: String
    let isDark: Bool
    let frost: CGFloat
    var size: CGFloat = 30
    var symbolSize: CGFloat = 11.5
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: .semibold))
                .foregroundStyle(hovered ? .primary : .secondary)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.90))
        .piriWorkspaceFloatingLens(in: Circle(), isDark: isDark, frost: frost, hovered: hovered, interactive: true)
        .onHover { over in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { hovered = over }
        }
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct PiriAttachmentToolbarItem: View {
    let symbol: String
    let title: String
    let isDark: Bool
    var emphasized = false
    var disabled = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: emphasized ? .semibold : .medium))
                .foregroundStyle(
                    disabled
                        ? Color.secondary.opacity(0.45)
                        : (emphasized ? Color.assistantClay : (hovered ? Color.primary : Color.secondary))
                )
                .frame(width: 28, height: 24)
                .background {
                    if hovered && !disabled {
                        Capsule(style: .continuous)
                            .fill(.primary.opacity(isDark ? 0.12 : 0.08))
                    } else if emphasized && !disabled {
                        Capsule(style: .continuous)
                            .fill(Color.assistantClay.opacity(isDark ? 0.18 : 0.12))
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.90))
        .disabled(disabled)
        .onHover { over in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { hovered = over }
        }
        .help(title)
        .accessibilityLabel(title)
    }
}

// MARK: - Tool Placement Layout

private struct PiriAttachmentToolPlacement: Layout {
    let anchor: CGPoint?
    let preferredOrigin: CGPoint?
    let expanded: Bool
    let image: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let tool = subviews.first, bounds.width > 20, bounds.height > 20 else { return }
        let inset: CGFloat = image ? 12 : 10
        let bottomInset: CGFloat = image ? 54 : inset
        let availableHeight = bounds.height - inset - bottomInset
        guard availableHeight > 0, bounds.width > 2 * inset else { return }
        let maximumWidth: CGFloat = image ? (expanded ? 372 : 196) : (expanded ? 368 : 258)
        let maximumHeight = image ? min(306, max(56, availableHeight * 0.68)) : 368
        let limit = ProposedViewSize(
            width: min(maximumWidth, bounds.width - 2 * inset),
            height: min(maximumHeight, availableHeight)
        )
        let size = tool.sizeThatFits(limit)
        let width = min(size.width, limit.width ?? size.width)
        let height = min(size.height, limit.height ?? size.height)
        let defaultX = image ? (bounds.width - width) / 2 : (anchor.map { $0.x * bounds.width - width * 0.35 } ?? inset)
        let desiredX = bounds.minX + (preferredOrigin?.x ?? defaultX)
        let anchorY = bounds.minY + (anchor.map { $0.y * bounds.height } ?? 0)
        let below = anchorY + 10
        let anchoredY = below + height <= bounds.maxY - inset ? below : anchorY - height - 26
        let defaultY = image ? bounds.maxY - bottomInset - height : anchoredY
        let desiredY = preferredOrigin.map { bounds.minY + $0.y } ?? defaultY
        let x = min(max(bounds.minX + inset, desiredX), bounds.maxX - width - inset)
        let y = min(max(bounds.minY + inset, desiredY), bounds.maxY - height - bottomInset)
        tool.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
    }
}

// MARK: - Refined Document / Code Editor

private struct PiriAttachmentTextPreview: NSViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    let editable: Bool
    let monospaced: Bool
    let wrapsLines: Bool
    let onSelectionStarted: () -> Void
    let onSelectionSettled: (CGPoint?) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = PiriAttachmentEditorTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        guard let editor = scroll.documentView as? PiriAttachmentEditorTextView else { return scroll }
        editor.delegate = context.coordinator
        editor.selectionDidStart = { [weak coordinator = context.coordinator] in coordinator?.parent.onSelectionStarted() }
        editor.selectionDidSettle = { [weak coordinator = context.coordinator] editor in
            coordinator?.settleSelection(in: editor)
        }
        editor.isRichText = false
        editor.allowsUndo = editable
        editor.isEditable = editable
        editor.isSelectable = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.drawsBackground = false
        editor.textContainerInset = NSSize(width: 16, height: 14)

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = monospaced ? 1.28 : 1.34
        editor.defaultParagraphStyle = paragraph
        let font: NSFont = monospaced ? .monospacedSystemFont(ofSize: 12.5, weight: .regular) : .systemFont(ofSize: 14)
        editor.font = font
        editor.typingAttributes = [
            .font: font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        editor.textColor = .labelColor
        editor.insertionPointColor = .labelColor
        if !wrapsLines {
            scroll.hasHorizontalScroller = true
            editor.isHorizontallyResizable = true
            let maximum = CGFloat.greatestFiniteMagnitude
            editor.maxSize = NSSize(width: maximum, height: maximum)
            editor.textContainer?.widthTracksTextView = false
            editor.textContainer?.containerSize = editor.maxSize
        }
        editor.string = text
        context.coordinator.lastSyncedText = text
        if let storage = editor.textStorage, storage.length > 0 {
            storage.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: storage.length))
        }
        editor.setAccessibilityLabel("附件正文")
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let editor = scroll.documentView as? NSTextView, !editor.hasMarkedText() else { return }
        coordinator.isSynchronizing = true
        defer { coordinator.isSynchronizing = false }
        // O(1) fast-path: skip full-document diffing when SwiftUI re-renders unrelated sibling state.
        if coordinator.lastSyncedText != text {
            if !editor.string.utf8.elementsEqual(text.utf8) {
                let source = editor.string
                var prefix = 0
                for (old, new) in zip(source, text) {
                    guard String(old).utf8.elementsEqual(String(new).utf8) else { break }
                    prefix += 1
                }
                let oldRemaining = source.dropFirst(prefix)
                let newRemaining = text.dropFirst(prefix)
                var suffix = 0
                for (old, new) in zip(oldRemaining.reversed(), newRemaining.reversed()) {
                    guard String(old).utf8.elementsEqual(String(new).utf8) else { break }
                    suffix += 1
                }
                let start = source.index(source.startIndex, offsetBy: prefix)
                let end = source.index(source.endIndex, offsetBy: -suffix)
                let range = NSRange(start..<end, in: source)
                editor.insertText(String(newRemaining.dropLast(suffix)), replacementRange: range)
            }
            coordinator.lastSyncedText = text
        }
        if editor.selectedRange() != selection, PiriAttachmentEditing.textRange(selection, in: editor.string) != nil {
            editor.setSelectedRange(selection)
            editor.scrollRangeToVisible(selection)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PiriAttachmentTextPreview
        var isSynchronizing = false
        var lastSyncedText = ""

        init(parent: PiriAttachmentTextPreview) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard !isSynchronizing, let editor = notification.object as? NSTextView else { return }
            let updated = editor.string
            lastSyncedText = updated
            parent.text = updated
            parent.selection = editor.selectedRange()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isSynchronizing, let editor = notification.object as? NSTextView else { return }
            parent.selection = editor.selectedRange()
        }

        func settleSelection(in editor: NSTextView) {
            let range = editor.selectedRange()
            parent.selection = range
            guard let window = editor.window, let clip = editor.enclosingScrollView?.contentView else {
                parent.onSelectionSettled(nil)
                return
            }
            let viewport = clip.convert(clip.bounds, to: nil)
            guard viewport.width > 0, viewport.height > 0 else { return }
            let caret = NSRange(location: NSMaxRange(range), length: 0)
            let rect = window.convertFromScreen(editor.firstRect(forCharacterRange: caret, actualRange: nil))
            let normalized = CGPoint(
                x: min(1, max(0, (rect.minX - viewport.minX) / viewport.width)),
                y: min(1, max(0, (viewport.maxY - rect.minY) / viewport.height))
            )
            parent.onSelectionSettled(normalized)
        }
    }
}

private final class PiriAttachmentEditorTextView: NSTextView {
    var selectionDidStart: (() -> Void)?
    var selectionDidSettle: ((NSTextView) -> Void)?

    override func mouseDown(with event: NSEvent) {
        selectionDidStart?()
        super.mouseDown(with: event)
        selectionDidSettle?(self)
    }
}

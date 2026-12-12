import SwiftUI
import AppKit
import PiKit

/// A stable editor with separate session and action rows. Optional reply/file/
/// confirmation content scrolls inside a bounded viewport; it cannot squeeze
/// the controls or change the native panel's width.
@MainActor struct ClawdConversationComposer: View {
    @ObservedObject var companion: DesktopClawdController
    @ObservedObject var model: ClawdBubbleModel
    @ObservedObject var voice: VoiceInput
    @ViewState private var editorHeight: CGFloat = 24
    @ViewState private var inputEdges=ClawdTextEdges()
    @ViewState private var contextOffset:CGFloat=0
    @StateObject private var pages=ClawdReplyPages()
    private var m: ClawdSurfaceMetrics { model.metrics }
    private var row: ClawdConversation? { companion.selectedConversation }
    private var target: String {
        guard let row, row.id != "__draft__", row.id != ClawdConversation.newChatID, row.title != "New chat" else { return label("新对话") }
        return row.title
    }
    private var primaryMode: ComposerPrimaryMode {
        .resolve(running:row?.running == true,text:companion.quickDraft,dictating:voice.active,
                 answering:row?.questionRequest != nil || row?.permissions.isEmpty == false)
    }
    private var primaryLabel: String {
        switch primaryMode {
        case .stop: "停止生成"
        case .send: "发送快捷消息"
        case .call: companion.inCall ? "返回通话" : "语音通话"
        }
    }
    private var primaryEnabled: Bool {
        switch primaryMode {
        case .stop: companion.canStopQuickReply
        case .send: companion.canSubmit
        case .call: !voice.active && !companion.quickSubmitting
        }
    }
    private var notice: String? {
        if let error=companion.quickError { return label(error) }
        if let error=voice.error { return label(error) }
        if !voice.active && !companion.store.isConnected { return label("尚未连接 Pi") }
        return nil
    }
    private var reply:ClawdBubbleContent? {
        guard let content=model.content,content.kind == .reply,content.session == row?.id else { return nil }
        return content
    }
    private var reading:Bool { model.readingReply }
    private var waiting:Bool { model.awaitingReply }
    private var files:[LocalArtifact] { row?.deliverables ?? [] }
    private var deliveryInset:CGFloat { files.isEmpty ? 0:(ClawdDeliveryCard.height(for:files)+6)*m.scale }
    private var maximumReadingHeight:CGFloat { m.maxHeight-(m.padding*2+m.tailHeight+6)-30*m.scale-deliveryInset }
    private var readingHeight:CGFloat {
        max(m.lineHeight*2,min(maximumReadingHeight,ClawdBubblePages.height(pages.text,size:m.font,width:m.textWidth)))
    }
    private func refreshPages() {
        guard reading,let row else { return }
        pages.update(row.reply,id:row.id+"|"+row.replyID,font:m.font,width:m.textWidth,height:maximumReadingHeight,files:files)
        model.replyHasPages=pages.hasNext || pages.hasPrevious
    }
    private func turnPage() {
        if pages.hasNext { model.controlSound(.select);pages.next() } else if row?.running != true { model.toggleReplyReading?() }
    }
    private func previousPage() {
        guard pages.hasPrevious else { return };model.controlSound(.select);pages.previous()
    }
    private var replyHeight:CGFloat {
        guard let reply else { return 0 }
        return min(m.lineHeight*3,ClawdBubblePages.height(reply.text,size:m.font,width:m.textWidth))
    }
    private var contextNaturalHeight:CGFloat {
        let heights:[CGFloat]=[reply == nil ? 0:replyHeight+6.5*m.scale,
            files.isEmpty ? 0:ClawdDeliveryCard.height(for:files)*m.scale,
            model.pendingDecision == nil ? 0:18*m.scale,notice == nil ? 0:28*m.scale].filter { $0>0 }
        return heights.reduce(0,+)+CGFloat(max(0,heights.count-1))*6*m.scale
    }
    private var chrome:CGFloat { m.padding*2+m.tailHeight+6 }
    private var controlsHeight:CGFloat { (18+26+12)*m.scale }
    private var voiceInset:CGFloat { voice.active ? 24*m.scale:0 }
    private var contextHeight:CGFloat {
        min(contextNaturalHeight,max(0,m.composerMaxHeight-chrome-controlsHeight-24*m.scale-voiceInset-6*m.scale))
    }
    private var contextInset:CGFloat { contextHeight>0 ? contextHeight+6*m.scale:0 }
    private var maximumInputHeight:CGFloat {
        max(24*m.scale,min(56*m.scale,m.composerMaxHeight-chrome-controlsHeight-voiceInset-contextInset))
    }
    private var inputHeight:CGFloat { min(maximumInputHeight,max(24*m.scale,editorHeight)) }
    private var contentHeight:CGFloat {
        if waiting { return 24*m.scale }
        if reading { return readingHeight+30*m.scale+deliveryInset }
        return controlsHeight+contextInset+inputHeight+voiceInset
    }
    private func label(_ text:String)->String { InterfaceLanguage.text(text,locale:model.locale) }
    var body:some View {
        VStack(spacing:0) {
            reader.frame(height:reading && !waiting ? readingHeight+30*m.scale+deliveryInset:0,alignment:.top)
                .opacity(reading && !waiting ? 1:0).clipped().allowsHitTesting(reading && !waiting).accessibilityHidden(!reading || waiting)
            input.frame(height:reading || waiting ? 0:nil,alignment:.top)
                .opacity(reading || waiting ? 0:1).clipped().allowsHitTesting(!reading && !waiting).accessibilityHidden(reading || waiting)
        }.frame(maxWidth:.infinity,alignment:.leading)
            .animation(model.reduced ? nil:.easeInOut(duration:0.16),value:reading)
            .animation(model.reduced ? nil:.easeInOut(duration:0.16),value:waiting)
            .onChange(of:reading,initial:true) { _,_ in refreshPages() }
            .onChange(of:row?.reply) { _,_ in refreshPages() }
            .onChange(of:row?.replyID) { _,_ in refreshPages() }
            .onChange(of:files) { _,_ in refreshPages() }
            .onChange(of:model.metrics) { _,_ in refreshPages() }
            .onChange(of:pages.index) { _,_ in model.replyHasPages=pages.hasNext || pages.hasPrevious }
            .onChange(of:contentHeight,initial:true) { _,value in companion.resizeQuickChat(height:value) }
    }
    private var input:some View {
        VStack(alignment:.leading,spacing:6*m.scale) {
            HStack(spacing:6*m.scale) {
                ClawdButton(sound:nil) { companion.showConversationMenu() } label: {
                    HStack(spacing:4*m.scale) {
                        Text(target).font(ClawdTypography.font(m.smallFont,small:true)).lineLimit(1).truncationMode(.middle)
                        ClawdSymbol(kind:.chevron).frame(width:12*m.scale,height:12*m.scale).foregroundStyle(ClawdChrome.secondary)
                    }.frame(maxWidth:.infinity,alignment:.leading).frame(height:18*m.scale)
                }.buttonStyle(ClawdButtonStyle()).accessibilityLabel(label("选择会话")).disabled(voice.active)
                ClawdButton { companion.showSelectedConversation() } label: {
                    ClawdSymbol(kind:.open).frame(width:12*m.scale,height:12*m.scale).frame(width:18*m.scale,height:18*m.scale)
                }.buttonStyle(ClawdButtonStyle()).help(label("在主窗口继续")).accessibilityLabel(label("在主窗口继续"))
            }.frame(height:18*m.scale)
            if contextHeight>0 { context }
            ClawdQuickEditor(text:$companion.quickDraft,height:$editorHeight,placeholder:companion.quickPlaceholder,submit:companion.submitQuickChat,
                fontSize:m.font,minHeight:24*m.scale,maxHeight:maximumInputHeight,
                enabled:!voice.active && !reading && !waiting && model.interaction == .composer,onOverflow:{ inputEdges=$0 })
                .frame(height:inputHeight).modifier(ClawdTextOverflowFade(edges:inputEdges,depth:12*m.scale)).accessibilityLabel(label("快捷消息输入框"))
            if voice.active {
                HStack(spacing:5*m.scale) {
                    ClawdVoiceMeter(level:voice.level,phase:voice.phase,reduced:model.reduced).frame(width:30*m.scale,height:14*m.scale)
                    Text(label(voice.status)).font(ClawdTypography.font(m.smallFont,small:true)).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                    ClawdButton { companion.cancelQuickDictation(restore:true) } label: {
                        ClawdSymbol(kind:.close).frame(width:10*m.scale,height:10*m.scale).padding(4*m.scale)
                    }.buttonStyle(ClawdButtonStyle()).accessibilityLabel(label("取消听写"))
                }.frame(height:18*m.scale).foregroundStyle(model.providerSkin.bubbleAccent)
            }
            actions
        }
    }
    private var context:some View {
        ScrollView(.vertical) {
            VStack(alignment:.leading,spacing:6*m.scale) {
                if let reply {
                    VStack(spacing:6*m.scale) {
                        ClawdTypewriterLabel(text:reply.text,visible:model.visibleText,fontSize:m.font,doubleClick:{ model.toggleReplyReading?() })
                            .frame(height:replyHeight)
                            .modifier(ClawdTextOverflowFade(edges:.init(bottom:ClawdBubblePages.height(reply.text,size:m.font,width:m.textWidth)>replyHeight+0.5),depth:12*m.scale))
                            .accessibilityLabel(reply.text).help(label("双击查看完整回复"))
                        ClawdChrome.line.opacity(0.5).frame(height:0.5*m.scale)
                    }
                }
                if !files.isEmpty { ClawdDeliveryCard(files:files,model:model) }
                if model.pendingDecision != nil {
                    ClawdButton { model.showPendingDecision?() } label: {
                        HStack(spacing:5*m.scale) {
                            ClawdMenuIcon(symbol:.chat,selected:true).frame(width:12*m.scale,height:12*m.scale)
                            Text(label("有确认待处理")).font(ClawdTypography.font(m.smallFont,small:true)).lineLimit(1)
                            Spacer(minLength:0)
                            ClawdSymbol(kind:.open).frame(width:10*m.scale,height:10*m.scale)
                        }.padding(.horizontal,3*m.scale).frame(height:18*m.scale)
                    }.buttonStyle(ClawdButtonStyle()).accessibilityLabel(label("查看待处理确认"))
                }
                if let notice {
                    Text(notice).font(ClawdTypography.font(m.smallFont,small:true)).foregroundStyle(companion.quickError == nil && voice.error == nil ? ClawdChrome.secondary:ClawdChrome.accent)
                        .lineLimit(2).frame(height:28*m.scale,alignment:.topLeading)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
                .background(GeometryReader { geometry in
                    Color.clear.preference(key:ClawdContextOffsetKey.self,value:geometry.frame(in:.named("ClawdComposerContext")).minY)
                })
        }.coordinateSpace(name:"ClawdComposerContext").frame(height:contextHeight)
            .scrollIndicators(contextNaturalHeight>contextHeight ? .automatic:.hidden)
            .modifier(ClawdTextOverflowFade(edges:.init(top:contextOffset < -0.5,bottom:contextNaturalHeight+contextOffset>contextHeight+0.5),depth:10*m.scale))
            .onPreferenceChange(ClawdContextOffsetKey.self) { contextOffset=$0 }
    }
    private var actions:some View {
        HStack(spacing:8*m.scale) {
            ZStack {
                if row?.running == true {
                    ClawdThinkingIndicator(reduced:model.reduced,active:!reading && !waiting && model.interaction == .composer,skin:model.providerSkin)
                        .frame(width:14*m.scale,height:14*m.scale).accessibilityLabel(label("仍在生成回复"))
                        .transition(.opacity.combined(with:.scale(scale:0.88)))
                } else if row?.reply.isEmpty == false {
                    ClawdButton { model.toggleReplyReading?() } label: {
                        ClawdSymbol(kind:.read).frame(width:14*m.scale,height:14*m.scale).frame(width:22*m.scale,height:26*m.scale)
                    }.buttonStyle(ClawdButtonStyle()).disabled(voice.active)
                        .help(label("阅读完整回复")).accessibilityLabel(label("阅读完整回复"))
                        .transition(.opacity.combined(with:.scale(scale:0.88)))
                }
            }.frame(width:22*m.scale,height:26*m.scale)
                .animation(model.reduced ? nil:.easeInOut(duration:0.16),value:row?.running)
            Spacer(minLength:8*m.scale)
            ClawdButton { companion.toggleQuickDictation() } label: {
                ClawdSymbol(kind:.microphone).frame(width:12*m.scale,height:12*m.scale).frame(width:22*m.scale,height:26*m.scale)
            }.buttonStyle(ClawdButtonStyle(selected:voice.active)).disabled(voice.phase == .finishing)
                .help(label("语音输入（⌘D）")).accessibilityLabel(label(voice.active ? "完成听写":"开始语音输入"))
            ClawdButton {
                switch primaryMode {
                case .stop: companion.stopQuickReply()
                case .send: companion.submitQuickChat()
                case .call: companion.showCall()
                }
            } label: {
                ClawdSymbol(kind:primaryMode == .stop ? .stop : primaryMode == .call ? .voice : .send)
                    .frame(width:11*m.scale,height:11*m.scale).frame(width:22*m.scale,height:22*m.scale)
            }.buttonStyle(ClawdButtonStyle(emphasis:.accent,skin:model.providerSkin)).disabled(!primaryEnabled)
                .accessibilityIdentifier("companion.primary.\(primaryMode)")
                .accessibilityLabel(label(primaryLabel)).help(label(primaryLabel))
                .frame(width:26*m.scale,height:26*m.scale)
        }.frame(height:26*m.scale)
    }

    private var reader:some View {
            VStack(spacing:6*m.scale) {
                ClawdTypewriterLabel(text:pages.text,visible:pages.text,fontSize:m.font,
                    doubleClick: { model.toggleReplyReading?() },
                    navigation:.init(previous:previousPage,next:turnPage,returnToInput: { model.toggleReplyReading?() }))
                    .frame(height:readingHeight).accessibilityLabel(pages.text)
                if !files.isEmpty { ClawdDeliveryCard(files:files,model:model) }
                HStack(spacing:4*m.scale) {
                    if row?.running == true {
                        ClawdThinkingIndicator(reduced:model.reduced,active:reading && !waiting && model.interaction == .composer,skin:model.providerSkin).frame(width:11*m.scale,height:11*m.scale)
                        ClawdButton { companion.stopQuickReply() } label: {
                            ClawdSymbol(kind:.stop).frame(width:10*m.scale,height:10*m.scale).frame(width:18*m.scale,height:24*m.scale)
                        }.buttonStyle(ClawdButtonStyle()).disabled(!companion.canStopQuickReply).accessibilityLabel(label("停止生成"))
                    }
                    if model.pendingDecision != nil {
                        ClawdButton { model.showPendingDecision?() } label: {
                            ClawdMenuIcon(symbol:.chat,selected:true).frame(width:12*m.scale,height:12*m.scale)
                        }.buttonStyle(ClawdButtonStyle()).accessibilityLabel(label("查看待处理确认"))
                    }
                    Spacer(minLength:0)
                    if pages.hasPrevious {
                        ClawdButton(sound:nil,action:previousPage) {
                            ClawdSymbol(kind:.back).frame(width:11*m.scale,height:11*m.scale).frame(width:18*m.scale,height:24*m.scale)
                        }.buttonStyle(ClawdButtonStyle()).accessibilityLabel(label("上一页"))
                    }
                    Text("\(pages.index+1)").font(ClawdTypography.font(m.smallFont,small:true)).foregroundStyle(ClawdChrome.secondary)
                        .accessibilityLabel(label("页码")+" \(pages.index+1)")
                    ClawdReplyArrow(kind:pages.hasNext || row?.running == true ? .reply:.send,size:13*m.scale,
                                    label:label(pages.hasNext ? "下一页（双击返回输入）":row?.running == true ? "生成中 · 双击返回":"返回输入"),
                                    allowsSingle:pages.hasNext || row?.running != true,
                                    action:turnPage,returnToInput: { model.toggleReplyReading?() })
                        .frame(width:24*m.scale,height:24*m.scale)
                }.frame(height:24*m.scale)
            }
    }
}

private struct ClawdContextOffsetKey:PreferenceKey {
    static let defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value=nextValue() }
}

/// Both native bubbles resolve an explicit input request only after the same
/// editor is attached, editable and visible in the actual key window.
@MainActor protocol ClawdInputFocusOwner: AnyObject {
    func focusEditor(acquireKey:Bool)
    func inputReady(_ editor:ComposerTextView)
    func resolveInputFocus()
}

@MainActor struct ClawdQuickEditor: NSViewRepresentable {
    @Environment(\.locale) private var locale
    @Binding var text: String
    @Binding var height: CGFloat
    let placeholder: String
    let submit: () -> Void
    var fontSize: CGFloat = 12
    var minHeight: CGFloat = 24
    var maxHeight: CGFloat = 56
    var enabled = true
    var onReady:((ComposerTextView)->Void)? = nil
    var onOverflow:((ClawdTextEdges)->Void)? = nil
    var pasteAttachments: ((NSPasteboard) -> Bool)? = nil
    var onEditingChanged: ((Bool) -> Void)? = nil
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ClawdQuickScrollView(); scroll.drawsBackground = false
        scroll.hasVerticalScroller = false; scroll.hasHorizontalScroller = false; scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScrollElasticity = .none; scroll.verticalScrollElasticity = .none
        let clip = ClawdQuickClipView(); clip.drawsBackground = false; clip.backgroundColor = .clear
        scroll.contentView = clip
        let view = ClawdInputTextView(frame: CGRect(x: 0, y: 0, width: 148, height: minHeight))
        view.pixelRendering=false
        view.isRichText = false; view.drawsBackground = false; view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.minSize = NSSize(width: 0, height: minHeight)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.font = ClawdTypography.nsFont(fontSize); view.textColor = NSColor(Theme.text)
        view.insertionPointColor = NSColor(Theme.text); view.focusRingType = .none
        view.textContainerInset = NSSize(width: 0, height: 4); view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 148, height: CGFloat.greatestFiniteMagnitude)
        view.placeholder = placeholder; view.placeholderColor = NSColor(Theme.quiet)
        view.delegate = context.coordinator; view.submit = submit; view.setAccessibilityLabel(InterfaceLanguage.text("快捷消息输入框",locale:locale.identifier))
        view.pasteAttachments = pasteAttachments
        view.isEditable=enabled
        scroll.documentView = view
        scroll.onLayout = { [weak coordinator = context.coordinator, weak scroll] in
            guard let scroll else { return }; coordinator?.measure(scroll)
        }
        scroll.contentView.postsBoundsChangedNotifications=true
        context.coordinator.boundsObserver=NotificationCenter.default.addObserver(forName:NSView.boundsDidChangeNotification,object:scroll.contentView,queue:.main) { [weak coordinator=context.coordinator,weak scroll] _ in
            MainActor.assumeIsolated { if let scroll { coordinator?.measure(scroll) } }
        }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.owner = self
        guard let view = scroll.documentView as? ComposerTextView else { return }
        view.submit = submit; view.placeholder = placeholder
        view.pasteAttachments = pasteAttachments
        view.setAccessibilityLabel(InterfaceLanguage.text("快捷消息输入框",locale:locale.identifier))
        // Reassigning editability while an IME is active can end its marked
        // range. Change it only when entering/leaving reading or dictation.
        if view.isEditable != enabled { view.isEditable=enabled }
        let font=ClawdTypography.nsFont(fontSize)
        if view.font != font { view.font=font }
        view.minSize.height = minHeight
        view.textColor = NSColor(Theme.text); view.insertionPointColor = NSColor(Theme.text)
        view.applyModelText(text); context.coordinator.measure(scroll)
        (view.window as? ClawdInputFocusOwner)?.inputReady(view)
        onReady?(view)
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var owner: ClawdQuickEditor
        var boundsObserver:NSObjectProtocol?
        private var edges=ClawdTextEdges()
        deinit { if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) } }
        init(_ owner: ClawdQuickEditor) { self.owner = owner }
        func textDidBeginEditing(_ notification: Notification) { owner.onEditingChanged?(true) }
        func textDidEndEditing(_ notification: Notification) { owner.onEditingChanged?(false) }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            owner.text = view.string
            if let scroll = view.enclosingScrollView { measure(scroll) }
        }
        func measure(_ scroll: NSScrollView) {
            guard let view = scroll.documentView as? NSTextView, let layout = view.layoutManager, let container = view.textContainer else { return }
            layout.ensureLayout(for: container)
            var used = ceil(layout.usedRect(for: container).height + view.textContainerInset.height * 2)
            if let editor=view as? ComposerTextView,editor.showsPlaceholder {
                used=max(used,ClawdBubblePages.height(editor.placeholder,size:owner.fontSize,width:scroll.contentSize.width)+view.textContainerInset.height*2)
            }
            // Placeholder text is drawn outside NSTextStorage, so AppKit
            // cannot grow the document for its wrapped second line itself.
            let documentHeight=max(used,scroll.contentSize.height,owner.minHeight)
            if abs(view.frame.height-documentHeight)>0.5 {
                view.setFrameSize(NSSize(width:view.frame.width,height:documentHeight))
            }
            let viewport=scroll.documentVisibleRect
            let next=ClawdTextEdges(top:viewport.minY>0.5,bottom:used>viewport.maxY+0.5)
            if edges != next { edges=next;DispatchQueue.main.async { [weak self] in self?.owner.onOverflow?(next) } }
            let height = min(owner.maxHeight, max(owner.minHeight, used))
            scroll.hasVerticalScroller = used > owner.maxHeight
            guard abs(height - owner.height) > 0.5 else { return }
            DispatchQueue.main.async { [weak self] in self?.owner.height = height }
        }
    }
}
/// Explicitly participate in nonactivating-panel keyboard focus. A native
/// first responder alone cannot receive keys while another window is key.
private final class ClawdInputTextView:ComposerTextView {
    override var needsPanelToBecomeKey:Bool { true }
    override func acceptsFirstMouse(for event:NSEvent?)->Bool { true }
    override func mouseDown(with event:NSEvent) {
        if isEditable {
            if let bubble = window as? ClawdInputFocusOwner { bubble.focusEditor(acquireKey:true) }
            else { window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(self) }
        }
        super.mouseDown(with:event)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow();(window as? ClawdInputFocusOwner)?.inputReady(self)
    }
    override func layout() {
        super.layout();(window as? ClawdInputFocusOwner)?.inputReady(self)
    }
}
private final class ClawdQuickScrollView: NSScrollView {
    var onLayout: (() -> Void)?
    override func layout() {
        super.layout()
        if let editor = documentView as? NSTextView, abs(editor.frame.width - contentSize.width) > 0.5 {
            editor.setFrameSize(NSSize(width: contentSize.width, height: editor.frame.height))
        }
        if contentView.bounds.minX != 0 { contentView.scroll(to: CGPoint(x: 0, y: contentView.bounds.minY)) }
        onLayout?()
    }
}
private final class ClawdQuickClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var result = super.constrainBoundsRect(proposedBounds); result.origin.x = 0; return result
    }
}

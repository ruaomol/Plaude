import AppKit
import SwiftUI
import PiKit

extension ClawdCallIslandPresentation {
    /// Leaving the annotation surface commits the same draft and returns
    /// microphone ownership to the full call's normal listening controls.
    func returnToConversation(call:ClawdCallController) {
        if call.screenAnnotationReview {
            call.keepScreenAnnotationDraft()
        }
        showConversation()
        didReturnToConversation?()
    }
}

/// The image and native editor project the existing companion draft. Neither
/// changing the island edge nor closing this tray creates a second draft.
@MainActor struct ClawdCallAnnotationReview:View {
    @ObservedObject var call:ClawdCallController
    @ObservedObject private var skinState = ClawdProviderSkinState.shared
    var reservesDismissCorner=false
    @ViewState private var editorHeight:CGFloat=32
    @ViewState private var previewPageID:String?=nil
    @ViewState private var decodedPreview:DecodedPreview?=nil
    @Environment(\.plaudeReduceMotion) private var reduced

    private enum StripItem:Hashable {
        case page(String)
        case capture(UUID)
    }
    private struct DecodedPreview {
        let pageID:String
        let image:NSImage
    }

    private var pages:[ClawdScreenAnnotationPage] { call.annotationPages }
    private var isEditing:Bool { call.screenAnnotationReview && !call.screenAnnotationRecording }
    private var pendingSlot:StripItem? {
        guard call.screenAnnotationRecording,let identity=call.screenAnnotationIdentity else { return nil }
        return .capture(identity)
    }
    private var scrollTarget:StripItem? {
        pendingSlot ?? call.selectedAnnotationID.map(StripItem.page)
    }
    private var previewPage:ClawdScreenAnnotationPage? {
        guard isEditing,let previewPageID,previewPageID == call.selectedAnnotationID else { return nil }
        return pages.first { $0.id == previewPageID }
    }
    private var visiblePreview:DecodedPreview? {
        guard let decodedPreview,decodedPreview.pageID == previewPage?.id else { return nil }
        return decodedPreview
    }
    private var pageMotion:Animation? {
        reduced ? nil : .spring(response:0.27,dampingFraction:0.83)
    }

    private func label(_ text:String)->String { InterfaceLanguage.text(text) }
    private func owns(_ identity:UUID?,_ editingID:UUID?)->Bool {
        identity != nil && editingID != nil && call.screenAnnotationIdentity == identity &&
            call.annotationEditingID == editingID && call.screenAnnotationReview
    }
    private func commit(_ identity:UUID?,_ editingID:UUID?,_ action:()->Void) {
        guard owns(identity,editingID) else { return }
        call.commitScreenAnnotationInput?()
        guard owns(identity,editingID) else { return }
        action()
    }
    var body:some View {
        let identity=call.screenAnnotationIdentity,editingID=call.annotationEditingID
        return VStack(alignment:.leading,spacing:0) {
            if !pages.isEmpty || pendingSlot != nil {
                pageStrip(identity,editingID)
                    .padding(.trailing,reservesDismissCorner ? 18:0)
                    .padding(.bottom,6)
            }
            ZStack(alignment:.top) {
                if let preview=visiblePreview {
                    Image(nsImage:preview.image).resizable().scaledToFit()
                        .frame(maxWidth:.infinity).frame(height:88)
                        .background(Theme.hover,in:RoundedRectangle(cornerRadius:8))
                        .clipShape(RoundedRectangle(cornerRadius:8))
                        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Theme.border,lineWidth:0.5))
                        .padding(.bottom,7)
                        .accessibilityElement(children:.ignore)
                        .accessibilityLabel(label("图片预览"))
                        .accessibilityIdentifier("clawd.annotation.preview")
                        .transition(reduced ? .identity:.opacity.combined(with:.offset(y:-4)))
                }
            }.animation(reduced ? nil:.easeOut(duration:0.16),value:visiblePreview?.pageID)
            if isEditing,!call.screenSelectionQuote.isEmpty {
                ClawdCallSelectionQuoteView(call:call).padding(.bottom,6)
            }
            editor(identity,editingID)
                .frame(height:isEditing ? min(64,max(32,editorHeight)):0).clipped()
                .opacity(isEditing ? 1:0).allowsHitTesting(isEditing)
                .accessibilityHidden(!isEditing)
                .accessibilityIdentifier("clawd.annotation.input")
            if isEditing,call.screenSelectionTranslation != nil {
                ClawdCallSelectionTranslationView(call:call).padding(.vertical,6)
            }
            if let error=call.screenAnnotationError {
                Text(label(error)).font(Theme.sans(11)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal:false,vertical:true).padding(.vertical,5)
                    .accessibilityIdentifier("clawd.annotation.error")
            }
            if isEditing {
                reviewActions(identity,editingID).padding(.top,6)
            } else if call.screenAnnotationRecording {
                captureStatus
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
            .task(id:previewPage?.id) {
                guard let page=previewPage,let file=LocalArtifact(url:page.url) else {
                    decodedPreview=nil;return
                }
                let image=await AttachmentImageSource.load(file,maximum:512)
                guard !Task.isCancelled,previewPage?.id == page.id else { return }
                if let image { decodedPreview=DecodedPreview(pageID:page.id,image:image) }
            }
            .onChange(of:call.selectedAnnotationID) { _,_ in previewPageID=nil }
            .onChange(of:call.screenAnnotationRecording) { _,recording in if recording { previewPageID=nil } }
            .accessibilityElement(children:.contain).accessibilityIdentifier("clawd.annotation.review")
    }

    private func editor(_ identity:UUID?,_ editingID:UUID?)->some View {
        ClawdQuickEditor(
            text:Binding(get:{ owns(identity,editingID) ? call.annotationText:"" },
                         set:{ if owns(identity,editingID) { call.annotationText=$0 } }),
            height:$editorHeight,
            placeholder:label(call.selectedAnnotationID == nil ? "总说明":"描述圈选内容"),
            submit:{ commit(identity,editingID,call.sendScreenAnnotation) },
            fontSize:12,minHeight:32,maxHeight:64,enabled:isEditing,
            onReady:{ [weak call] editor in
                call?.commitScreenAnnotationInput = { [weak call,weak editor] in
                    guard let call,let editor,let window=editor.window,
                          identity != nil,editingID != nil,
                          call.screenAnnotationIdentity == identity,call.annotationEditingID == editingID,
                          call.screenAnnotationReview else { return }
                    let focused=window.firstResponder === editor
                    guard focused || editor.hasMarkedText() else { return }
                    editor.unmarkText()
                    guard call.screenAnnotationIdentity == identity,call.annotationEditingID == editingID,
                          call.screenAnnotationReview else { return }
                    call.annotationText=editor.string
                    if focused { window.makeFirstResponder(nil) }
                }
            })
    }

    private var captureStatus:some View {
        let saving=call.screenAnnotationSaving
        return HStack(spacing:7) {
            Group {
                if saving && !reduced { ProgressView().controlSize(.mini) }
                else { CDSIcon(symbol:saving ? "Download":"Screenshare",size:13).foregroundStyle(skinState.active.bubbleAccent) }
            }.frame(width:14,height:14).accessibilityHidden(true)
            Text(saving ? label("正在保存圈选…"):InterfaceLanguage.format("正在圈选第 %d 处",call.annotationNextNumber))
                .font(Theme.sans(11)).foregroundStyle(Theme.secondary).lineLimit(1)
        }.frame(minHeight:28,alignment:.leading)
            .accessibilityElement(children:.combine)
            .accessibilityIdentifier(saving ? "clawd.annotation.saving":"clawd.annotation.recording")
    }

    private func reviewActions(_ identity:UUID?,_ editingID:UUID?)->some View {
        HStack(spacing:5) {
            Button { commit(identity,editingID,call.beginScreenAnnotation) } label: {
                HStack(spacing:4) {
                    CDSIcon(symbol:"Add",size:11)
                    Text(label("继续圈选")).lineLimit(1)
                }.frame(minHeight:28)
            }.buttonStyle(ReferenceButtonStyle(radius:8))
                .disabled(!call.canAnnotateScreen)
                .accessibilityIdentifier("clawd.annotation.continue")
            Spacer(minLength:0)
            Button { commit(identity,editingID,call.keepScreenAnnotationDraft) } label: {
                Text(label("保留草稿")).lineLimit(1).frame(minHeight:28)
            }.buttonStyle(ReferenceButtonStyle(radius:8))
                .accessibilityIdentifier("clawd.annotation.keep")
            Button { commit(identity,editingID,call.sendScreenAnnotation) } label: {
                CDSIcon(symbol:"ArrowUp",size:14).frame(width:28,height:28)
            }.buttonStyle(ReferenceButtonStyle(kind:.brand,radius:14,brandColor:skinState.active.bubbleAccent)).foregroundStyle(.white)
                .disabled(!call.canSendScreenAnnotation).accessibilityLabel(label("发送"))
                .accessibilityIdentifier("clawd.annotation.send")
        }.font(Theme.sans(11))
    }

    private func pageStrip(_ identity:UUID?,_ editingID:UUID?)->some View {
        HStack(spacing:6) {
            Button { commit(identity,editingID) { call.selectAnnotationPage(nil) } } label: {
                ViewThatFits(in:.horizontal) {
                    Text(label("总说明")).font(Theme.sans(11)).lineLimit(1).fixedSize()
                    CDSIcon(symbol:"File",size:14)
                }.frame(width:42,height:36)
            }.buttonStyle(ReferenceButtonStyle(kind:call.selectedAnnotationID == nil ? .secondary:.ghost,radius:6))
                .accessibilityAddTraits(call.selectedAnnotationID == nil ? .isSelected:[])
                .accessibilityLabel(label("总说明")).help(label("总说明"))
                .accessibilityIdentifier("clawd.annotation.general")
                .disabled(!isEditing)
            ScrollViewReader { proxy in
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:6) {
                        ForEach(Array(pages.enumerated()),id:\.element.id) { index,page in
                            pageButton(page,number:index+1,identity,editingID).id(StripItem.page(page.id))
                                .transition(reduced ? .identity:.asymmetric(
                                    insertion:.opacity.combined(with:.scale(scale:0.86)).combined(with:.offset(y:3)),
                                    removal:.opacity.combined(with:.scale(scale:0.94))))
                        }
                        if let pendingSlot {
                            captureSlot.id(pendingSlot).transition(.identity)
                        }
                    }.padding(2).animation(pageMotion,value:pages.map(\.id))
                }.frame(height:44).defaultScrollAnchor(.leading)
                    .accessibilityIdentifier("clawd.annotation.images")
                    .onChange(of:scrollTarget,initial:true) { _,target in
                        guard let target else { return }
                        withAnimation(reduced ? nil:.easeOut(duration:0.19)) { proxy.scrollTo(target) }
                    }
            }
            if isEditing,let selected=call.selectedAnnotationID {
                Button { commit(identity,editingID) { call.removeAnnotationPage(selected) } } label: {
                    CDSIcon(symbol:"Trash",size:12).frame(width:22,height:28)
                }.buttonStyle(ReferenceButtonStyle(radius:6)).accessibilityLabel(label("删除这处圈选"))
                    .accessibilityIdentifier("clawd.annotation.remove")
            } else {
                // Hold the strip width when switching to the overall note or capture.
                Color.clear.frame(width:22,height:28).accessibilityHidden(true)
            }
        }
    }

    private var captureSlot:some View {
        ZStack(alignment:.bottomTrailing) {
            RoundedRectangle(cornerRadius:6).fill(skinState.active.softAccent.opacity(0.32))
            RoundedRectangle(cornerRadius:6).strokeBorder(skinState.active.bubbleAccent.opacity(0.62),style:StrokeStyle(lineWidth:1,dash:[3,3]))
            CDSIcon(symbol:"Screenshare",size:13)
                .foregroundStyle(skinState.active.bubbleAccent).frame(maxWidth:.infinity,maxHeight:.infinity)
            pageNumber(call.annotationNextNumber,selected:false)
        }.frame(width:52,height:36)
            .accessibilityHidden(true).allowsHitTesting(false)
    }

    private func pageButton(_ page:ClawdScreenAnnotationPage,number:Int,_ identity:UUID?,_ editingID:UUID?)->some View {
        let selected=call.selectedAnnotationID == page.id
        return Button {
            guard owns(identity,editingID) else { return }
            if selected {
                previewPageID=previewPageID == page.id ? nil:page.id
            } else {
                commit(identity,editingID) { call.selectAnnotationPage(page.id) }
            }
        } label: {
            ZStack(alignment:.bottomTrailing) {
                if let file=LocalArtifact(url:page.url) { AttachmentImageThumbnail(file:file) }
                pageNumber(number,selected:selected)
            }.frame(width:52,height:36).background(Theme.surface,in:RoundedRectangle(cornerRadius:6))
                .clipShape(RoundedRectangle(cornerRadius:6))
                .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(
                    selected ? skinState.active.bubbleAccent:Theme.border,lineWidth:selected ? 1.5:0.5))
                .animation(reduced ? nil:.easeOut(duration:0.14),value:selected)
        }.buttonStyle(ReferenceButtonStyle(radius:6))
            .disabled(!isEditing)
            .accessibilityLabel(InterfaceLanguage.format("第 %d 处圈选",number))
            .accessibilityHint(selected ? label("图片预览"):"")
            .help(selected ? label("图片预览"):InterfaceLanguage.format("第 %d 处圈选",number))
            .accessibilityAddTraits(selected ? .isSelected:[])
            .accessibilityIdentifier("clawd.annotation.page."+String(number))
    }

    private func pageNumber(_ number:Int,selected:Bool)->some View {
        Text(String(number)).monospacedDigit().font(Theme.sans(9,weight:.medium))
            .foregroundStyle(selected ? Color.white:Theme.text)
            .padding(.horizontal,4).padding(.vertical,1)
            .background(selected ? skinState.active.bubbleAccent:Theme.canvas.opacity(0.95),in:RoundedRectangle(cornerRadius:3))
            .padding(2).accessibilityHidden(true)
    }
}


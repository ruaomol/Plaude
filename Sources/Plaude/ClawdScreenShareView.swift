import SwiftUI
import PiKit

enum ClawdScreenMotion:String,CaseIterable {
    case opening,watching,focusing,listening,speaking,guiding
    var asset:String { "clawd-screen-\(rawValue).svg" }
}

@MainActor struct ClawdScreenShareButton:View {
    @ObservedObject var share:ClawdScreenShare
    var disabled=false
    @ViewState private var showing=false
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    private func label(_ key:String)->String { InterfaceLanguage.text(key) }
    var body:some View {
        Button {
            if share.sharing || share.error != nil { showing.toggle() }
            else { share.choose() }
        } label: {
            CDSIcon(symbol:"Screenshare",size:17).frame(width:28,height:28)
                .overlay(alignment:.bottomTrailing) {
                    if share.sharing { Circle().fill(Theme.success).frame(width:4,height:4).padding(2) }
                }
        }.buttonStyle(ClawdCallControlStyle(selected:share.sharing)).disabled(disabled)
            .help(label(share.sharing ? "管理屏幕共享":"共享屏幕"))
            .accessibilityLabel(label(share.sharing ? "管理屏幕共享":"共享屏幕"))
            .accessibilityValue(share.source?.title ?? label("未共享"))
            .accessibilityIdentifier("clawd.call.screen-share")
            .popover(isPresented:$showing,arrowEdge:.bottom) {
                ClawdScreenSharePanel(share:share,choose:{ showing=false;share.choose() },stop:{ showing=false;share.stop() })
                    .padding(12).frame(width:296)
                    .environment(\.plaudeReduceMotion,reduceMotion)
            }
            .onChange(of:share.error) { _,value in if value != nil { showing=true } }
            .onAppear { if share.error != nil { showing=true } }
            .onChange(of:share.callActive) { _,active in if !active { showing=false } }
    }
}

/// Both dock directions project the same capture, translation and sharing state.
@MainActor struct ClawdCallSharingContent:View {
    @ObservedObject var call:ClawdCallController
    @ObservedObject var share:ClawdScreenShare
    let layout:ClawdCallPanelLayout
    let choose:()->Void

    var body:some View {
        if call.screenAnnotationReview || call.screenAnnotationRecording {
            ClawdCallAnnotationReview(call:call,reservesDismissCorner:layout == .standard)
                .padding(layout == .standard ? 14:0)
        } else if call.screenSelectionTranslation != nil {
            ClawdCallSelectionTranslationView(call:call)
                .padding(layout == .standard ? 14:0)
        } else {
            ClawdScreenSharePanel(share:share,choose:choose,stop:share.stop,annotation:annotation)
                .padding(.leading,layout == .standard ? 14:0)
                .padding(.trailing,layout == .standard ? (call.showsActiveScreenShareControls ? 14:38):0)
        }
    }

    private var annotation:ClawdScreenSharePanel.Annotation? {
        if call.hasScreenAnnotationDraft {
            return .init(pages:call.annotationPages,enabled:call.canReopenScreenAnnotationDraft,action:call.reopenScreenAnnotationDraft)
        }
        guard call.startScreenAnnotation != nil else { return nil }
        return .init(pages:nil,enabled:call.canAnnotateScreen,action:call.beginScreenAnnotation)
    }
}

/// Projection only; the sharing service remains the single state owner.
@MainActor struct ClawdScreenSharePanel:View {
    struct Annotation {
        let pages:[ClawdScreenAnnotationPage]?
        let enabled:Bool
        let action:()->Void
    }
    @ObservedObject var share:ClawdScreenShare
    @Environment(\.plaudeReduceMotion) private var reduced
    let choose:()->Void
    let stop:()->Void
    var annotation:Annotation?=nil

    var body:some View {
        VStack(alignment:.leading,spacing:7) {
            if let error=share.error {
                HStack(alignment:.top,spacing:6) {
                    CDSIcon(symbol:"WarningCircle",size:12).foregroundStyle(Theme.secondary).padding(.top,1)
                    Text(error).font(Theme.sans(11)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal:false,vertical:true)
                }
                .padding(.vertical,4).frame(maxWidth:.infinity,alignment:.leading)
                .accessibilityIdentifier("clawd.share.error")
            }
            if share.sharing,let source=share.source {
                activeSource(source)
            } else if let annotation {
                ViewThatFits(in:.horizontal) {
                    HStack(spacing: 5) {
                        chooseTile.frame(minWidth: 103)
                        Rectangle().fill(CallPaper.outline).frame(width: 0.5, height: 28).accessibilityHidden(true)
                        annotationTile(annotation).frame(minWidth: 103)
                    }
                    VStack(spacing: 0) { chooseTile; annotationTile(annotation) }
                }
            } else { chooseTile }
        }.frame(maxWidth:.infinity,alignment:.leading)
            .accessibilityElement(children:.contain).accessibilityIdentifier("clawd.share.panel")
    }

    private var chooseTile:some View {
        let title=InterfaceLanguage.text("共享屏幕")
        let detail=InterfaceLanguage.text(share.choosing ? "等待选择来源…":"窗口或桌面")
        return ClawdShareActionTile(title:title,detail:detail,action:choose) {
            ClawdShareToolIcon(symbol:"Screenshare",waiting:share.choosing)
        }.disabled(!share.callActive || share.choosing)
            .accessibilityIdentifier("clawd.share.choose")
    }

    private func annotationTile(_ annotation:Annotation)->some View {
        let title=InterfaceLanguage.text(annotation.pages == nil ? "圈选标注":"复核圈选")
        let detail=annotation.pages.map { pages in
            pages.isEmpty ? InterfaceLanguage.text("引用草稿"):InterfaceLanguage.format("已圈选 %d 处",pages.count)
        } ?? InterfaceLanguage.text("单次截图")
        return ClawdShareActionTile(title:title,detail:detail,action:annotation.action) {
            if let pages=annotation.pages,!pages.isEmpty { ClawdShareDraftIcon(pages:pages) }
            else { ClawdShareToolIcon(symbol:annotation.pages == nil ? "Crop":"Scroll") }
        }.disabled(!annotation.enabled || share.choosing)
            .accessibilityIdentifier(annotation.pages == nil ? "clawd.share.annotate":"clawd.share.annotation-draft")
    }

    private var sourceStatus:String {
        if share.choosing { return InterfaceLanguage.text("等待选择来源…") }
        return InterfaceLanguage.text(share.sharingStatus)
    }

    private func activeSource(_ source:ClawdScreenShare.Source)->some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                ZStack(alignment:.bottomTrailing) {
                    CDSIcon(symbol:"Screenshare",size:16).foregroundStyle(Theme.text)
                        .frame(width:25,height:26)
                    Circle().fill(share.phase == .sharing ? Theme.success:Theme.quiet)
                        .frame(width:5,height:5).overlay { Circle().strokeBorder(CallPaper.page,lineWidth:0.7) }
                        .padding(2)
                }.accessibilityHidden(true)
                Text(share.choosing || share.phase == .starting ? sourceStatus:source.title)
                    .font(Theme.sans(12,weight:.medium)).foregroundStyle(Theme.text)
                    .lineLimit(1).truncationMode(.tail)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .contentTransition(.opacity).animation(reduced ? nil:AppMotion.state,value:sourceStatus)
                    .accessibilityLabel(source.title).accessibilityValue(sourceStatus)
                    .accessibilityIdentifier("clawd.share.source").help(source.title)
                sourceControl("ArrowClockwise",title:"更换共享内容",id:"choose",action:choose)
                    .disabled(share.choosing)
                sourceControl("StopFilled",title:"停止共享",id:"stop",action:stop)
            }
            Rectangle().fill(CallPaper.outline).frame(height:0.5).accessibilityHidden(true)
            ViewThatFits(in:.horizontal) {
                settingsRow(showAnnotationTitle:true)
                settingsRow(showAnnotationTitle:false)
                VStack(alignment:.leading,spacing:4) {
                    HStack(spacing:6) { commentsToggle;Spacer(minLength:0);annotationCommand(showTitle:true) }
                    intervals
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    private func settingsRow(showAnnotationTitle:Bool)->some View {
        HStack(spacing: 1) { commentsToggle; Spacer(minLength: 0); intervals; Spacer(minLength: 0); annotationCommand(showTitle:showAnnotationTitle) }
    }

    @ViewBuilder private func annotationCommand(showTitle:Bool)->some View {
        if let annotation {
            let hasDraft=annotation.pages != nil
            let count=annotation.pages?.count ?? 0
            let title=InterfaceLanguage.text(hasDraft ? "复核":"标注")
            let fullTitle=InterfaceLanguage.text(hasDraft ? "复核圈选":"圈选标注")
            Button(action:annotation.action) {
                HStack(spacing:4) {
                    CDSIcon(symbol:hasDraft ? "Scroll":"Crop",size:13)
                    if showTitle { Text(title).font(Theme.sans(11,weight:.medium)) }
                    if count>0 { Text(String(count)).monospacedDigit().font(Theme.sans(10)).foregroundStyle(Theme.secondary) }
                }.fixedSize().padding(.horizontal,3).frame(minWidth:24,minHeight:23)
            }.buttonStyle(CallPaperButton()).disabled(!annotation.enabled || share.choosing)
                .help(fullTitle).accessibilityLabel(fullTitle)
                .accessibilityValue(count>0 ? InterfaceLanguage.format("已圈选 %d 处",count):"")
                .accessibilityIdentifier(hasDraft ? "clawd.share.annotation-draft":"clawd.share.annotate")
        }
    }

    private func sourceControl(_ symbol:String,title:String,id:String,action:@escaping()->Void)->some View {
        let title=InterfaceLanguage.text(title)
        return Button(action:action) {
            CDSIcon(symbol:symbol,size:id == "stop" ? 10:14).frame(width:26,height:26)
        }.buttonStyle(CallPaperButton(selected: id == "stop"))
            .accessibilityLabel(title).help(title)
            .accessibilityIdentifier("clawd.share."+id)
    }

    private var commentsToggle:some View {
        Toggle(InterfaceLanguage.text("陪看"),isOn:$share.comments)
            .toggleStyle(.switch).controlSize(.mini).font(Theme.sans(11)).tint(Theme.text).fixedSize()
            .accessibilityLabel(InterfaceLanguage.text("主动陪看"))
            .accessibilityIdentifier("clawd.share.comments")
    }
    private var intervals:some View {
        HStack(spacing: 0) { interval(5); interval(10); interval(20) }
            .fixedSize().disabled(!share.comments)
            .animation(reduced ? nil : AppMotion.state, value: share.reviewInterval)
            .animation(reduced ? nil : AppMotion.state, value: share.comments)
    }
    private func interval(_ seconds:Int)->some View {
        let selected=share.reviewInterval == Double(seconds)
        let title=InterfaceLanguage.format("%d秒",seconds)
        return Button { share.reviewInterval=Double(seconds) } label: {
            Text(title).font(Theme.sans(10)).monospacedDigit()
                .foregroundStyle(selected ? Theme.text:Theme.secondary).padding(.horizontal,3).frame(minWidth:24,minHeight:23)
        }.buttonStyle(CallPaperButton(selected: selected))
            .accessibilityLabel(InterfaceLanguage.text("观察间隔")+"，"+title)
            .accessibilityAddTraits(selected ? .isSelected:[])
            .accessibilityIdentifier("clawd.share.interval."+String(seconds))
    }
}

/// Two actions share the same paper surface. Hit bounds stay fixed during picker changes.
private struct ClawdShareActionTile<Icon:View>:View {
    let title:String
    let detail:String
    let action:()->Void
    @ViewBuilder let icon:()->Icon
    @Environment(\.plaudeReduceMotion) private var reduced
    @FocusState private var focused:Bool

    var body:some View {
        Button(action:action) {
            HStack(spacing: 7) {
                icon()
                VStack(alignment:.leading,spacing:2) {
                    Text(title).font(Theme.sans(12,weight:.medium)).foregroundStyle(Theme.text)
                    Text(detail).font(Theme.sans(10.5)).foregroundStyle(Theme.secondary)
                        .contentTransition(.opacity).animation(reduced ? nil:AppMotion.state,value:detail)
                }.lineLimit(1).minimumScaleFactor(0.83).frame(maxWidth:.infinity,alignment:.leading)
            }.padding(.horizontal,5).frame(maxWidth:.infinity,minHeight:52,alignment:.leading)
        }.buttonStyle(ReferenceButtonStyle(radius:10))
            .focused($focused)
            .overlay {
                if focused { RoundedRectangle(cornerRadius:11).strokeBorder(Theme.secondary,lineWidth:1).allowsHitTesting(false) }
            }
            .accessibilityLabel(title).accessibilityValue(detail)
    }
}

private struct ClawdShareToolIcon:View {
    let symbol:String
    var waiting=false
    @Environment(\.plaudeReduceMotion) private var reduced

    var body:some View {
        Group {
            if waiting && !reduced {
                ProgressView().controlSize(.small)
            } else {
                CDSIcon(symbol: symbol, size: 18).foregroundStyle(Theme.secondary)
            }
        }.frame(width: 22, height: 24)
            .animation(reduced ? nil : AppMotion.state, value: waiting)
            .accessibilityHidden(true)
    }
}

private struct ClawdShareDraftIcon:View {
    let pages:[ClawdScreenAnnotationPage]
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.cdsIconHovered) private var hovered
    var body:some View {
        ZStack(alignment:.leading) {
            HStack(spacing:hovered && !reduced ? -14:-16) {
                ForEach(Array(pages.suffix(3))) { page in
                    if let file=LocalArtifact(url:page.url) {
                        AttachmentImageThumbnail(file:file).frame(width:19,height:15)
                            .background(Theme.canvas,in:RoundedRectangle(cornerRadius:3))
                            .clipShape(RoundedRectangle(cornerRadius:3))
                            .overlay(RoundedRectangle(cornerRadius:3).strokeBorder(Theme.border,lineWidth:0.5))
                    }
                }
            }.frame(maxWidth:.infinity).animation(reduced ? nil:AppMotion.press,value:hovered)
        }.frame(width:30,height:30).accessibilityHidden(true)
    }
}

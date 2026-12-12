import SwiftUI

/// Content belongs to the existing call services. This surface contributes
/// the compact arrangement, current speech caption and measured height. The
/// same caption surface is passive until the user explicitly opens controls.
@MainActor struct ClawdCallSideFlyoutView:View {
    @ObservedObject var call:ClawdCallController
    @ObservedObject var presentation:ClawdCallIslandPresentation
    @ObservedObject private var share:ClawdScreenShare
    @ObservedObject private var voice:VoiceInput
    @ObservedObject private var skinState = ClawdProviderSkinState.shared
    let tray:ClawdCallIslandPresentation.Tray?
    let width:CGFloat
    let maximumHeight:CGFloat
    let interactive:Bool
    let measured:(CGFloat)->Void
    let reduced:Bool
    @ViewState private var captionHeight:CGFloat=0
    @ViewState private var sharingHeight:CGFloat=52
    init(call:ClawdCallController,presentation:ClawdCallIslandPresentation,tray:ClawdCallIslandPresentation.Tray?,width:CGFloat,maximumHeight:CGFloat,interactive:Bool,reduced:Bool,measured:@escaping(CGFloat)->Void) {
        self.call=call;self.presentation=presentation;self.share=call.screenShare;self.voice=call.voice
        self.tray=tray;self.width=width;self.maximumHeight=maximumHeight;self.interactive=interactive;self.reduced=reduced;self.measured=measured
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if hasCaption {
                caption.background(GeometryReader { geometry in Color.clear.preference(key:ClawdSideCaptionHeight.self,value:geometry.size.height) })
            }
            if let tray {
                if hasCaption { Rectangle().fill(CallPaper.outline.opacity(0.72)).frame(height:0.5) }
                content(tray)
                    .transition(reduced ? .identity : .opacity.combined(with: .offset(x: presentation.edge == .left ? -8 : 8)))
            }
        }.padding(.horizontal,12).padding(.vertical,tray == .sharing ? 10:12)
            .frame(width:max(100,width-12),alignment:.leading)
            .fixedSize(horizontal:false,vertical:true)
            .clipShape(RoundedRectangle(cornerRadius:18,style:.continuous))
            .background { ClawdIslandChrome(cornerRadius: 18) }
            .padding(6)
            .background(GeometryReader { geometry in Color.clear.preference(key:ClawdSideFlyoutHeight.self,value:geometry.size.height) })
            .onPreferenceChange(ClawdSideFlyoutHeight.self,perform:measured)
            .onPreferenceChange(ClawdSideCaptionHeight.self) { captionHeight=$0 }
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:presentation.edge == .left ? .leading:.trailing)
            .environment(\.plaudeReduceMotion,reduced)
            .animation(reduced ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.21), value: tray)
            .clipped().allowsHitTesting(interactive && tray != nil).accessibilityHidden(!interactive)
            .onHover { if tray != nil { presentation.setHovered($0,flyout:true) } }
            .accessibilityElement(children:.contain).accessibilityIdentifier("clawd.island.flyout")
    }
    private var currentCaption:ClawdCallIslandPresentation.Caption? { presentation.caption ?? (tray == .actions ? presentation.readableCaption:nil) }
    private var hasCaption:Bool { currentCaption != nil || presentation.inputSignal }
    private var bodyHeight:CGFloat { max(72,maximumHeight-36-(hasCaption ? captionHeight+20.5:0)) }
    @ViewBuilder private var caption:some View {
        if let caption=currentCaption {
            CallIslandSpeech(caption: caption, side: true, reduced: reduced)
        } else if presentation.inputSignal {
            ClawdCallWaterline(state:.receiving,level:voice.level,reduced:reduced,active:true).frame(width:96,height:16)
                .frame(maxWidth:.infinity,alignment:.leading).accessibilityHidden(false).accessibilityLabel(InterfaceLanguage.text(call.status))
                .accessibilityIdentifier("clawd.island.side.signal").allowsHitTesting(false)
        }
    }
    @ViewBuilder private func content(_ tray:ClawdCallIslandPresentation.Tray)->some View {
        switch tray {
        case .sharing:
            ScrollView(.vertical,showsIndicators:false) {
                ClawdCallSharingContent(call:call,share:share,layout:.strip) { presentation.dismiss();share.choose() }
                    .fixedSize(horizontal:false,vertical:true)
                    .background(GeometryReader { geometry in Color.clear.preference(key:ClawdSideSharingHeight.self,value:geometry.size.height) })
            }.scrollIndicators(.hidden).frame(height:min(bodyHeight,sharingHeight))
                .onPreferenceChange(ClawdSideSharingHeight.self) { sharingHeight=max(1,$0) }
        case .music:ClawdCallMusicShelf(music:call.music,layout:.strip)
        case .tasks:ClawdCallTaskShelf(tasks:call.tasks,owner:call,layout:.strip,maximumHeight:bodyHeight)
        case .approval:
            if call.pendingPermissions.isEmpty { ClawdCallQuestionPane(call:call,maximumHeight:bodyHeight) }
            else { ClawdCallPermissionPane(call:call,maximumHeight:bodyHeight) }
        case .actions:
            VStack(alignment:.leading,spacing:9) {
                HStack(spacing:8) {
                    Text(String(format:"%02d:%02d",call.elapsed/60,call.elapsed%60))
                        .font(Theme.sans(12)).monospacedDigit()
                        .foregroundStyle(Theme.secondary)
                        .padding(.leading,2)
                    Spacer(minLength:4)
                    Button { presentation.returnToConversation(call:call) } label: {
                        CDSIcon(symbol:"ArrowOutSquare",size:15).frame(width:30,height:30)
                    }
                        .buttonStyle(CallPaperButton()).background(CallPaper.selected,in:Circle())
                        .accessibilityLabel(InterfaceLanguage.text("返回通话"))
                        .accessibilityIdentifier("clawd.island.return")
                    Button { call.end() } label: {
                        CDSIcon(symbol:"Phone",size:15).rotationEffect(.degrees(135)).frame(width:30,height:30)
                    }
                        .buttonStyle(CallPaperButton(primary:true))
                        .accessibilityLabel(InterfaceLanguage.text("挂断")).accessibilityIdentifier("clawd.island.hangup")
                }
                if let failure=call.replyFailure {
                    HStack(spacing:8) {
                        CDSIcon(symbol:"WarningCircle",size:13).foregroundStyle(skinState.active.bubbleAccent)
                        Text(InterfaceLanguage.text(failure.message)).font(Theme.sans(12)).foregroundStyle(Theme.secondary).fixedSize(horizontal:false,vertical:true)
                        Spacer(minLength:4)
                        if failure.retryable {
                            Button(InterfaceLanguage.text("重试"),action:call.retryReply).buttonStyle(ReferenceButtonStyle(kind:.secondary,radius:7))
                                .accessibilityIdentifier("clawd.island.retry")
                        }
                    }
                    .padding(.horizontal,9).padding(.vertical,7)
                    .background(skinState.active.softAccent.opacity(0.45),in:RoundedRectangle(cornerRadius:9,style:.continuous))
                }
            }
        }
    }
}
private struct ClawdSideSharingHeight:PreferenceKey {
    static var defaultValue:CGFloat=1
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value=max(value,nextValue()) }
}
private struct ClawdSideFlyoutHeight:PreferenceKey {
    static var defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value=max(value,nextValue()) }
}
private struct ClawdSideCaptionHeight:PreferenceKey {
    static var defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value=max(value,nextValue()) }
}

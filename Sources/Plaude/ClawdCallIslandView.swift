import SwiftUI

@MainActor struct ClawdCallWindowSurface: View {
    @ObservedObject var call: ClawdCallController
    @ObservedObject var presentation: ClawdCallIslandPresentation
    @ObservedObject var companion: ClawdCompanionPresentation
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    let close: () -> Void
    let openMain: () -> Void

    private var reduced: Bool { systemReduced || call.preferences.motion == "reduced" }
    private var stageSelected: Bool {
        call.character != nil && call.voiceCall && ClawdCallStageAssets.installed &&
            presentation.liveStageLifetime == call.lifetime
    }
    private var showsSharedLiveStage: Bool {
        guard call.character != nil, ClawdCallStageAssets.installed else { return false }
        return (presentation.mode == .conversation && stageSelected) || presentation.mode == .camera
    }

    var body: some View {
        GeometryReader { geometry in
            let isCamera = presentation.mode == .camera
            let drawerInset: CGFloat = (!isCamera && presentation.liveStageCompactDrawer)
                ? min(230, max(150, geometry.size.height * 0.37))
                : 0
            ZStack {
                ClawdCompanionView(call: call, presentation: companion, voice: call.enableVoice, openMain: openMain)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .opacity(presentation.mode == .companion ? 1 : 0)
                    .allowsHitTesting(presentation.mode == .companion)
                    .accessibilityHidden(presentation.mode != .companion)

                // Single persistent Live2D WebGL host shared seamlessly between iPhone Mode
                // and Camera PiP Mode; cleanly released whenever minimized to Island or Text Companion.
                if showsSharedLiveStage, let role = call.character {
                    ClawdCallLiveStage(
                        call: call,
                        role: role,
                        reduced: reduced,
                        framing: isCamera ? .camera : (presentation.liveStageCompactDrawer ? .compact : .iphone),
                        musicMode: presentation.liveStageMusic,
                        portraitBottomInset: drawerInset,
                        dimmed: call.phase == .ended
                    )
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .clipShape(RoundedRectangle(cornerRadius: isCamera ? 24 : 26, style: .continuous))
                }

                switch presentation.mode {
                case .companion:
                    EmptyView()
                case .camera:
                    // Hosted in an explicit AppKit sibling NSHostingView strictly ABOVE WKWebView!
                    ClawdCallOverlayHost {
                        ClawdCallCameraView(call: call, presentation: presentation, close: close)
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                case .island:
                    ClawdCallIslandView(call: call, presentation: presentation)
                case .conversation:
                    if showsSharedLiveStage {
                        ClawdCallOverlayHost {
                            ClawdCallView(
                                call: call,
                                close: close,
                                minimize: presentation.showIsland,
                                presentation: presentation,
                                toCompanion: call.useText
                            )
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                    } else {
                        ClawdCallView(
                            call: call,
                            close: close,
                            minimize: presentation.showIsland,
                            presentation: presentation,
                            toCompanion: call.useText
                        )
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
    }
}

/// The same call, projected into the selected edge companion. Only the chrome changes;
/// microphone, music, sharing settings and task components keep their owners.
@MainActor struct ClawdCallIslandView: View {
    @ObservedObject var call: ClawdCallController
    @ObservedObject var presentation: ClawdCallIslandPresentation
    @ObservedObject private var preferences: InterfacePreferences
    @ObservedObject private var share: ClawdScreenShare
    @ObservedObject private var voice:VoiceInput
    @ObservedObject private var skinState = ClawdProviderSkinState.shared
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    init(call: ClawdCallController, presentation: ClawdCallIslandPresentation) {
        self.call=call;self.presentation=presentation;preferences=call.preferences;share=call.screenShare;voice=call.voice
    }
    private func label(_ key: String) -> String { InterfaceLanguage.text(key) }
    private var reduced: Bool { systemReduced || preferences.motion == "reduced" }
    private var clock: String { String(format:"%02d:%02d",call.elapsed/60,call.elapsed%60) }
    private var enabled: Bool { call.phase == .connected && !call.assistantEnding }
    var body: some View {
        GeometryReader { geometry in
            if presentation.edge != .top {
                ClawdCallSideIslandView(call:call,presentation:presentation)
            } else {
            let width=max(0,geometry.size.width-ClawdCallIslandLayout.margin*2)
            let height=max(ClawdCallIslandLayout.barHeight,geometry.size.height-ClawdCallIslandLayout.margin*2)
            let shape=RoundedRectangle(cornerRadius:24,style:.continuous)
            VStack(spacing:0) {
                bar(width:width)
                captionRow
                ZStack(alignment:.top) {
                    if let tray=presentation.tray {
                        trayContent(tray).id(tray)
                            .transition(reduced ? .identity:.modifier(active:ClawdIslandContentReveal(amount:0),identity:ClawdIslandContentReveal(amount:1)))
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
            }.frame(width:width,height:height,alignment:.top)
                .clipShape(shape)
                .background { ClawdIslandChrome() }
                .padding(ClawdCallIslandLayout.margin)
                .onHover(perform:presentation.setHovered)
                .animation(reduced ? nil:.timingCurve(0.23, 1, 0.32, 1, duration: 0.28),value:presentation.tray)
                .animation(reduced ? nil:.easeOut(duration:0.18),value:presentation.hasCaptionLine)
            }
        }
        .environment(\.plaudeReduceMotion,reduced)
        .accessibilityElement(children:.contain)
        .accessibilityLabel(label(presentation.sharing ? "屏幕共享" : "通话控制"))
        .accessibilityIdentifier("clawd.island")
        .onDisappear { if call.medium == .voice { call.typingInput=false } }
        .onChange(of:call.error) { _,error in if error != nil,presentation.tray == nil { presentation.toggle(.actions) } }
        .onChange(of:call.replyFailure) { _,failure in if failure != nil,presentation.tray == nil { presentation.toggle(.actions) } }
    }
    private func bar(width: CGFloat) -> some View {
        // Follow the native shell's actual width, including an interrupted
        // spring. Icons emerge at their final size; no per-frame font scaling.
        let small=(!presentation.hasCaptionLine ? (presentation.hasCollapsedPermission ? ClawdCallIslandLayout.permissionWidth:ClawdCallIslandLayout.collapsedWidth):ClawdCallIslandLayout.captionWidth)
        let reveal=ClawdCallIslandLayout.wingReveal(outerWidth:width+ClawdCallIslandLayout.margin*2,
            collapsedWidth:small,expandedWidth:presentation.topExpandedWidth,reduced:reduced)
        let wingWidth=max(0,(width-ClawdCallIslandLayout.characterWidth)/2-12)
        let targetWingWidth:CGFloat=90
        return ZStack {
            HStack(spacing:0) {
                ZStack(alignment:.leading) {
                    HStack(spacing:3) {
                        control("Screenshare",title:presentation.tray == .sharing ? "收起控制":"管理屏幕共享",selected:presentation.tray == .sharing || presentation.sharing,id:"sharing") { presentation.toggle(.sharing) }
                        if presentation.hasCollapsedPermission {
                            control(call.decisionSymbol,title:call.decisionLabel,id:"approval") { presentation.toggle(.approval) }
                        }
                        control(call.microphoneMuted ? "MicrophoneSlash":"Microphone",title:call.microphoneMuted ? "取消静音":"静音",selected:call.microphoneMuted,id:"microphone",disabled:!enabled,action:call.toggleMicrophone)
                        control(call.speakerControlMuted ? "SpeakerSlash":"Speaker",title:call.speakerTitle,selected:call.speakerControlMuted,id:"speaker",disabled:!call.active,action:call.toggleSpeaker)
                    }.frame(width:presentation.hasCollapsedPermission ? 121:targetWingWidth)
                        .padding(.horizontal, 2).frame(height: 34)
                        .opacity(presentation.expanded ? 1:0)
                        .animation(reduced ? nil:.easeOut(duration:0.12),value:presentation.expanded)
                        .modifier(ClawdIslandWingReveal(amount:reveal,side:1))
                        .allowsHitTesting(presentation.expanded && reveal>0.8).accessibilityHidden(!presentation.expanded)
                    HStack(spacing:3) {
                        Button { presentation.toggle(presentation.sharing ? .sharing : .actions) } label: {
                            CDSIcon(symbol:presentation.sharing ? "Screenshare" : "Phone",size:13)
                                .overlay(alignment:.bottomTrailing) {
                                    if presentation.sharing { Circle().fill(Theme.success).frame(width:4,height:4).offset(x:2,y:1) }
                                }
                                .frame(width:18,height:28)
                        }.buttonStyle(CallPaperButton()).accessibilityIdentifier("clawd.island.compact-controls")
                            .accessibilityLabel(label(presentation.sharing ? "管理屏幕共享" : "通话控制"))
                        if presentation.hasCollapsedPermission {
                            Button { presentation.toggle(.approval) } label: { CDSIcon(symbol:call.decisionSymbol,size:12).frame(width:18,height:28) }
                                .buttonStyle(CallPaperButton()).accessibilityLabel(label(call.decisionLabel))
                                .accessibilityIdentifier("clawd.island.approval.compact")
                        }
                    }.opacity(presentation.expanded ? max(0,1-reveal*3):1)
                        .allowsHitTesting(!presentation.expanded).accessibilityHidden(presentation.expanded)
                }.frame(width:wingWidth,height:36,alignment:.leading).clipped()
                Spacer(minLength:0)
                Color.clear.frame(width:ClawdCallIslandLayout.characterWidth).allowsHitTesting(false).accessibilityHidden(true)
                Spacer(minLength:0)
                ZStack(alignment:.trailing) {
                    HStack(spacing:3) {
                        ClawdCallTasksButton(tasks:call.tasks,owner:call,selected:presentation.tray == .tasks,controlSize:28) { presentation.toggle(.tasks) }
                        control("Headphones",title:"音乐播放器",selected:presentation.tray == .music,id:"music") { presentation.toggle(.music) }
                        control("ArrowOutSquare",title:"返回通话",id:"return") { presentation.returnToConversation(call:call) }
                    }.frame(width:targetWingWidth)
                        .padding(.horizontal, 2).frame(height: 34)
                        .opacity(presentation.expanded ? 1:0)
                        .animation(reduced ? nil:.easeOut(duration:0.12),value:presentation.expanded)
                        .modifier(ClawdIslandWingReveal(amount:reveal,side:-1))
                        .allowsHitTesting(presentation.expanded && reveal>0.8).accessibilityHidden(!presentation.expanded)
                    Text(clock).font(Theme.sans(10,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(CallPaper.quiet)
                        .frame(width:28).opacity(presentation.expanded ? max(0,1-reveal*3):1).allowsHitTesting(false).accessibilityHidden(true)
                }.frame(width:wingWidth,height:36,alignment:.trailing).clipped()
            }.padding(.horizontal,12)
            Button { presentation.toggle(.actions) } label: {
                character.frame(width:ClawdCallIslandLayout.characterWidth,height:44)
                    .contentShape(Rectangle())
            }.buttonStyle(CallPaperButton())
                .overlay { ClawdCallIslandDragHandle(presentation:presentation).accessibilityHidden(true) }
                .accessibilityLabel(label("通话控制"))
                .accessibilityValue((share.source?.title ?? label(presentation.sharing ? "屏幕共享" : "小 C"))+"，"+clock)
                .accessibilityHint(label("点击查看通话控制，拖动小螃蟹可移到屏幕顶部或左右侧边"))
                .accessibilityIdentifier("clawd.island.character")
        }.frame(height:ClawdCallIslandLayout.barHeight)
    }
    private var captionRow:some View {
        let caption=presentation.caption
        return Group {
            if let caption {
                CallIslandSpeech(caption: caption, side: false, reduced: reduced)
                    .padding(.vertical, 3).padding(.horizontal, 10)
                    .background(caption.input ? CallPaper.selected : CallPaper.panel,
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .padding(caption.input ? .leading : .trailing, 12)
            } else if presentation.inputSignal {
                ClawdCallWaterline(state:.receiving,level:voice.level,reduced:reduced,active:true)
                    .frame(width:112,height:16)
            }
        }.padding(.horizontal, 10).padding(.bottom, 5)
            .fixedSize(horizontal:false,vertical:true)
            .background(GeometryReader { geometry in Color.clear.preference(key:ClawdIslandCaptionHeight.self,value:geometry.size.height) })
            .onPreferenceChange(ClawdIslandCaptionHeight.self) { if presentation.hasCaptionLine { presentation.measureCaption($0) } }
            .frame(height:presentation.hasCaptionLine ? presentation.measuredCaptionHeight:0).clipped()
            .allowsHitTesting(false)
    }
    private var character: some View {
        let asset=presentation.sharing ? (call.asset.hasPrefix("clawd-screen-") ? call.asset:ClawdScreenMotion.watching.asset):call.activity.asset
        let url=call.artwork(asset)
        let face=call.expression.asset.map { ClawdAssets.directory.appendingPathComponent($0) }
        return Group {
            if reduced { StaticClawdSVG(url:url,viewport:"-3 1.5 22 16.5",face:face) }
            else { OriginalClawdSVG(url:url,viewport:"-3 1.5 22 16.5",reduceMotion:false,face:face,transitionDuration:0.18,expressive:true) }
        }.frame(width:ClawdCallIslandLayout.characterWidth,height:48).allowsHitTesting(false).accessibilityHidden(true)
    }
    @ViewBuilder private func trayContent(_ tray: ClawdCallIslandPresentation.Tray) -> some View {
        VStack(spacing:0) {
            Rectangle().fill(CallPaper.outline.opacity(0.72)).frame(height:0.5).padding(.horizontal,16)
            switch tray {
            case .approval:
                Group {
                    if call.pendingPermissions.isEmpty {
                        ClawdCallQuestionPane(call:call,maximumHeight:208,measured:{ presentation.measureTray($0+20,for:.approval) })
                    } else {
                        ClawdCallPermissionPane(call:call,maximumHeight:112,measured:{ presentation.measureTray($0,for:.approval) },collapse:presentation.dismiss)
                    }
                }.padding(.horizontal,16).padding(.vertical,10)
            case .actions:
                VStack(spacing:11) {
                    if let failure=call.replyFailure {
                        HStack(spacing:10) {
                            CDSIcon(symbol:"WarningCircle",size:14).foregroundStyle(skinState.active.bubbleAccent)
                            Text(label(failure.message)).font(Theme.sans(12)).foregroundStyle(Theme.secondary).fixedSize(horizontal:false,vertical:true)
                            Spacer(minLength:4)
                            if failure.retryable {
                                Button(action:call.retryReply) { Text(label("重试")).font(Theme.sans(12,weight:.medium)).padding(.horizontal,10).frame(height:26) }
                                    .buttonStyle(ReferenceButtonStyle(kind:.secondary,radius:7)).accessibilityIdentifier("clawd.island.retry")
                            }
                        }
                        .padding(.horizontal,10).padding(.vertical,8)
                        .background(skinState.active.softAccent.opacity(0.45),in:RoundedRectangle(cornerRadius:10,style:.continuous))
                    }
                    HStack(spacing:7) {
                        CDSIcon(symbol:presentation.sharing ? "Screenshare":"Phone",size:13)
                            .foregroundStyle(Theme.quiet)
                        Text(share.source?.title ?? label(presentation.sharing ? "屏幕共享" : "小 C"))
                            .font(Theme.sans(11.5,weight:.medium))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength:6)
                        Text(clock)
                            .font(Theme.sans(11.5)).monospacedDigit()
                            .foregroundStyle(Theme.quiet)
                        Button { presentation.dismiss() } label: { CDSIcon(symbol:"X",size:11).frame(width:22,height:22) }
                            .buttonStyle(CallPaperButton()).foregroundStyle(CallPaper.quiet)
                            .accessibilityLabel(label("收起控制"))
                            .accessibilityIdentifier("clawd.island.dismiss")
                    }
                    HStack(spacing:8) {
                        Button { presentation.returnToConversation(call:call) } label: {
                            HStack(spacing:6) {
                                CDSIcon(symbol:"ArrowOutSquare",size:13)
                                Text(label("返回通话"))
                            }
                            .font(Theme.sans(12.5,weight:.medium))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth:.infinity,minHeight:34)
                        }.buttonStyle(CallPaperButton()).background(CallPaper.selected,in:Capsule()).accessibilityIdentifier("clawd.island.return")
                        Button { call.end() } label: {
                            HStack(spacing:6) {
                                CDSIcon(symbol:"Phone",size:14).rotationEffect(.degrees(135))
                                Text(label("挂断"))
                            }
                            .font(Theme.sans(12.5,weight:.medium))
                            .frame(maxWidth:.infinity,minHeight:34)
                        }.buttonStyle(CallPaperButton(primary:true))
                            .accessibilityIdentifier("clawd.island.hangup")
                    }
                }.padding(.horizontal,14).padding(.top,11).padding(.bottom,13).fixedSize(horizontal:false,vertical:true)
                    .background(GeometryReader { proxy in Color.clear.preference(key:ClawdIslandTrayHeight.self,value:proxy.size.height+0.5) })
                    .onPreferenceChange(ClawdIslandTrayHeight.self) { presentation.measureTray($0,for:.actions) }
            case .sharing:
                sharingTray
            case .music:
                ClawdCallMusicShelf(music:call.music).padding(.horizontal,18).padding(.vertical,16)
            case .tasks:
                ClawdCallTaskShelf(tasks:call.tasks,owner:call).padding(16).padding(.top,6)
            }
        }.overlay(alignment:.topTrailing) {
            if tray != .actions && tray != .approval && !(tray == .sharing && call.showsActiveScreenShareControls) { Button { presentation.dismiss() } label: { CDSIcon(symbol:"X",size:12).frame(width:24,height:24) }
                .buttonStyle(CallPaperButton()).foregroundStyle(CallPaper.quiet)
                .padding(6).accessibilityLabel(label("收起控制"))
                .accessibilityIdentifier("clawd.island.dismiss")
            }
        }
    }
    private var sharingTray:some View {
        ScrollView(.vertical,showsIndicators:false) {
            ClawdCallSharingContent(call:call,share:share,layout:.standard) { presentation.dismiss();share.choose() }
                .fixedSize(horizontal:false,vertical:true)
                .background(GeometryReader { proxy in Color.clear.preference(key:ClawdIslandTrayHeight.self,value:proxy.size.height+15.5) })
                .frame(maxWidth:.infinity)
        }.scrollIndicators(.hidden).padding(.top,5).padding(.bottom,10)
            .onPreferenceChange(ClawdIslandTrayHeight.self) { presentation.measureTray($0,for:.sharing) }
    }
    private func control(_ symbol: String,title: String,selected: Bool = false,id: String,disabled: Bool = false,action: @escaping () -> Void) -> some View {
        CallIslandControl(symbol: symbol, title: title, selected: selected, id: id, side: false, action: action)
            .disabled(disabled)
    }
}

private struct ClawdIslandTrayHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value=max(value,nextValue()) }
}
private struct ClawdIslandCaptionHeight:PreferenceKey {
    static var defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value=max(value,nextValue()) }
}

/// Local content transitions only; the shell's one native spring owns geometry.
struct ClawdIslandContentReveal: ViewModifier {
    var amount: Double
    @Environment(\.plaudeReduceMotion) private var reduced
    func body(content: Content) -> some View {
        content
            .opacity(amount)
            .scaleEffect(reduced ? 1 : 0.96 + 0.04 * amount, anchor: .top)
            .offset(y: reduced ? 0 : (1 - amount) * (-8))
    }
}

private struct ClawdIslandWingReveal: ViewModifier {
    let amount: Double
    let side: Double
    @Environment(\.plaudeReduceMotion) private var reduced
    func body(content: Content) -> some View {
        // Geometry follows AppKit's sampled spring, not an independent clock.
        // Reveal at full icon size, outwards from the persistent mascot.
        let visible = reduced ? 1 : amount * amount * (3 - 2 * amount)
        content.opacity(visible)
            .offset(x: side * (1 - visible) * 13)
    }
}

struct ClawdIslandChrome: View {
    var cornerRadius: CGFloat = 24
    var fill: Color = CallPaper.raised
    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(fill)
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(CallPaper.outline, lineWidth: 0.7))
            .shadow(color: .black.opacity(0.08), radius: 3.5, y: 1.5)
            .allowsHitTesting(false)
    }
}

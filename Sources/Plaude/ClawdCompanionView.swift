import AppKit
import SwiftUI
import PiKit

/// The pet owns the scene. Input, current speech, reading and actions unfold
/// inside its original torso-anchored bubble; Pi remains in AppStore.
@MainActor struct ClawdCompanionView: View {
    @ObservedObject var call: ClawdCallController
    @ObservedObject var presentation: ClawdCompanionPresentation
    @ObservedObject private var dictation: ClawdCompanionDictation
    @ObservedObject private var store: AppStore
    @ObservedObject private var preferences: InterfacePreferences
    @ObservedObject private var tasks: ClawdCallTasks
    @StateObject private var preview = ClawdBubbleModel()
    @ViewState private var editorHeight: CGFloat = 24
    @ViewState private var responseWebHeight: CGFloat = 0
    @ViewState private var questionHeight: CGFloat = 150
    @ViewState private var permissionHeight: CGFloat = 34
    @ViewState private var notice: String?
    @ViewState private var approval: ApprovalState?
    @ViewState private var operation:UUID?
    @ViewState private var imagePreview: LocalArtifact?
    @ViewState private var imagePreviewReading = false
    @ViewState private var previewImages: [LocalArtifact] = []
    let voice: () -> Void
    let openMain: () -> Void
    @Environment(\.plaudeReduceMotion) private var reduced
    init(call: ClawdCallController, presentation: ClawdCompanionPresentation, voice: @escaping () -> Void, openMain: @escaping () -> Void) {
        self.call=call;self.presentation=presentation;store=call.permissionStore;preferences=call.preferences;tasks=call.tasks
        dictation=call.companionDictation
        self.voice=voice;self.openMain=openMain
    }
    private func label(_ key:String)->String { InterfaceLanguage.text(key,locale:store.interfaceLocale) }
    private struct Target:Equatable { let profile:String;let session:String?;let revision:UInt64 }
    private var target:Target { .init(profile:store.profile,session:call.session,revision:presentation.revision) }
    private func accepts(_ owner:Target)->Bool { presentation.visible && !presentation.dragging && target == owner }
    private var configuring:Bool { operation != nil }
    private var translating:Bool { store.companionTranslations.contains(where:\.running) }
    private var locked:Bool { call.busy || translating || configuring }
    private var holdsInteraction:Bool {
        let awaitingReply = call.busy && presentation.speech == nil
        return awaitingReply || hasDecision || call.pendingQuestion != nil || translating || configuring || dictation.voice.active || store.companionSettingsBusy || store.companionChoosingWorkspace || messageError != nil || store.companionInput.hasPayload || !store.companionInput.selection.isEmpty || imagePreview != nil
    }
    private var m:ClawdSurfaceMetrics { .init(bodyWidth:presentation.bodyWidth) }
    private var pane:Bool { imagePreview != nil || !presentation.inline }
    private var showInput:Bool { !pane && (presentation.composing || messageError != nil) || presentation.lens == .tasks && taskTarget != nil }
    private var primaryStops:Bool { taskTarget == nil && call.busy && !store.companionInput.hasPayload }
    private var hasDecision:Bool { call.hasPendingDecision }
    private var width:CGFloat {
        if pane || hasDecision { return min(356,max(318,m.width+100)) }
        if showInput || hasImageGeneration { return max(236,min(300,m.width+70)) }
        if response.count>38 || response.contains("\n") { return max(236,min(300,m.width+148)) }
        let natural=(response as NSString).size(withAttributes:[.font:ClawdTypography.nsFont(13)]).width+30
        return min(300,max(speechActions ? 148:96,natural))
    }
    private var textWidth:CGFloat { width-26 }
    private var liveSpeech: ClawdCompanionPresentation.Speech? {
        guard presentation.visible, presentation.lens == .reply, call.medium == .text, call.showingLiveReply, let row = call.currentConversation else { return nil }
        return .init(turnID: row.turnID, text: row.reply, hasImage: row.hasImageGeneration, running: row.running, speed: preferences.clawdBubbleSpeed)
    }
    private var responseTurn: String? { presentation.lens == .reply ? presentation.speech?.turnID : call.currentConversation?.turnID }
    private var response:String { presentation.lens == .reply ? presentation.speech?.text ?? "" : call.currentConversation?.reply ?? "" }
    private var hasImageGeneration:Bool { presentation.lens == .reply ? presentation.speech?.hasImage == true : call.currentConversation?.hasImageGeneration == true }
    private var showsResponse:Bool { !response.isEmpty || hasImageGeneration }
    private var responseHeight:CGFloat { min(hasImageGeneration ? 230:showInput ? 76:116,max(18,responseWebHeight>0 ? responseWebHeight:ClawdBubblePages.height(response,size:13,width:textWidth))) }
    private var speechActions:Bool { !pane && !showInput && (presentation.pointerHolding || hasDecision) }
    private var compactSpeech:Bool { !pane && !showInput && !speechActions }
    private var showsThinking: Bool { !showsResponse && !hasDecision && call.busy }
    private var providerSkin: ClawdProviderSkin {
        guard store.mode == .code else { return .plaude }
        switch store.codeProvider {
        case .codex: return .codexDragon
        case .antigravity: return .antigravityCat
        case .pi: return .plaude
        }
    }
    private var shownTaskBookmarks: [ClawdBackgroundTask] {
        guard showInput else { return [] }
        return call.ownedTasks.filter { !presentation.dismissedTaskDeliveries.contains($0.deliveryID) }
    }
    private var contextHeight:CGFloat {
        let heights:[CGFloat]=[shownTaskBookmarks.isEmpty ? 0:28,showsResponse ? responseHeight:showsThinking ? 24:0,
            !showInput || store.companionTranslations.isEmpty ? 0:24,
            !showInput || response.isEmpty ? 0:0.5,call.pendingPermissions.isEmpty ? 0:permissionHeight,
            call.pendingQuestion == nil ? 0:min(240,questionHeight)].filter{$0>0}
        return heights.reduce(0,+)+CGFloat(max(0,heights.count-1))*7
    }
    private var inputHeight:CGFloat { min(74,max(24,editorHeight)) }
    private var composerHeight:CGFloat {
        let rows:[CGFloat]=[store.companionInput.selection.isEmpty ? 0:32,store.companionInput.files.isEmpty ? 0:28,inputHeight,28].filter{$0>0}
        return rows.reduce(0,+)+CGFloat(rows.count-1)*7
    }
    private var messageError:String? { dictation.voice.error ?? notice ?? store.companionInputError ?? call.error ?? call.replyFailure?.message }
    private var contentBudget:CGFloat { max(40,presentation.maximumHeight-36-(showInput ? composerHeight:24)-(pane ? 29:0)-(messageError == nil ? 0:39)-21) }
    private var viewport:CGFloat {
        let wanted:CGFloat=imagePreview != nil ? 240:presentation.reading ? 280:presentation.lens == .history ? min(230,max(40,CGFloat(store.companionHistory.count)*48)):pane ? 230:contextHeight
        return min(contentBudget,wanted)
    }
    private var surfaceSize:CGSize {
        var heights:[CGFloat]=[viewport,showInput ? composerHeight:0]
        if pane { heights.append(28) }
        if messageError != nil { heights.append(32) }
        if pane && !showInput || speechActions { heights.append(28) }
        return CGSize(width:width,height:heights.reduce(0,+)+(compactSpeech ? 0:CGFloat(heights.count-1)*7)+36)
    }
    private var room:some View {
        VStack(alignment:.leading,spacing:compactSpeech ? 0:7) {
            if pane { navigation }
            ScrollView(.vertical) {
                VStack(alignment:.leading,spacing:pane || !showsResponse ? 0:7) {
                    ClawdCompanionTranscript(store:store,session:call.session,visible:presentation.visible && (presentation.reading || !pane && showsResponse),compact:!presentation.reading,compactTurnID:responseTurn,onHeight:{responseWebHeight=$0},onRead:read,onPreview:showPreview)
                        .frame(width:textWidth,height:presentation.reading ? viewport:!pane && showsResponse ? responseHeight:0)
                        .modifier(ClawdTextOverflowFade(edges:.init(bottom:!pane && responseWebHeight>responseHeight+0.5),depth:12))
                        .opacity(presentation.reading || !pane && showsResponse ? 1:0).clipped()
                        .allowsHitTesting(presentation.reading || !pane && showsResponse).accessibilityHidden(pane && !presentation.reading)
                    if presentation.visible && !presentation.reading {
                        if presentation.inline { context.frame(maxWidth:.infinity).fixedSize(horizontal:false,vertical:true) }
                        else { auxiliaryPage.frame(height:viewport) }
                    }
                }
            }.frame(width:textWidth,height:viewport).scrollIndicators(contextHeight>viewport ? .automatic:.hidden)
            if let error=messageError {
                HStack(spacing:6) {
                    CDSIcon(symbol:"WarningCircle",size:13).foregroundStyle(providerSkin.bubbleAccent)
                    Text(label(error)).font(Theme.sans(11)).foregroundStyle(ClawdChrome.secondary).lineLimit(2)
                    Spacer(minLength:2)
                    if dictation.voice.error != nil { small(.close,"关闭听写错误",action:dictation.cancel) }
                    else if call.replyFailure?.retryable == true { Button(label("重试"),action:call.retryReply).buttonStyle(ClawdButtonStyle(emphasis:.secondary,radius:7)).font(Theme.sans(11,weight:.medium)) }
                }
                .padding(.horizontal,8)
                .frame(height:32)
                .background(providerSkin.softAccent.opacity(0.35),in:RoundedRectangle(cornerRadius:8,style:.continuous))
            }
            composer.opacity(showInput ? 1:0)
                .animation(reduced ? nil:AppMotion.state,value:showInput)
                .frame(width:showInput ? textWidth:0,height:showInput ? composerHeight:0,alignment:.topLeading)
                .clipped().allowsHitTesting(showInput).accessibilityHidden(!showInput)
            if pane && !showInput { readingActions }
            else if speechActions { speechControls }
        }
        .frame(width:textWidth).fixedSize(horizontal:false,vertical:true)
        .frame(width:max(0,presentation.drawnSize.width-26),height:max(0,presentation.drawnSize.height-36),alignment:.topLeading).clipped()
        .padding(.horizontal,10).padding(.top,10+(presentation.tailOnTop ? 10:0)).padding(.bottom,10+(presentation.tailOnTop ? 0:10))
        .background { ClawdSurface(tailX:presentation.tailX-3,tailOnTop:presentation.tailOnTop,showsTail:presentation.attached,skin:providerSkin) }
        .padding(3)
        .onChange(of:surfaceSize,initial:true) { _,size in presentation.measure(size) }
        .onChange(of:presentation.maximumHeight) { _,_ in presentation.measure(surfaceSize) }
        .modifier(ClawdSurfaceArrival(event:presentation.arrival,reduced:reduced,anchor:UnitPoint(x:presentation.tailX/max(1,width),y:presentation.tailOnTop ? 0:1)))
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .foregroundStyle(ClawdChrome.ink)
    }
    private var observedRoom: some View {
        room
        .onChange(of:call.session) { _,_ in responseWebHeight=0;approval=nil;notice=nil;operation=nil;imagePreview=nil;presentation.conversationChanged() }
        .onChange(of:responseTurn) { _,_ in responseWebHeight=0 }
        .onChange(of:liveSpeech,initial:true) { _, value in if let value { presentation.receiveSpeech(value) } }
        .onChange(of:call.busy,initial:true) { _, busy in presentation.setReplyBusy(busy) }
        .onChange(of:holdsInteraction,initial:true) { _,value in presentation.retained=value;presentation.touch() }
        .onChange(of:call.pendingDecisionID,initial:true) { _,value in
            if value != nil, call.medium == .text { presentation.showDecision() }
        }
    }
    var body: some View {
        observedRoom
        .onChange(of:store.companionInput.text) { _,_ in presentation.touch() }
        .onChange(of:store.profile) { _,_ in dictation.cancel() }
        .onChange(of:dictation.voice.phase) { _,phase in
            if phase == .idle, showInput { presentation.onRequestEditorFocus?() }
        }
        .onChange(of:store.isDictating) { _,active in if active { dictation.cancel() } }
        .onChange(of:store.botVoice?.active == true || store.duetVoice != nil) { _,active in if active { dictation.cancel() } }
        .onChange(of:store.companionTranslations.count) { old,value in if value>old,presentation.visible { read() } }
        .onAppear { preview.dismiss = { returnToInput() } }
        .overlay { if let file=imagePreview { AttachmentImagePreview(file:file,images:previewImages,dismiss:{imagePreview=nil;if imagePreviewReading { presentation.navigate(.reading) } else { returnToInput() } }).environmentObject(store) } }
        .environmentObject(store).environment(\.clawdControlSound,presentation.controlSound).accessibilityIdentifier("clawd.companion")
        .allowsHitTesting(presentation.visible && !presentation.dragging).accessibilityHidden(!presentation.visible || presentation.dragging)
    }
    @ViewBuilder private var context:some View {
        VStack(alignment:.leading,spacing:7) {
            taskBookmarks
            if showsThinking {
                ClawdThinkingIndicator(reduced:reduced,skin:providerSkin).frame(width:24,height:24).frame(maxWidth:.infinity).accessibilityLabel(label("仍在生成回复"))
            }
            if showInput && !store.companionTranslations.isEmpty {
                Button(action:read) { HStack { Text(label("翻译")).font(ClawdTypography.font(11));Spacer();ClawdSymbol(kind:.read).frame(width:12,height:12) } }.buttonStyle(ClawdButtonStyle())
            }
            if showInput && !response.isEmpty { ClawdChrome.line.opacity(0.5).frame(height:0.5) }
            if !call.pendingPermissions.isEmpty { ClawdCallPermissionPane(call:call,measured:{permissionHeight=max(34,$0-20.5)}) }
            ClawdCallQuestionPane(call:call,maximumHeight:240,measured:{questionHeight=$0})
        }
    }
    private var navigation:some View {
        HStack(spacing:6) {
            small(.back,"返回输入",action:returnToInput)
            Text(label(presentation.reading ? "对话记录":presentation.lens == .history ? "对话历史":presentation.lens == .tasks ? "后台任务":presentation.lens == .music ? "音乐播放器":"预览"))
                .font(ClawdTypography.font(11,small:true)).foregroundStyle(ClawdChrome.secondary)
            Spacer(minLength:0)
            if presentation.lens == .history {
                Button { call.newTextConversation(); returnToInput() } label: {
                    CDSIcon(symbol:"Add",size:12).frame(width:28,height:28)
                }.buttonStyle(ClawdButtonStyle()).disabled(locked)
                    .help(label("新对话")).accessibilityLabel(label("新对话")).accessibilityIdentifier("clawd.companion.new")
            }
            small(.open,"在主窗口继续",action:openMain)
            small(.close,"收起面板",action:presentation.collapse)
        }.frame(height:28)
    }
    private var auxiliaryPage:some View {
        let page=presentation.lens
        return ZStack(alignment:.topLeading) {
            destination(page).id(page)
                .modifier(SelectionPageInteraction(selection:Binding(get:{presentation.lens},set:{presentation.navigate($0)}),destination:page))
                .transition(reduced ? .identity:.opacity.combined(with:.offset(y:3)))
        }.animation(reduced ? nil:AppMotion.state,value:page)
    }
    @ViewBuilder private func destination(_ page:ClawdCompanionPresentation.Lens)->some View {
        switch page {
        case .history: history
        case .tasks: ClawdCallTaskShelf(tasks:call.tasks)
        case .music: ClawdCallMusicShelf(music:call.music)
        case .preview: ClawdArtifactBubble(model:preview)
        case .conversation,.reply,.reading: EmptyView()
        }
    }
    private var composer:some View {
        VStack(alignment:.leading,spacing:7) {
            if !store.companionInput.selection.isEmpty {
                HStack(spacing:5) {
                    CDSIcon(symbol:"Quote",size:11).foregroundStyle(ClawdChrome.secondary)
                    Text(store.companionInput.selection).font(ClawdTypography.font(10,small:true)).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
                    small(.close,"移除引用") { store.companionInput.selection="" }
                }
            }
            if !store.companionInput.files.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing:6) {
                        ForEach(store.companionInput.files) { file in
                            if let artifact=LocalArtifact(url:file.url) {
                                HStack(spacing:3) {
                                    Button { showPreview(artifact,store.companionInput.files.compactMap{LocalArtifact(url:$0.url)}) } label: {
                                        HStack(spacing:4) { if artifact.isImage { AttachmentImageThumbnail(file:artifact).frame(width:28,height:24) } else { CDSIcon(symbol:"File",size:12) };Text(artifact.name).font(ClawdTypography.font(10,small:true)).lineLimit(1).frame(maxWidth:min(76,max(30,textWidth-66))) }
                                    }.buttonStyle(ClawdButtonStyle())
                                    small(.close,"移除附件") { store.companionInput.files.removeAll{$0.id == file.id} }
                                }
                            }
                        }
                    }
                }.frame(height:28).scrollIndicators(.hidden)
            }
            let activeRole = call.character ?? call.defaultCharacter
            let basePlaceholder = taskTarget == nil
                ? (activeRole.map { $0.displayName + " · " + label("说点什么…") } ?? label("说点什么…"))
                : label("给这个任务补充要求…")
            ClawdQuickEditor(text:editorText,height:$editorHeight,placeholder:dictation.voice.active ? label(dictation.voice.status) : basePlaceholder,submit:submit,
                fontSize:12,minHeight:24,maxHeight:74,enabled:showInput && !dictation.voice.active && !translating && !call.assistantEnding && !call.historyLoading,
                pasteAttachments:store.pasteCompanionAttachments,onEditingChanged:{ if call.medium == .text { call.typingInput=$0 && presentation.visible && showInput } })
                .frame(height:min(74,max(24,editorHeight))).onTapGesture { presentation.pin() }
            ZStack {
                composerControls.opacity(dictation.voice.active ? 0:1)
                    .allowsHitTesting(!dictation.voice.active).accessibilityHidden(dictation.voice.active)
                if dictation.voice.active {
                    HStack(spacing:5) {
                        ClawdVoiceMeter(level:dictation.voice.level,phase:dictation.voice.phase,reduced:reduced)
                            .frame(maxWidth:.infinity).frame(height:12)
                        small(.close,"取消听写",action:dictation.cancel)
                        ClawdButton { dictation.finish() } label: {
                            CDSIcon(symbol:"Check",size:14).frame(width:28,height:28)
                        }.buttonStyle(ClawdButtonStyle(emphasis:.accent,skin:providerSkin)).disabled(dictation.voice.phase == .finishing)
                            .help(label("完成听写")).accessibilityLabel(label("完成听写"))
                    }
                }
            }.frame(height:28)
        }
        .onDrop(of:[.fileURL],isTargeted:nil) { providers in
            let owner=target
            for provider in providers { _ = provider.loadObject(ofClass:URL.self) { url,_ in if let url { DispatchQueue.main.async { guard accepts(owner),showInput else { return };do { try store.addCompanionAttachments([url]);presentation.pin() } catch { notice=error.localizedDescription } } } } }
            return !providers.isEmpty
        }
    }
    private var composerControls: some View {
        HStack(spacing:5) {
            if !response.isEmpty { small(.read,"阅读完整回复",action:read) }
            moreMenu
            if call.session != nil { modelMenu }
            Spacer(minLength:3)
            if translating { small(.stop,"停止翻译") { store.companionTranslationRequest.stop() } }
            else {
                if taskTarget == nil { small(.phone,"转为语音通话",action:voice) }
                if store.companionInput.hasPayload || primaryStops {
                    small(.microphone,"语音输入",action:startDictation).disabled(call.historyLoading || call.assistantEnding)
                }
                let title = label(primaryStops ? "停止生成":store.companionInput.hasPayload ? "发送":"语音输入")
                ClawdButton { if primaryStops { call.interrupt() } else if store.companionInput.hasPayload { submit() } else { startDictation() } } label: {
                    ClawdSymbol(kind:primaryStops ? .stop:store.companionInput.hasPayload ? .send:.microphone).frame(width:13,height:13).frame(width:28,height:28)
                }.buttonStyle(ClawdButtonStyle(emphasis:.accent,radius:14))
                    .animation(reduced ? nil:AppMotion.state,value:primaryStops)
                    .animation(reduced ? nil:AppMotion.state,value:store.companionInput.hasPayload)
                    .disabled(configuring || call.historyLoading || call.assistantEnding || (store.companionInput.hasPayload && !store.isConnected))
                    .help(title).accessibilityLabel(title).accessibilityIdentifier("clawd.companion.send")
            }
        }
    }
    private var editorText: Binding<String> {
        Binding(get: {
            let draft = store.companionInput.text
            return dictation.voice.active ? dictation.preview(after:draft) : draft
        }, set: { if !dictation.voice.active { store.companionInput.text = $0 } })
    }

    private func startDictation() {
        guard presentation.visible, !presentation.dragging, showInput, !call.voiceCall,
              !configuring, !translating, !call.historyLoading, !call.assistantEnding,
              call.session != nil || !call.busy else { return }
        if (NSApp.keyWindow?.firstResponder as? ComposerTextView)?.hasMarkedText() == true { return }
        presentation.pin()
        dictation.start(.button)
    }
    private var readingActions:some View {
        HStack(spacing:6) {
            moreMenu
            Spacer()
            if call.busy { small(.stop,"停止生成",action:call.interrupt) }
            small(.phone,"转为语音通话",action:voice)
            small(.reply,"返回输入",action:returnToInput)
        }.frame(height:28)
    }
    private var speechControls:some View {
        HStack(spacing:3) {
            if showsResponse { small(.read,"阅读完整回复",action:read) }
            if call.busy { small(.stop,"停止生成",action:call.interrupt) }
            else if !call.ownedTasks.isEmpty {
                Button { open(.tasks) } label: { CDSIcon(symbol:"Checklist",size:12).frame(width:28,height:28) }
                    .buttonStyle(ClawdButtonStyle()).accessibilityLabel(label("后台任务"))
            }
            Spacer(minLength:0)
            small(.reply,"返回输入",action:returnToInput)
            small(.close,"收起面板",action:presentation.collapse)
        }.frame(height:28)
    }
    private var moreMenu:some View {
        let owner=target
        return ReferenceMenuButton(accessibilityLabel:label("添加附件"),items:moreItems,minimumWidth:156,presentation:.sourceWindow,onPresentationChange:{presentation.setMenu("attachments",open:$0);if $0 { presentation.controlSound(.pop) }},onSelect:{ if accepts(owner) { route($0) } }) {
            CDSIcon(symbol:"Add",size:14).frame(width:28,height:28)
        }.accessibilityIdentifier("clawd.companion.attach")
    }
    private var moreItems:[ReferenceMenuItem] {
        [.init(id:"attach",title:label("添加附件")),.init(id:"capture",title:label("圈选屏幕"),enabled:!locked)]
    }
    private func route(_ id:String) {
        presentation.controlSound(.select)
        switch id {
        case "attach":attach()
        case "capture":presentation.capture?()
        default:break
        }
    }
    private func open(_ lens:ClawdCompanionPresentation.Lens) { presentation.pin();presentation.navigate(lens) }
    private func read() { presentation.pin();presentation.navigate(.reading) }
    private func returnToInput() { presentation.navigate(.conversation);presentation.show(pin:true) }
    private func small(_ kind:ClawdSymbol.Kind,_ title:String,action:@escaping ()->Void)->some View {
        ClawdButton { guard presentation.visible,!presentation.dragging else { return };action() } label: { ClawdSymbol(kind:kind).frame(width:13,height:13).frame(width:28,height:28) }.buttonStyle(ClawdButtonStyle()).help(label(title)).accessibilityLabel(label(title))
    }
    private var modelMenu: some View {
        let owner=target
        return ReferenceMenuButton(accessibilityLabel: label("模型与权限"), items: menuItems, minimumWidth: 230, presentation: .sourceWindow,
            onPresentationChange: { visible in
                presentation.setMenu("model",open:visible)
                if visible,let session=owner.session {
                    let menu=store.referenceMenu?.id
                    Task { let result=try? await store.companionApproval(session);if accepts(owner),store.referenceMenu?.id == menu { approval=result } }
                }
            },onSelect:{ if accepts(owner) { configure($0,owner:owner) } }) {
            CDSIcon(symbol:"Settings",size:14).frame(width:28,height:28).help(label("模型与权限"))
        }.disabled(locked || (call.session == nil && store.companionConfiguration.isNull))
    }
    private var menuItems: [ReferenceMenuItem] {
        var rows: [ReferenceMenuItem] = []
        if !store.companionConfiguration.isNull {
            let selected = store.companionConfiguration["foregroundModel"].string
            rows.append(.init(id: "model:", title: label("跟随默认"), checked: selected.isEmpty))
            rows += store.companionModelChoices(call.session).map {
                .init(id: "model:" + $0.id, title: $0.displayName, checked: selected == $0.id)
            }
        }
        if call.session != nil {
            if !rows.isEmpty { rows.append(.divider) }
            rows += ApprovalMode.allCases.map { .init(id: "approval:" + $0.rawValue, title: label($0 == .off ? "本会话免确认" : $0 == .manual ? "逐次确认" : "智能确认"), checked: approval?.mode == $0) }
        }
        return rows
    }
    private func configure(_ id: String,owner:Target) {
        guard accepts(owner), !locked else { return }
        let pending=UUID();operation=pending
        Task { defer { if operation == pending { operation=nil } }; do {
            if id.hasPrefix("model:") { try await store.selectCompanionTextModel(String(id.dropFirst(6)), session: owner.session) }
            if id.hasPrefix("approval:"), let session = owner.session, let mode = ApprovalMode(rawValue: String(id.dropFirst(9))) { let result=try await store.companionApproval(session, mode: mode);if accepts(owner) { approval=result } }
        } catch { if accepts(owner) { notice = error.localizedDescription } } }
    }
    private var history: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(store.companionHistory) { row in
                        Button { call.openHistory(row.id); returnToInput() } label: {
                            HStack(spacing: 9) {
                                CDSIcon(symbol:store.sessionRecords[row.id]?.isVoiceCallHistory == true ? "Phone" : "Chat",size:12)
                                    .foregroundStyle(ClawdChrome.secondary).accessibilityHidden(true)
                                Text(row.title).font(Theme.sans(13)).lineLimit(2)
                                Spacer()
                                if row.id == call.session { CDSIcon(symbol: "Check", size: 12) }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(9).contentShape(Rectangle())
                        }.buttonStyle(ReferenceButtonStyle(radius: 8)).disabled(locked)
                    }
                }
            }
        }
    }
    private var taskTarget: ClawdBackgroundTask? {
        guard presentation.lens == .tasks else { return nil }
        return call.tasks.items.first { $0.id == call.tasks.selectedID }
    }
    @ViewBuilder private var taskBookmarks: some View {
        let tasks=shownTaskBookmarks
        if !tasks.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 7) {
                    ForEach(tasks) { task in
                        HStack(spacing: 4) {
                            Button { presentation.pin();call.tasks.selectedID=task.id;presentation.navigate(.tasks) } label: {
                                HStack(spacing: 5) {
                                    if task.active { ClawdTaskBadge(running:true,reduced:reduced).frame(width:12,height:6) }
                                    else { CDSIcon(symbol:task.status == "completed" ? "Check":"WarningCircle",size:11) }
                                    Text(task.title).font(Theme.sans(10)).lineLimit(1).frame(maxWidth:130)
                                }.padding(.leading,7).frame(height:27)
                            }.buttonStyle(.plain).help(label(task.statusLabel))
                            if !task.active { Button { presentation.dismissedTaskDeliveries.insert(task.deliveryID) } label: { CDSIcon(symbol:"X",size:9).frame(width:22,height:27) }.buttonStyle(ReferenceButtonStyle(radius:7)).accessibilityLabel(label("收起任务书签")) }
                        }.background(Theme.hover,in:RoundedRectangle(cornerRadius:8)).foregroundStyle(Theme.secondary)
                    }
                }
            }.scrollIndicators(.hidden).frame(height:28)
        }
    }
    private func submit() {
        guard presentation.visible,!presentation.dragging,showInput,!dictation.voice.active,!translating,!configuring else { return }; presentation.pin();notice=nil;store.companionInputError=nil
        if let task=taskTarget {
            let input=store.companionInput,text=input.text.trimmingCharacters(in:.whitespacesAndNewlines)
            guard input.hasPayload else { return }
            let pending=UUID(),owner=target;operation=pending
            Task {
                defer { if operation == pending { operation=nil } }
                let success=await store.sendCallTaskInput(.init(text:input.prompt(text),files:input.files),to:task,clearComposer:false)
                if success {
                    if store.companionInput.text == input.text,store.companionInput.files.map(\.id) == input.files.map(\.id),store.companionInput.selection == input.selection { store.companionInput = .init() }
                } else if accepts(owner) { notice=store.callTaskControlErrors[task.id] ?? "任务补充未能提交，请重试" }
            }
        } else {
            guard store.companionInput.hasPayload else { return }
            presentation.submitted(after:call.currentConversation?.turnID);call.submitCompanionInput()
        }
    }
    private func attach() {
        let owner=target
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        if panel.runModal() == .OK,accepts(owner) { do { try store.addCompanionAttachments(panel.urls); presentation.pin() } catch { notice = error.localizedDescription } }
    }
    private func showPreview(_ file: LocalArtifact, _ related: [LocalArtifact]) {
        presentation.pin()
        if file.isImage { imagePreviewReading=presentation.reading;imagePreview = file; previewImages = related.filter(\.isImage) }
        else { preview.artifacts = related; preview.artifactIndex = related.firstIndex(where: { $0.id == file.id }) ?? 0; presentation.navigate(.preview) }
    }
}


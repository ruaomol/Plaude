import SwiftUI
import PiKit

/// One native call owner. The phone, task sheet and island reuse its draft and decision transactions.
@MainActor struct ClawdCallView: View {
    private typealias Lens = ClawdCallPhoneSurface.Lens
    @ObservedObject var call: ClawdCallController
    @ObservedObject private var voice: VoiceInput
    @ObservedObject private var preferences: InterfacePreferences
    @ObservedObject private var music: ClawdCallMusic
    @ObservedObject private var presentation: ClawdCallIslandPresentation
    @ObservedObject private var skinState = ClawdProviderSkinState.shared
    let close: () -> Void
    var minimize: (() -> Void)?
    var toCompanion: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @ObservedObject private var tasks: ClawdCallTasks
    @Namespace private var selection
    private enum Sheet { case menu, account }
    @ViewState private var sheet: Sheet?
    @ViewState private var captions = true
    @ViewState private var making = false

    @ViewState private var hiddenCard: String?
    @ViewState private var typing = false
    @ViewState private var lens = Lens.conversation
    @ViewState private var renderedLens = Lens.conversation
    @ViewState private var sceneVisible = true
    @ViewState private var characterSelectorOpen = false
    @FocusState private var editorFocused: Bool

    init(call: ClawdCallController, close: @escaping () -> Void, minimize: (() -> Void)? = nil, presentation: ClawdCallIslandPresentation? = nil, toCompanion: (() -> Void)? = nil) {
        self.tasks = call.tasks; self.call = call; self.voice = call.voice; self.preferences = call.preferences; self.music = call.music; self.close = close; self.minimize = minimize
        self.presentation = presentation ?? ClawdCallIslandPresentation()
        self.toCompanion = toCompanion
    }

    private func label(_ key: String) -> String { InterfaceLanguage.text(key) }
    private var reduced: Bool { systemReduced || preferences.motion == "reduced" }
    private var motion: Animation? { reduced ? nil : AppMotion.panel }
    private var enabled: Bool { call.phase == .connected && !call.assistantEnding }
    private var stageAvailable: Bool { call.character != nil && call.voiceCall && ClawdCallStageAssets.installed }
    private var stageSelected: Bool { stageAvailable && presentation.liveStageLifetime == call.lifetime }
    private var showingLiveStage: Bool { stageSelected && !characterSelectorOpen }
    private var reviewingShare: Bool { call.screenAnnotationReview || call.screenAnnotationRecording || call.screenSelectionTranslation != nil }
    private var openCamera: (() -> Void)? {
        guard call.phase == .connected, !call.hasPendingDecision, !call.assistantEnding else { return nil }
        return { presentation.showCamera() }
    }

    var body: some View {
        attachStageLifecycle(attachTypingLifecycle(activeCallSurface))
    }

    @ViewBuilder
    private var activeCallSurface: some View {
        if stageSelected, let role = call.character {
            ClawdCallPhoneSurface(
                call: call,
                voice: voice,
                music: music,
                presentation: presentation,
                role: role,
                reduced: reduced,
                motion: motion,
                lens: $lens,
                renderedLens: $renderedLens,
                sceneVisible: $sceneVisible,
                typing: $typing,
                characterSelectorOpen: $characterSelectorOpen,
                editorFocused: $editorFocused,
                changeLens: changeLens,
                submitTyped: submitTyped,
                close: close,
                minimize: minimize,
                toCompanion: toCompanion,
                openCamera: openCamera
            )
            .frame(minWidth: 320, minHeight: 360)
            .environment(\.plaudeReduceMotion, reduced)
            .onAppear {
                ClawdWebPortraitCache.shared.prewarmCallCharacters(skin: skinState.active)
                if !call.hasPendingDecision, call.screenShare.sharing || reviewingShare {
                    lens = .sharing
                    renderedLens = .sharing
                }
                syncLiveStageFlags(for: lens)
            }
            .onDisappear {
                if call.medium == .voice, !call.screenAnnotationReview { call.typingInput = false }
            }
        } else {
            phone
        }
    }

    private func syncLiveStageFlags(for value: Lens) {
        let active = stageSelected
        let nextMusic = active && value == .music
        let nextDrawer = active && (value == .tasks || value == .sharing || value == .approval)
        if presentation.liveStageMusic != nextMusic { presentation.liveStageMusic = nextMusic }
        if presentation.liveStageCompactDrawer != nextDrawer { presentation.liveStageCompactDrawer = nextDrawer }
    }

    private func attachTypingLifecycle<V: View>(_ content: V) -> some View {
        content
            .onChange(of: skinState.active) { _, newSkin in
                ClawdWebPortraitCache.shared.prewarmCallCharacters(skin: newSkin)
            }
            .onChange(of: call.phase) { _, phase in if phase == .ended { withAnimation(motion) { typing = false } } }
            .onChange(of: call.typed) { _, text in
                guard stageSelected, !text.isEmpty, !typing, !reviewingShare else { return }
                withAnimation(motion) { typing = true; if lens != .sharing { lens = .conversation } }
            }
            .onChange(of: typing) { _, value in
                guard stageSelected else { return }
                if call.voiceCall, presentation.mode == .conversation, !call.screenAnnotationReview { call.typingInput = value && editorFocused }
            }
            .onChange(of: editorFocused) { _, value in
                guard stageSelected else { return }
                if call.voiceCall, presentation.mode == .conversation, !call.screenAnnotationReview { call.typingInput = typing && value }
            }
            .task(id: typing) { if stageSelected { await handleTypingTask() } }
            .onChange(of: call.medium) { _, medium in if medium == .text { typing = false; editorFocused = false } }
            .onChange(of: presentation.mode) { _, mode in if mode != .conversation { editorFocused = false } }
            .onChange(of: lens) { _, value in
                if stageSelected { withAnimation(motion) { renderedLens = value } }
            }
    }

    private func attachStageLifecycle<V: View>(_ content: V) -> some View {
        content
            .onChange(of: call.pendingDecisionID, initial: true) { _, id in
                presentation.decisionChanged(id)
                if id != nil, !presentation.permissionCollapsed { show(nil); changeLens(.approval) }
                else if lens == .approval { changeLens(.conversation) }
            }
            .onChange(of: presentation.permissionCollapsed) { _, collapsed in
                guard call.hasPendingDecision else { return }
                if !collapsed { changeLens(.approval) }
                else if lens == .approval { changeLens(.conversation) }
            }
            .onChange(of: call.canSwitchVoice) { _, allowed in if !allowed { characterSelectorOpen = false } }
            .onChange(of: call.character, initial: true) { _, character in
                if character == nil, presentation.liveStageLifetime != nil {
                    presentation.setLiveStage(nil)
                    if lens == .sharing { changeLens(.conversation) }
                }
            }
            .onChange(of: lens) { _, value in
                if call.hasPendingDecision { presentation.setPermissionVisible(value == .approval) }
                if value != .conversation { characterSelectorOpen = false }
                syncLiveStageFlags(for: value)
            }
            .onChange(of: presentation.liveStageLifetime) { _, _ in
                syncLiveStageFlags(for: lens)
            }
            .onChange(of: reviewingShare) { _, reviewing in
                if reviewing, !call.hasPendingDecision {
                    changeLens(.sharing)
                }
            }
            .onChange(of: presentation.liveStageSharingRequest) { _, _ in
                guard stageSelected, !call.hasPendingDecision else { return }
                changeLens(.sharing)
            }
            .onChange(of: call.screenShare.error) { _, error in
                if error != nil, !call.hasPendingDecision { changeLens(.sharing) }
            }
            .background(Button("") {
                if sheet != nil { show(nil) }
                else if characterSelectorOpen { withAnimation(motion) { characterSelectorOpen = false } }
                else if lens == .approval { withAnimation(motion) { lens = .conversation } }
                else if typing { typing = false }
                else if making { showMake(false) }
                else if lens != .conversation { changeLens(.conversation) }
                else if showingLiveStage { presentation.setLiveStage(nil) }
                else if call.active { call.end() } else { close() }
            }.keyboardShortcut(.escape, modifiers: []).hidden())
    }

    private func handleTypingTask() async {
        if typing {
            await Task.yield()
            guard !Task.isCancelled, typing, call.voiceCall, presentation.mode == .conversation,
                  lens == .conversation || lens == .sharing else { return }
            editorFocused = true
        } else { editorFocused = false }
    }

    private func changeLens(_ next: Lens) {
        guard next != lens || making, !call.screenAnnotationRecording || next == .approval else { return }
        if lens == .sharing && next != .sharing, call.screenAnnotationReview { call.keepScreenAnnotationDraft() }
        withAnimation(reduced ? nil : CallPaper.out) { sheet = nil; making = false; lens = next; typing = false }
    }

    private func submitTyped() {
        guard enabled, !call.hasPendingDecision, call.canSendTyped(asTask: lens == .tasks) else { return }
        call.sendTyped(asTask: lens == .tasks)
        typing = false
        if lens != .conversation { changeLens(.conversation) }
    }

    private func show(_ next: Sheet?) {
        if next != nil { typing = false }
        withAnimation(reduced ? nil : CallPaper.out) { sheet = next }
    }

    private func showMake(_ visible: Bool) {
        if visible { changeLens(.conversation) }
        withAnimation(reduced ? nil : CallPaper.out) { making = visible; typing = false; sheet = nil }
    }

    private func addTask() {
        tasks.selectedID = nil
        changeLens(.tasks)
        show(nil)
        typing = true
    }

    // The public deck uses a 456 × 944 phone. Keep its alignment and
    // relative widths at desktop sizes, compressing vertical space first.
    private var phone: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let small = size.height < 510
            let radius: CGFloat = small ? 28 : 40
            let shell = RoundedRectangle(cornerRadius: radius, style: .circular)
            let drawer = min(350, (size.width * 0.83).rounded())
            ZStack(alignment: .topLeading) {
                if sheet == .menu {
                    menu(small: small).frame(width: drawer, height: size.height)
                        .transition(.move(edge: .leading))
                }
                ZStack(alignment: .topTrailing) {
                    phonePage(small: small, size: size)
                        .allowsHitTesting(sheet == nil).accessibilityHidden(sheet != nil)
                    if sheet != nil {
                        Button { show(nil) } label: {
                            Color.black.opacity(sheet == .menu ? 0.46 : 0.12).contentShape(Rectangle())
                        }.buttonStyle(.plain).transition(.opacity)
                            .accessibilityLabel(label("关闭")).accessibilityIdentifier("clawd.call.overlay.dismiss")
                    }
                    if sheet == .account {
                        accountMenu
                            .frame(width: min(size.width - 32, 242))
                            .padding(.top, small ? 66 : 102).padding(.trailing, 15)
                            .transition(reduced ? .identity : .opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing))
                                .combined(with: .offset(y: -7)))
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(shell)
                .offset(x: sheet == .menu ? drawer : 0)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Theme.adaptive(0xe9e8e3, 0x242421))
            .clipShape(shell)
            .overlay(shell.stroke(CallPaper.outline, lineWidth: 0.8).allowsHitTesting(false))
            .foregroundStyle(Theme.text)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(skinState.active.mascotName)
            .environment(\.plaudeReduceMotion, reduced)
            .onAppear {
                ClawdWebPortraitCache.shared.prewarmCallCharacters(skin: skinState.active)
                if reviewingShare && !call.hasPendingDecision { lens = .sharing }
            }
            .onDisappear { if call.medium == .voice, !call.screenAnnotationReview { call.typingInput = false } }
        }.frame(minWidth: 320, minHeight: 360)
    }

    private func phonePage(small: Bool, size: CGSize) -> some View {
        let inset: CGFloat = size.width < 346 ? 10 : small ? 12 : 15
        let panel = making || lens == .tasks
        return VStack(spacing: 0) {
            header(small: small, width: size.width)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, small ? 10 : 22)
                .padding(.bottom, small ? 8 : panel ? 5 : 12)
                .padding(.horizontal, inset)
                .background(CallPaper.page)
                .background(WindowDragArea(preservesResizeEdges: true, manual: true))
                .zIndex(1)
            scene(small: small)
                .padding(.horizontal, panel ? inset + 2 : inset)
                .padding(.top, panel ? (small ? 6 : 15) : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            if !reviewingShare {
                if making {
                    Button(action: addTask) {
                        CallPhoneIcon(.plus, 23).foregroundStyle(CallPaper.page)
                            .frame(width: 49, height: 49).background(Theme.text, in: Circle())
                    }.buttonStyle(.plain).shadow(color: .black.opacity(0.18), radius: 8, y: 5)
                        .accessibilityLabel(label("添加任务")).accessibilityIdentifier("clawd.call.make.new")
                        .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, inset + 2)
                } else {
                    ClawdCallComposer(call: call, typing: $typing, captions: $captions, caption: presentation.caption, enabled: enabled && !call.hasPendingDecision,
                                      small: small || size.width < 368, taskMode: lens == .tasks, submit: submitTyped,
                                      music: music, playing: lens == .music)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, inset)
                }
            }
            dock(small: small || size.width < 368)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 460)
                .padding(.horizontal, inset)
                .padding(.top, small ? 8 : 15)
                .padding(.bottom, small ? 12 : size.height < 650 ? 19 : 35)
        }
        .frame(width: size.width, height: size.height)
        .background(panel ? CallPaper.panel : CallPaper.page)
    }

    private func header(small: Bool, width: CGFloat) -> some View {
        // Hero proportions: 86:54. Spend spare height on the thread; narrow
        // portrait windows still have enough height for a full-size center.
        let tight = width < 346
        let side: CGFloat = tight ? 34 : width < 380 || small ? 38 : width >= 440 ? 54 : 46
        let initials = String(call.permissionStore.profile.prefix(2)).uppercased()
        // The mark is the primary presence, not a thumbnail inside a toolbar.
        // Keep it mounted and centered while controls and timer change width.
        let diameter: CGFloat = small ? 60 : width >= 440 ? 86 : 76
        return ZStack {
                ClawdPhoneCallStrip(call: call, diameter: diameter, tight: tight, compact: width < 380,
                                    reduced: reduced, minimize: minimize, close: close,
                                    approval: call.hasPendingDecision && lens != .approval ? { changeLens(.approval) } : nil)
                CallDuetInk(activity: call.activity, reduced: reduced)
                    .frame(width: diameter * 0.72, height: diameter * 0.6)
                    .frame(width: diameter, height: diameter)
                    .callPaper(radius: diameter / 2)
                    .overlay(WindowDragArea(preservesResizeEdges: true, manual: true))
                    .accessibilityElement(children: .ignore).accessibilityLabel("Duet")
                    .accessibilityIdentifier("clawd.call.duet")
                HStack {
                    Button { show(.menu) } label: {
                        CallPhoneIcon(.menu, 21).foregroundStyle(Theme.text).frame(width: side, height: side)
                    }.buttonStyle(CallPaperButton()).callPaper(radius: side / 2)
                        .accessibilityLabel(label("菜单")).accessibilityIdentifier("clawd.call.menu")
                    Spacer(minLength: 0)
                    Button { show(.account) } label: {
                        Text(verbatim: initials.isEmpty || initials == "DE" && call.permissionStore.profile == "default" ? label("我") : initials)
                            .font(Theme.sans(14, weight: .semibold)).foregroundStyle(Theme.text)
                            .frame(width: side, height: side)
                    }.buttonStyle(CallPaperButton()).callPaper(radius: side / 2)
                        .accessibilityLabel(label("通话控制")).accessibilityIdentifier("clawd.call.account")
                }
        }
    }

    private func menu(small: Bool) -> some View {
        VStack(alignment: .leading, spacing: small ? 6 : 13) {
            HStack(spacing: 7) {
                CallPhoneIcon(.mark, 32)
                Text("Plaude").font(Theme.sans(20, weight: .semibold))
            }.padding(.leading, 6).padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) { Rectangle().fill(CallPaper.outline).frame(height: 0.8) }
            drawerItem(.channels, "全部消息", "小 C", "conversation.menu") { show(nil); changeLens(.conversation) }
                .background(lens == .conversation && !making ? CallPaper.selected : .clear, in: RoundedRectangle(cornerRadius: 20))
            drawerItem(.channel, "后台任务", "当前通话", "tasks.menu") {
                show(nil); tasks.selectedID = nil; changeLens(.tasks)
            }
            .background(lens == .tasks ? CallPaper.selected : .clear, in: RoundedRectangle(cornerRadius: 20))
            .overlay(alignment: .leading) {
                Path { p in
                    p.move(to: CGPoint(x: -15, y: 8))
                    p.addQuadCurve(to: CGPoint(x: -1, y: 25), control: CGPoint(x: -15, y: 26))
                }.stroke(CallPaper.quiet.opacity(0.45), lineWidth: 1.25)
            }.padding(.leading, 34)
            drawerItem(.plus, "添加任务", nil, "task.new", action: addTask).padding(.leading, 34)
            Spacer(minLength: 0)
            HStack {
                if let toCompanion {
                    Button(action: toCompanion) {
                        CDSIcon(symbol: "Chat", size: 18).frame(width: 44, height: 44)
                    }.buttonStyle(CallPaperButton()).callPaper(radius: 22)
                        .help(label("转为文字陪伴")).accessibilityLabel(label("转为文字陪伴"))
                        .accessibilityIdentifier("clawd.call.to-companion")
                }
                Spacer()
                Button { show(nil); changeLens(.music) } label: {
                    CDSIcon(symbol: "Headphones", size: 19).frame(width: 44, height: 44)
                }.buttonStyle(CallPaperButton()).callPaper(radius: 22)
                    .help(label("音乐播放器")).accessibilityLabel(label("音乐播放器")).accessibilityIdentifier("clawd.call.music")
            }
        }.padding(.horizontal, 19).padding(.top, small ? 28 : 86).padding(.bottom, small ? 18 : 36)
            .background(Theme.adaptive(0xe9e8e3, 0x242421))
            .accessibilityElement(children: .contain).accessibilityIdentifier("clawd.call.drawer")
    }

    private func drawerItem(_ glyph: CallPhoneIcon.Glyph, _ title: String, _ subtitle: String?, _ id: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                CallPhoneIcon(glyph, 21)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label(title)).font(Theme.sans(16.5, weight: .medium))
                    if let subtitle { Text(label(subtitle)).font(Theme.sans(11)).foregroundStyle(CallPaper.quiet) }
                }
                Spacer(minLength: 0)
            }.foregroundStyle(Theme.text).padding(.horizontal, 10).frame(height: 48)
        }.buttonStyle(ReferenceButtonStyle(radius: 20)).accessibilityIdentifier("clawd.call." + id)
    }

    private var accountMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label("通话控制")).font(Theme.sans(12)).foregroundStyle(CallPaper.quiet)
                .padding(.horizontal, 12).padding(.vertical, 9)
            accountRow("扬声器", call.speakerControlMuted ? "已静音" : "开启",
                       call.speakerControlMuted ? "SpeakerSlash" : "Speaker", call.toggleSpeaker)
            accountRow("字幕", captions ? "开启" : "关闭", "captions") { captions.toggle() }
        }.padding(7).background(CallPaper.card, in: RoundedRectangle(cornerRadius: 21))
            .shadow(color: .black.opacity(0.2), radius: 21, y: 8)
            .accessibilityElement(children: .contain).accessibilityIdentifier("clawd.call.account.sheet")
    }

    private func accountRow(_ title: String, _ value: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label(title)).font(Theme.sans(16))
                Spacer()
                Text(label(value)).font(Theme.sans(12)).foregroundStyle(CallPaper.quiet)
            }.padding(.horizontal, 12).frame(height: 45).contentShape(Rectangle())
        }.buttonStyle(ReferenceButtonStyle(radius: 12)).accessibilityIdentifier("clawd.call." + id)
    }

    private func scene(small: Bool) -> some View {
        GeometryReader { geometry in
            ZStack {
                if making {
                    CallMakeShelf(items: call.ownedTasks, pins: $presentation.phonePins) { item in
                        tasks.selectedID = item.id
                        changeLens(.tasks)
                    }.transition(reduced ? .identity : .opacity.combined(with: .offset(y: 12)))
                } else {
                switch lens {
                case .conversation, .approval:
                    VStack(spacing: 6) {
                        ClawdCallThread(call: call, tasks: tasks, hiddenCard: $hiddenCard) { item in
                            guard call.ownedTasks.contains(where: { $0.deliveryID == item.deliveryID }) else { return }
                            if item.needsAttention { tasks.open(item) }
                            else { tasks.selectedID = item.id; changeLens(.tasks) }
                        }.id(call.lifetime)
                        if lens == .approval {
                            if call.pendingPermissions.isEmpty {
                                ClawdCallQuestionPane(call: call, maximumHeight: min(240, max(64, geometry.size.height - 36)))
                            } else {
                                ClawdCallPermissionPane(call: call, maximumHeight: min(112, max(64, geometry.size.height - 12)), collapse: { changeLens(.conversation) })
                            }
                        }
                    }
                case .tasks:
                    ClawdCallTaskShelf(tasks: tasks, owner: call)
                        .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 16)))
                case .music:
                    ClawdCallMusicShelf(music: music, layout: geometry.size.height < 175 ? .strip : .standard)
                        .padding(geometry.size.height < 145 ? 6 : 14).callPaper(radius: 21, fill: CallPaper.card, lifted: false)
                        .transition(reduced ? .identity : .move(edge: .bottom))
                case .sharing:
                    ScrollView {
                        ClawdCallSharingContent(call: call, share: call.screenShare, layout: .strip, choose: call.screenShare.choose)
                            .padding(12).callPaper(radius: 18, fill: CallPaper.card, lifted: false)
                    }.scrollIndicators(.hidden).transition(reduced ? .identity : .move(edge: .bottom))
                }
                }
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private func dock(small: Bool) -> some View {
        let size: CGFloat = small ? 44 : 54
        let share = call.screenShare
        let chat = !making && lens != .tasks
        return HStack(spacing: small ? 14 : 19) {
            HStack(spacing: 0) {
                tab(chat, title: "消息", id: "conversation", size: size, glyph: chat ? .chatOn : .chat) {
                    changeLens(.conversation)
                }
                tab(lens == .tasks, title: "后台任务", id: "tasks", size: size,
                    glyph: lens == .tasks ? .tasksOn : .tasks, count: call.ownedTasks.badgeCount) {
                    tasks.selectedID = nil
                    changeLens(.tasks)
                }
                tab(making, title: "任务成果", id: "make", size: size, glyph: .make) { showMake(true) }
            }.padding(4).callPaper(radius: size / 2)
            Button {
                if lens == .sharing { changeLens(.conversation) }
                else if share.sharing || share.error != nil || call.hasScreenAnnotationDraft { changeLens(.sharing) }
                else { share.choose() }
            } label: {
                CallPhoneIcon(.desk, 27).foregroundStyle(Theme.text).frame(width: size, height: size)
                    .overlay(alignment: .topTrailing) {
                        if share.sharing { Circle().fill(Theme.text).frame(width: 7, height: 7).padding(7) }
                    }
            }.buttonStyle(CallPaperButton(selected: lens == .sharing))
                .callPaper(radius: size / 2).disabled(!enabled || call.screenAnnotationRecording)
                .accessibilityIdentifier("clawd.call.screen-share")
                .accessibilityValue(share.source?.title ?? label("未共享"))
                .accessibilityLabel(label(share.sharing ? "管理屏幕共享" : "共享屏幕"))
                .help(label(share.sharing ? "管理屏幕共享" : "共享屏幕"))
        }
    }

    private func tab(_ active: Bool, title: String, id: String, size: CGFloat,
                     glyph: CallPhoneIcon.Glyph, count: Int = 0, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CallPhoneIcon(glyph, 27).foregroundStyle(active ? Theme.text : Theme.secondary)
                .overlay(alignment: .topTrailing) {
                    if count > 0 { CallTaskCount(count: count).offset(x: 8, y: -5) }
                }
                .frame(maxWidth: .infinity).frame(height: size - 8)
                .background {
                    if active { Capsule().fill(CallPaper.selected).matchedGeometryEffect(id: "tab", in: selection) }
                }
        }.buttonStyle(CallPaperButton()).disabled(call.screenAnnotationRecording)
            .help(label(title)).accessibilityLabel(label(title)).accessibilityIdentifier("clawd.call." + id)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}


/// A single continuous backing extends out of the mark. The center is a
/// physical cutout in the hit area, not a thumbnail inside the control bar.
/// No paired action ever moves just because the microphone state changed.
@MainActor private struct ClawdPhoneCallStrip: View {
    @ObservedObject var call: ClawdCallController
    let diameter: CGFloat
    let tight: Bool
    let compact: Bool
    let reduced: Bool
    let minimize: (() -> Void)?
    let close: () -> Void
    let approval: (() -> Void)?
    private var connected: Bool { call.phase == .connected }
    private var ended: Bool { call.phase == .ended }
    private var muted: Bool { call.microphoneMuted }
    private var size: CGFloat { tight ? 30 : compact ? 32 : 35 }
    private var wing: CGFloat {
        if ended { return compact ? 44 : 53 }
        if connected { return tight ? 70 : compact ? 76 : 85 }
        return minimize == nil ? 48 : size * 2 + 8
    }
    private func label(_ key: String) -> String { InterfaceLanguage.text(key) }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: tight ? 0 : 2) {
                if connected {
                    Button(action: call.toggleMicrophone) {
                        Group {
                            if muted { CDSIcon(symbol: "MicrophoneSlash", size: 17) }
                            else { CallPhoneIcon(.mic, 19) }
                        }.foregroundStyle(Theme.text).frame(width: size, height: size)
                    }.buttonStyle(CallPaperButton(selected: muted))
                        .transition(.opacity)
                        .disabled(call.assistantEnding)
                        .help(label(muted ? "取消静音" : "静音"))
                        .accessibilityLabel(label(muted ? "取消静音" : "静音"))
                        .accessibilityAddTraits(muted ? .isSelected : [])
                        .accessibilityIdentifier(muted ? "clawd.call.MicrophoneSlash" : "clawd.call.Microphone")
                }
                if let approval {
                    Button(action: approval) { CDSIcon(symbol: "Shield", size: 16).frame(width: size, height: size) }
                        .buttonStyle(CallPaperButton(selected: true))
                        .accessibilityIdentifier("clawd.call.approval").accessibilityLabel(label("处理确认"))
                        .help(label("处理确认"))
                } else {
                    clock
                }
            }.frame(width: wing)
            Color.clear.frame(width: diameter, height: 1).accessibilityHidden(true)
            HStack(spacing: compact ? 2 : 4) {
                if !ended, let minimize {
                    Button(action: minimize) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 13, weight: .medium)).frame(width: size, height: size)
                    }.buttonStyle(CallPaperButton()).help(label("收为灵动岛"))
                        .accessibilityLabel(label("收为灵动岛")).accessibilityIdentifier("clawd.call.island")
                        .transition(.opacity)
                }
                Button {
                    call.handlePhoneButton(close: close)
                } label: {
                    CDSIcon(symbol: "Phone", size: 16).rotationEffect(.degrees(call.canRedial ? 0 : 135))
                        .frame(width: size, height: size)
                }.buttonStyle(CallPaperButton(primary: true)).help(label(call.canRedial ? "再打一次" : "挂断"))
                    .accessibilityIdentifier("clawd.call.hangup").accessibilityLabel(label(call.canRedial ? "再打一次" : "挂断"))
            }.frame(width: wing)
        }
        .fixedSize()
        .padding(.vertical, 4)
        .callPaper(radius: (size + 8) / 2)
        .animation(reduced ? nil : CallPaper.out, value: call.phase)
        .animation(reduced ? nil : .easeOut(duration: 0.15), value: muted)
        .accessibilityElement(children: .contain).accessibilityIdentifier("clawd.call.control-strip")
    }

    private var clock: some View {
        Group {
            if call.phase == .dialing {
                if reduced { Text(verbatim: "–:–").accessibilityLabel(label("正在接通…")) }
                else { DotProgress().accessibilityLabel(label("正在接通…")) }
            } else {
                Text(verbatim: String(format: "%02d:%02d", call.elapsed / 60, call.elapsed % 60))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .font(Theme.sans(tight ? 11 : 12, weight: .medium)).foregroundStyle(Theme.secondary)
        .frame(width: tight ? 34 : compact ? 36 : 39, height: size)
        .overlay(WindowDragArea(preservesResizeEdges: true, manual: true))
        .accessibilityIdentifier("clawd.call.clock")
    }
}

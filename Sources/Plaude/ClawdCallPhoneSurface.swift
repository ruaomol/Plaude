import SwiftUI
import PiKit

/// Full-bleed iPhone-style character call chrome hosted inside `ClawdCallOverlayHost`
/// strictly ABOVE the persistent Live2D `WKWebView`.
///
/// Follows eidolon-sc's CallLayer serenity and elevates it with hover-revealed liquid-glass
/// chrome: when idle/unhovered, utility controls fade softly away so the character portrait,
/// her signature atmospheric aura, and floating subtitles breathe as one unified frame.
@MainActor
struct ClawdCallPhoneSurface: View {
    enum Lens: Equatable { case conversation, tasks, music, sharing, approval }

    @ObservedObject var call: ClawdCallController
    @ObservedObject var voice: VoiceInput
    @ObservedObject var music: ClawdCallMusic
    @ObservedObject var presentation: ClawdCallIslandPresentation
    let role: CompanionCallCharacter
    let reduced: Bool
    let motion: Animation?
    @Binding var lens: Lens
    @Binding var renderedLens: Lens
    @Binding var sceneVisible: Bool
    @Binding var typing: Bool
    @Binding var characterSelectorOpen: Bool
    var editorFocused: FocusState<Bool>.Binding
    let changeLens: (Lens) -> Void
    let submitTyped: () -> Void
    let close: () -> Void
    let minimize: (() -> Void)?
    let toCompanion: (() -> Void)?
    let openCamera: (() -> Void)?

    @ViewState private var hovered = false
    @ViewState private var chromeAwake = false
    @ViewState private var sleepTask: Task<Void, Never>?

    private var palette: ClawdCallStagePalette { ClawdCallStagePalette.forRole(role) }
    private var clock: String { String(format: "%02d:%02d", call.elapsed / 60, call.elapsed % 60) }
    private var enabled: Bool { call.phase == .connected && !call.assistantEnding }
    private var reviewingShare: Bool {
        call.screenAnnotationReview || call.screenAnnotationRecording || call.screenSelectionTranslation != nil
    }
    /// Controls reveal cleanly on pointer hover, during active sub-surfaces, or when status demands attention.
    private var utilityVisible: Bool {
        chromeAwake || characterSelectorOpen || typing || lens != .conversation || call.phase != .connected || call.hasPendingDecision
    }
    private var dockProminent: Bool {
        utilityVisible || call.microphoneMuted || call.speakerControlMuted || call.screenShare.sharing || music.audible
    }
    private func label(_ key: String) -> String { InterfaceLanguage.text(key) }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let narrow = size.width < 368
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

            ZStack {
                // Soft character-tinted top & bottom legibility scrim strictly ABOVE Live2D!
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [palette.deep.opacity(utilityVisible ? 0.50 : 0.34), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 92)

                    Spacer(minLength: 0)

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: palette.deep.opacity(0.42), location: 0.38),
                            .init(color: palette.deep.opacity(0.84), location: 0.78),
                            .init(color: palette.deep.opacity(0.96), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 255)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(reduced ? nil : .easeInOut(duration: 0.35), value: role)
                .animation(reduced ? nil : .easeInOut(duration: 0.25), value: utilityVisible)

                VStack(spacing: 0) {
                    topBar(narrow: narrow)

                    if characterSelectorOpen {
                        characterRibbon
                            .padding(.top, 8)
                            .padding(.horizontal, 14)
                            .transition(reduced ? .opacity : .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.96)))
                    }

                    Spacer(minLength: 8)

                    lowerContent(size: size)
                        .opacity(sceneVisible ? 1 : 0)
                        .offset(y: sceneVisible || reduced ? 0 : 8)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)

                    bottomBar(narrow: narrow)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 18)
                }
                .frame(width: size.width, height: size.height)

                WindowDragArea(excluding: [
                    CGRect(x: 10, y: 10, width: 120, height: 38),
                    CGRect(x: size.width - 170, y: 10, width: 160, height: 38),
                    CGRect(x: 12, y: characterSelectorOpen ? 54 : size.height, width: size.width - 24, height: characterSelectorOpen ? 58 : 0),
                    CGRect(x: 12, y: max(96, size.height - lowerExcludeHeight), width: size.width - 24, height: lowerExcludeHeight)
                ], preservesResizeEdges: true, manual: true)
                .accessibilityHidden(true)
            }
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.24),
                                Color.white.opacity(0.06),
                                palette.bloom.opacity(0.18)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                    .allowsHitTesting(false)
            }
            .onHover { inside in
                hovered = inside
                sleepTask?.cancel()
                sleepTask = nil
                if inside {
                    withAnimation(reduced ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                        chromeAwake = true
                    }
                } else {
                    sleepTask = Task { @MainActor in
                        do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
                        guard !Task.isCancelled, !hovered else { return }
                        withAnimation(reduced ? nil : .easeOut(duration: 0.36)) {
                            chromeAwake = false
                        }
                    }
                }
            }
            .onDisappear { sleepTask?.cancel() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(role.displayName)
    }

    private var lowerExcludeHeight: CGFloat {
        switch renderedLens {
        case .tasks, .sharing, .approval: return 340
        case .music: return 225
        case .conversation: return typing ? 160 : 196
        }
    }

    // MARK: - Top Floating Translucent Header (Hover-Revealed Utility Clusters)

    private func topBar(narrow: Bool) -> some View {
        ZStack {
            // Center: character display name + live status / timer (dead-center at rest, gently
            // shifts -10pt when utility pills reveal so 5-char names like 雪之下雪乃 never crowd 私服|校服).
            VStack(spacing: 1.5) {
                Text(role.displayName)
                    .font(Theme.sans(13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.96))
                    .shadow(color: palette.deep.opacity(0.65), radius: 6, y: 1)
                    .lineLimit(1)

                statusSubline
            }
            .frame(maxWidth: narrow ? 92 : 112)
            .offset(x: utilityVisible ? -10 : 0)
            .animation(reduced ? nil : .easeInOut(duration: 0.24), value: utilityVisible)
            .allowsHitTesting(false)

            HStack(spacing: 4) {
                // Left utility cluster: unified borderless glass pill that glides in on hover.
                HStack(spacing: 1) {
                    if call.active, let minimize {
                        Button {
                            if call.screenAnnotationReview { call.keepScreenAnnotationDraft() }
                            minimize()
                        } label: {
                            CDSIcon(symbol: "Collapse", size: 12.5)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(ClawdCallGlassButtonStyle(subtle: true))
                        .disabled(call.screenAnnotationRecording)
                        .help(label("收起通话"))
                        .accessibilityLabel(label("收起通话"))
                        .accessibilityIdentifier("clawd.call.island")
                    }

                    Button {
                        changeLens(.conversation)
                        presentation.setLiveStage(nil)
                    } label: {
                        Image(systemName: "iphone")
                            .font(.system(size: 12, weight: .medium))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(ClawdCallGlassButtonStyle(subtle: true))
                    .disabled(call.phase != .connected || call.hasPendingDecision || call.assistantEnding || call.screenAnnotationRecording)
                    .help(label("返回普通通话"))
                    .accessibilityLabel(label("返回普通通话"))
                    .accessibilityIdentifier("clawd.call.live-stage")

                    if let toCompanion, call.active {
                        Button(action: toCompanion) {
                            CDSIcon(symbol: "Chat", size: 12)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(ClawdCallGlassButtonStyle(subtle: true))
                        .help(label("转为文字陪伴"))
                        .accessibilityLabel(label("转为文字陪伴"))
                        .accessibilityIdentifier("clawd.call.to-companion")
                    }
                }
                .padding(.horizontal, 2.5)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.22), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                .opacity(utilityVisible ? 1 : 0.001)
                .offset(y: utilityVisible || reduced ? 0 : -4)
                .animation(reduced ? nil : .easeInOut(duration: 0.24), value: utilityVisible)

                Spacer(minLength: 4)

                // Right utility cluster: wardrobe pill (`私服 | 校服`), Camera PiP, Close.
                HStack(spacing: 4) {
                    if call.hasPendingDecision, lens != .approval {
                        Button { changeLens(.approval) } label: {
                            CDSIcon(symbol: call.decisionSymbol, size: 12)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(ClawdCallGlassButtonStyle(accent: palette.accent))
                        .help(label(call.decisionLabel))
                        .accessibilityLabel(label(call.decisionLabel))
                        .accessibilityIdentifier("clawd.call.approval")
                    }

                    ClawdCallGlassWardrobePill(
                        preferences: call.preferences,
                        role: role,
                        reduced: reduced,
                        compact: narrow
                    )

                    HStack(spacing: 1) {
                        if let openCamera {
                            Button(action: openCamera) {
                                Image(systemName: "video")
                                    .font(.system(size: 11, weight: .medium))
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(ClawdCallGlassButtonStyle(subtle: true))
                            .help(label("摄像头模式"))
                            .accessibilityLabel(label("摄像头模式"))
                            .accessibilityIdentifier("clawd.call.camera")
                        }

                        Button(action: close) {
                            CDSIcon(symbol: "X", size: 11)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(ClawdCallGlassButtonStyle(subtle: true))
                        .help(label("关闭"))
                        .accessibilityLabel(label("关闭"))
                        .accessibilityIdentifier("clawd.call.close")
                    }
                    .padding(2)
                    .background(Color.black.opacity(0.22), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                }
                .opacity(utilityVisible ? 1 : 0.001)
                .offset(y: utilityVisible || reduced ? 0 : -4)
                .animation(reduced ? nil : .easeInOut(duration: 0.24), value: utilityVisible)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 13)
    }

    private var statusSubline: some View {
        HStack(spacing: 5) {
            if call.phase == .dialing {
                Text(label("连接中…"))
                    .font(Theme.sans(11))
                    .foregroundStyle(.white.opacity(0.84))
            } else if call.phase == .ended {
                Text(label("通话已结束"))
                    .font(Theme.sans(11))
                    .foregroundStyle(.white.opacity(0.76))
            } else {
                if call.screenShare.sharing {
                    Circle()
                        .fill(Color(red: 0.24, green: 0.88, blue: 0.52))
                        .frame(width: 5.5, height: 5.5)
                        .shadow(color: Color.green.opacity(0.7), radius: 3)
                } else if music.audible {
                    Image(systemName: "headphones")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.bloom)
                }
                Text(clock)
                    .font(Theme.sans(11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.84))
                    .contentTransition(.numericText())
            }
        }
        .shadow(color: palette.deep.opacity(0.65), radius: 4, y: 1)
    }

    // MARK: - Floating Character Ribbon

    private var characterRibbon: some View {
        let roles: [CompanionCallCharacter?] = [nil]
        return HStack(spacing: 4) {
            ForEach(Array(roles.enumerated()), id: \.offset) { _, option in
                let active = option == call.character
                let title = option?.displayName ?? label("小 C")
                Button {
                    withAnimation(reduced ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                        characterSelectorOpen = false
                    }
                    if option != call.character {
                        call.selectCharacter(option)
                    }
                } label: {
                    HStack(spacing: 5) {
                        ClawdWebPortraitImage(
                            url: ClawdCallPortrait.artwork(option),
                            viewport: ClawdCallPortrait.viewport,
                            renderSize: CGSize(width: 24, height: 24)
                        )
                        .frame(width: 17, height: 17)
                        Text(title)
                            .font(Theme.sans(11, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(active ? Color.black.opacity(0.88) : Color.white.opacity(0.90))
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(active ? Color.white.opacity(0.94) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityLabel(title)
            }
        }
        .padding(4)
        .background(palette.deep.opacity(0.76), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
    }

    // MARK: - Lower Frosted Stage (Subtitles / Music / Tasks / Screen Share / Approvals)

    @ViewBuilder
    private func lowerContent(size: CGSize) -> some View {
        switch renderedLens {
        case .conversation:
            subtitleCard
                .frame(maxWidth: 440)

        case .approval:
            VStack(spacing: 10) {
                subtitleCard
                Group {
                    if call.pendingPermissions.isEmpty {
                        ClawdCallQuestionPane(call: call, maximumHeight: 210)
                    } else {
                        ClawdCallPermissionPane(call: call, collapse: { changeLens(.conversation) })
                    }
                }
                .padding(12)
                .background(frostedSheetBackground(cornerRadius: 20))
                .preferredColorScheme(.dark)
            }
            .frame(maxWidth: 440)

        case .music:
            ClawdPhoneMusicCard(
                music: music,
                palette: palette,
                reduced: reduced
            )
            .frame(maxWidth: 420)
            .transition(reduced ? .opacity : .opacity.combined(with: .offset(y: 10)))

        case .tasks:
            VStack(alignment: .leading, spacing: 8) {
                drawerHeader(title: label("后台任务"), symbol: "Checklist") {
                    changeLens(.conversation)
                }
                ClawdCallTaskShelf(tasks: call.tasks, owner: call, layout: .strip, maximumHeight: 196)
            }
            .padding(14)
            .background(frostedSheetBackground(cornerRadius: 22))
            .preferredColorScheme(.dark)
            .frame(maxWidth: 440)
            .transition(reduced ? .opacity : .opacity.combined(with: .offset(y: 12)))

        case .sharing:
            VStack(alignment: .leading, spacing: 10) {
                drawerHeader(title: label("屏幕共享"), symbol: "Screenshare") {
                    changeLens(.conversation)
                }
                if call.screenAnnotationReview || call.screenAnnotationRecording {
                    ClawdCallAnnotationReview(call: call, reservesDismissCorner: false)
                } else if call.screenSelectionTranslation != nil {
                    ClawdCallSelectionTranslationView(call: call)
                } else {
                    ClawdPhoneSharingSheet(
                        call: call,
                        share: call.screenShare,
                        palette: palette,
                        reduced: reduced
                    )
                }
            }
            .padding(14)
            .background(frostedSheetBackground(cornerRadius: 22))
            .preferredColorScheme(.dark)
            .frame(maxWidth: 440)
            .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.97)).combined(with: .offset(y: 12)))
        }
    }

    private func drawerHeader(title: String, symbol: String, closeAction: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            CDSIcon(symbol: symbol, size: 13)
                .foregroundStyle(palette.bloom)
            Text(title)
                .font(Theme.sans(12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
            Spacer(minLength: 4)
            Button(action: closeAction) {
                CDSIcon(symbol: "X", size: 11)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(ClawdCallGlassButtonStyle(subtle: true))
            .accessibilityLabel(label("返回通话"))
        }
    }

    // MARK: - eidolon-sc Frosted Subtitle Card

    @ViewBuilder
    private var subtitleCard: some View {
        if let error = call.error {
            glassSubtitleShell {
                Text(label(error))
                    .font(Theme.sans(13.5))
                    .foregroundStyle(.white.opacity(0.90))
                    .multilineTextAlignment(.center)
            }
        } else if let failure = call.replyFailure {
            glassSubtitleShell {
                VStack(spacing: 10) {
                    Text(label(failure.message))
                        .font(Theme.sans(13))
                        .foregroundStyle(.white.opacity(0.90))
                        .multilineTextAlignment(.center)
                    if failure.retryable {
                        Button(action: call.retryReply) {
                            Text(label("重试"))
                                .font(Theme.sans(12, weight: .medium))
                                .padding(.horizontal, 16)
                                .frame(height: 30)
                        }
                        .buttonStyle(ClawdCallGlassButtonStyle(shape: .capsule, pressedWhite: true))
                        .accessibilityIdentifier("clawd.call.retry")
                    }
                }
            }
        } else if call.phase == .ended {
            glassSubtitleShell {
                VStack(spacing: 4) {
                    Text(label(call.endedByAssistant ? "通话已挂断" : "通话已结束"))
                        .font(Theme.sans(14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.94))
                    Text(clock)
                        .font(Theme.sans(12))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.68))
                }
            }
        } else {
            liveConversationCard
        }
    }

    private var userVoiceActive: Bool {
        call.phase == .connected && !call.microphoneMuted && !call.speaking &&
            (call.activity == .receiving || voice.level >= 0.006)
    }

    @ViewBuilder
    private var liveConversationCard: some View {
        switch call.displayContent {
        case .reply(let text):
            VStack(spacing: 8) {
                glassSubtitleShell {
                    Text(text)
                        .font(Theme.conversation(15.5, family: "serif"))
                        .foregroundStyle(.white.opacity(0.97))
                        .lineSpacing(4)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(call.displayMessageID)
                        .transition(reduced ? .opacity : .opacity.combined(with: .offset(y: 5)))
                }
                .animation(reduced ? nil : AppMotion.panel, value: call.displayMessageID)

                // Show live smooth user waveform immediately when the user starts speaking over a settled caption.
                if userVoiceActive && voice.level >= 0.008 {
                    userVoiceWavePill
                        .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.92)).combined(with: .offset(y: 4)))
                }
            }
            .animation(reduced ? nil : .easeOut(duration: 0.20), value: userVoiceActive && voice.level >= 0.008)

        case .recognizing(let text), .recognized(let text):
            let recognizing: Bool = {
                if case .recognizing = call.displayContent { return true }
                return false
            }()
            glassSubtitleShell {
                VStack(spacing: 8) {
                    Text(text)
                        .font(Theme.sans(14))
                        .foregroundStyle(.white.opacity(0.90))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if recognizing && !call.microphoneMuted && !call.speaking {
                        ClawdPhoneUserWaveLine(
                            level: max(voice.level, 0.012),
                            palette: palette,
                            reduced: reduced,
                            active: true
                        )
                        .frame(width: 148, height: 22)
                    }
                }
            }

        case .thinking:
            HStack(spacing: 7) {
                ClawdPhoneThinkingDots(color: palette.bloom, reduced: reduced)
                    .frame(width: 28, height: 12)
                Text(label(call.activity == .working ? "正在处理…" : "思考中…"))
                    .font(Theme.sans(12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(palette.deep.opacity(0.58), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))

        case .signal:
            if userVoiceActive {
                userVoiceWavePill
                    .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
            } else {
                // Keep quiet space uncluttered when idle so the full-bleed portrait shines.
                Color.clear.frame(height: 0)
            }
        }
    }

    private var userVoiceWavePill: some View {
        ClawdPhoneUserWaveLine(
            level: voice.level,
            palette: palette,
            reduced: reduced,
            active: true
        )
        .frame(width: 176, height: 30)
        .padding(.vertical, 2)
    }

    private func glassSubtitleShell<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(frostedSheetBackground(cornerRadius: 22))
            .shadow(color: palette.deep.opacity(0.35), radius: 18, y: 6)
    }

    private func frostedSheetBackground(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return ZStack {
            shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
            shape.fill(palette.deep.opacity(0.54))
            shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.22), Color.white.opacity(0.06)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.6
            )
        }
    }

    // MARK: - Bottom Floating Liquid-Glass Dock (Auto-Settles Quietly When Unhovered!)

    @ViewBuilder
    private func bottomBar(narrow: Bool) -> some View {
        if typing && call.phase == .connected {
            typingBar
                .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.96)).combined(with: .offset(y: 8)))
        } else {
            controlDock(narrow: narrow)
                .opacity(dockProminent ? 1 : 0.28)
                .scaleEffect(dockProminent || reduced ? 1 : 0.96)
                .offset(y: dockProminent || reduced ? 0 : 5)
                .animation(reduced ? nil : .spring(response: 0.30, dampingFraction: 0.86), value: dockProminent)
                .transition(reduced ? .opacity : .opacity.combined(with: .offset(y: 6)))
        }
    }

    private var typingBar: some View {
        let ready = !call.typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return HStack(spacing: 8) {
            Button {
                withAnimation(motion) { typing = false }
            } label: {
                CDSIcon(symbol: "X", size: 13)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(ClawdCallGlassButtonStyle(subtle: true))
            .help(label("关闭"))
            .accessibilityLabel(label("关闭"))
            .accessibilityIdentifier("clawd.call.Keyboard")

            ZStack(alignment: .leading) {
                if call.typed.isEmpty {
                    Text(label("输入消息，回车发送…"))
                        .font(Theme.sans(13.5))
                        .foregroundStyle(.white.opacity(0.55))
                        .allowsHitTesting(false)
                }
                TextField("", text: $call.typed)
                    .textFieldStyle(.plain)
                    .font(Theme.sans(13.5))
                    .foregroundStyle(.white)
                    .focused(editorFocused)
                    .onSubmit { submitTyped() }
                    .accessibilityLabel(label("通话文字消息"))
            }

            Button { submitTyped() } label: {
                CDSIcon(symbol: "ArrowUp", size: 14)
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(ClawdCallGlassButtonStyle(pressedWhite: ready, subtle: !ready))
            .disabled(!ready)
            .accessibilityLabel(label("发送"))
        }
        .padding(.horizontal, 6)
        .frame(height: 46)
        .background {
            Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                .overlay(Capsule().fill(palette.deep.opacity(0.56)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
        }
        .shadow(color: palette.deep.opacity(0.36), radius: 16, y: 6)
    }

    private func controlDock(narrow: Bool) -> some View {
        let btnSize: CGFloat = narrow ? 34 : 38
        let iconSize: CGFloat = narrow ? 15 : 16
        let share = call.screenShare

        return HStack(spacing: narrow ? 3 : 5) {
            // Mic
            Button(action: call.toggleMicrophone) {
                CDSIcon(symbol: call.microphoneMuted ? "MicrophoneSlash" : "Microphone", size: iconSize)
                    .frame(width: btnSize, height: btnSize)
            }
            .buttonStyle(ClawdCallGlassButtonStyle(pressedWhite: call.microphoneMuted, subtle: !call.microphoneMuted))
            .disabled(!enabled)
            .help(label(call.microphoneMuted ? "取消静音" : "静音"))
            .accessibilityLabel(label(call.microphoneMuted ? "取消静音" : "静音"))
            .accessibilityAddTraits(call.microphoneMuted ? .isSelected : [])
            .accessibilityIdentifier("clawd.call." + (call.microphoneMuted ? "MicrophoneSlash" : "Microphone"))

            // Speaker
            Button(action: call.toggleSpeaker) {
                CDSIcon(symbol: call.speakerControlMuted ? "SpeakerSlash" : "Speaker", size: iconSize)
                    .frame(width: btnSize, height: btnSize)
            }
            .buttonStyle(ClawdCallGlassButtonStyle(pressedWhite: call.speakerControlMuted, subtle: !call.speakerControlMuted))
            .disabled(call.phase == .ended)
            .help(label(call.speakerTitle))
            .accessibilityLabel(label(call.speakerTitle))
            .accessibilityAddTraits(call.speakerControlMuted ? .isSelected : [])
            .accessibilityIdentifier("clawd.call." + (call.speakerControlMuted ? "SpeakerSlash" : "Speaker"))

            // Screen Share
            Button { changeLens(lens == .sharing ? .conversation : .sharing) } label: {
                CDSIcon(symbol: "Screenshare", size: iconSize)
                    .frame(width: btnSize, height: btnSize)
                    .overlay(alignment: .bottomTrailing) {
                        if share.sharing {
                            Circle()
                                .fill(Color(red: 0.24, green: 0.88, blue: 0.52))
                                .frame(width: 6, height: 6)
                                .padding(5)
                        }
                    }
            }
            .buttonStyle(ClawdCallGlassButtonStyle(pressedWhite: lens == .sharing, subtle: lens != .sharing))
            .disabled(!enabled || call.screenAnnotationRecording)
            .help(label(lens == .sharing ? "返回通话" : share.sharing ? "管理屏幕共享" : "共享屏幕"))
            .accessibilityLabel(label(lens == .sharing ? "返回通话" : share.sharing ? "管理屏幕共享" : "共享屏幕"))
            .accessibilityValue(share.source?.title ?? label("未共享"))
            .accessibilityIdentifier("clawd.call.screen-share")

            // Music (puts on JK wired earphones live!)
            Button { changeLens(lens == .music ? .conversation : .music) } label: {
                CDSIcon(symbol: "Headphones", size: iconSize)
                    .frame(width: btnSize, height: btnSize)
                    .overlay(alignment: .bottomTrailing) {
                        if music.audible && lens != .music {
                            Circle()
                                .fill(palette.bloom)
                                .frame(width: 5.5, height: 5.5)
                                .padding(5)
                        }
                    }
            }
            .buttonStyle(ClawdCallGlassButtonStyle(
                accent: lens == .music ? palette.accent : nil,
                subtle: lens != .music
            ))
            .disabled(call.screenAnnotationRecording)
            .help(label(lens == .music ? "返回通话" : "音乐播放器"))
            .accessibilityLabel(label(lens == .music ? "返回通话" : "音乐播放器"))
            .accessibilityIdentifier("clawd.call.music")

            // Keyboard
            Button {
                withAnimation(motion) {
                    typing.toggle()
                    if lens != .sharing { lens = .conversation }
                }
            } label: {
                CDSIcon(symbol: "Keyboard", size: iconSize)
                    .frame(width: btnSize, height: btnSize)
            }
            .buttonStyle(ClawdCallGlassButtonStyle(pressedWhite: typing, subtle: !typing))
            .disabled(!enabled)
            .help(label("键盘输入"))
            .accessibilityLabel(label("键盘输入"))
            .accessibilityIdentifier("clawd.call.Keyboard")

            // Tasks
            Button { changeLens(lens == .tasks ? .conversation : .tasks) } label: {
                ZStack(alignment: .topTrailing) {
                    CDSIcon(symbol: "Checklist", size: iconSize)
                        .frame(width: btnSize, height: btnSize)
                    if call.tasks.running || call.tasks.unread {
                        Circle()
                            .fill(palette.bloom)
                            .frame(width: 6, height: 6)
                            .padding(6)
                    }
                }
            }
            .buttonStyle(ClawdCallGlassButtonStyle(pressedWhite: lens == .tasks, subtle: lens != .tasks))
            .help(label(lens == .tasks ? "返回通话" : "后台任务"))
            .accessibilityLabel(label(lens == .tasks ? "返回通话" : "后台任务"))
            .accessibilityIdentifier("clawd.call.tasks")

            // Hangup / Redial pill (iconic eidolon-sc & FaceTime crimson capsule!)
            Button {
                if call.canRedial { changeLens(.conversation) }
                call.handlePhoneButton(close: close)
            } label: {
                HStack(spacing: 5) {
                    CDSIcon(symbol: "Phone", size: 15)
                        .rotationEffect(.degrees(call.canRedial ? 0 : 135))
                        .animation(reduced ? nil : AppMotion.panel, value: call.canRedial)
                    if !narrow {
                        Text(label(call.canRedial ? "重拨" : "挂断"))
                            .font(Theme.sans(12.5, weight: .semibold))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, narrow ? 12 : 15)
                .frame(height: btnSize)
            }
            .buttonStyle(ClawdCallGlassButtonStyle(
                shape: .capsule,
                accent: call.canRedial
                    ? Color(red: 0.18, green: 0.72, blue: 0.42)
                    : Color(red: 0.89, green: 0.21, blue: 0.29)
            ))
            .help(label(call.canRedial ? "再打一次" : "挂断"))
            .accessibilityLabel(label(call.canRedial ? "再打一次" : "挂断"))
            .accessibilityIdentifier("clawd.call.hangup")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background {
            Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                .overlay(Capsule().fill(palette.deep.opacity(0.52)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
        }
        .shadow(color: palette.deep.opacity(0.40), radius: 20, y: 8)
    }
}

// MARK: - Unified Liquid-Glass Screen Share Sheet (Zero Clashing Black Cards)

@MainActor
private struct ClawdPhoneSharingSheet: View {
    @ObservedObject var call: ClawdCallController
    @ObservedObject var share: ClawdScreenShare
    let palette: ClawdCallStagePalette
    let reduced: Bool

    private func label(_ key: String) -> String { InterfaceLanguage.text(key) }

    private var hasDraft: Bool { call.hasScreenAnnotationDraft }
    private var draftPages: [ClawdScreenAnnotationPage]? {
        hasDraft ? call.annotationPages : nil
    }
    private var canAnnotate: Bool {
        hasDraft ? call.canReopenScreenAnnotationDraft : (call.startScreenAnnotation != nil && call.canAnnotateScreen)
    }
    private var showAnnotationAction: Bool {
        hasDraft || call.startScreenAnnotation != nil
    }
    private func runAnnotation() {
        if hasDraft { call.reopenScreenAnnotationDraft() }
        else { call.beginScreenAnnotation() }
    }
    private var sourceStatus: String {
        if share.choosing { return label("等待选择来源…") }
        return label(share.sharingStatus)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let error = share.error {
                HStack(alignment: .top, spacing: 7) {
                    CDSIcon(symbol: "WarningCircle", size: 13)
                        .foregroundStyle(palette.bloom)
                        .padding(.top, 1)
                    Text(error)
                        .font(Theme.sans(11.5))
                        .foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.accent.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.bloom.opacity(0.28), lineWidth: 0.5)
                )
                .accessibilityIdentifier("clawd.share.error")
            }

            if share.sharing, let source = share.source {
                activeSourceCard(source)
            } else if showAnnotationAction {
                HStack(spacing: 8) {
                    chooseActionTile
                    annotationActionTile
                }
            } else {
                chooseActionTile
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("clawd.share.panel")
    }

    private var chooseActionTile: some View {
        ClawdPhoneGlassActionTile(
            title: label("共享屏幕"),
            detail: label(share.choosing ? "等待选择来源…" : "窗口或桌面"),
            symbol: "Screenshare",
            tint: palette.bloom,
            highlighted: share.choosing,
            reduced: reduced,
            action: share.choose
        )
        .disabled(!share.callActive || share.choosing)
        .accessibilityIdentifier("clawd.share.choose")
    }

    private var annotationActionTile: some View {
        let title = label(draftPages == nil ? "圈选标注" : "复核圈选")
        let detail = draftPages.map { pages in
            pages.isEmpty ? label("引用草稿") : InterfaceLanguage.format("已圈选 %d 处", pages.count)
        } ?? label("单次截图")
        return ClawdPhoneGlassActionTile(
            title: title,
            detail: detail,
            symbol: draftPages == nil ? "Crop" : "Scroll",
            tint: palette.accent,
            highlighted: draftPages != nil,
            reduced: reduced,
            action: runAnnotation
        )
        .disabled(!canAnnotate || share.choosing)
        .accessibilityIdentifier(draftPages == nil ? "clawd.share.annotate" : "clawd.share.annotation-draft")
    }

    private func activeSourceCard(_ source: ClawdScreenShare.Source) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color(red: 0.24, green: 0.88, blue: 0.52).opacity(0.18))
                        .frame(width: 30, height: 30)
                    CDSIcon(symbol: "Screenshare", size: 14)
                        .foregroundStyle(Color(red: 0.36, green: 0.94, blue: 0.60))
                }
                .overlay(alignment: .bottomTrailing) {
                    Circle()
                        .fill(share.phase == .sharing ? Color(red: 0.24, green: 0.88, blue: 0.52) : palette.bloom)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().strokeBorder(palette.deep, lineWidth: 1.2))
                }
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(share.choosing || share.phase == .starting ? sourceStatus : source.title)
                        .font(Theme.sans(12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .contentTransition(.opacity)
                        .accessibilityLabel(source.title)
                        .accessibilityValue(sourceStatus)
                        .accessibilityIdentifier("clawd.share.source")
                        .help(source.title)
                    Text(sourceStatus)
                        .font(Theme.sans(10.5))
                        .foregroundStyle(.white.opacity(0.60))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    Button(action: share.choose) {
                        CDSIcon(symbol: "ArrowClockwise", size: 12.5)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(ClawdCallGlassButtonStyle(subtle: false))
                    .disabled(share.choosing)
                    .help(label("更换共享内容"))
                    .accessibilityLabel(label("更换共享内容"))
                    .accessibilityIdentifier("clawd.share.choose")

                    Button(action: share.stop) {
                        CDSIcon(symbol: "StopFilled", size: 9.5)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(ClawdCallGlassButtonStyle(accent: Color(red: 0.89, green: 0.21, blue: 0.29)))
                    .help(label("停止共享"))
                    .accessibilityLabel(label("停止共享"))
                    .accessibilityIdentifier("clawd.share.stop")
                }
            }

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(height: 0.5)
                .accessibilityHidden(true)

            HStack(spacing: 6) {
                commentsTogglePill
                intervalsCapsule
                Spacer(minLength: 2)
                if showAnnotationAction {
                    annotationChip
                }
            }
        }
    }

    private var commentsTogglePill: some View {
        let on = share.comments
        let fill: Color = on ? palette.accent.opacity(0.34) : Color.white.opacity(0.08)
        let stroke: Color = on ? palette.bloom.opacity(0.45) : Color.white.opacity(0.12)
        return Button {
            withAnimation(reduced ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
                share.comments.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(on ? palette.bloom : Color.white.opacity(0.32))
                    .frame(width: 6, height: 6)
                Text(label("陪看"))
                    .font(Theme.sans(11, weight: on ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(on ? 0.96 : 0.72))
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(stroke, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label("主动陪看"))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("clawd.share.comments")
    }

    private var intervalsCapsule: some View {
        HStack(spacing: 2) {
            intervalOption(5)
            intervalOption(10)
            intervalOption(20)
        }
        .padding(2)
        .background(Color.white.opacity(0.08), in: Capsule())
        .opacity(share.comments ? 1 : 0.42)
        .disabled(!share.comments)
    }

    private func intervalOption(_ seconds: Int) -> some View {
        let selected = share.reviewInterval == Double(seconds)
        let title = InterfaceLanguage.format("%d秒", seconds)
        let fg: Color = selected ? Color.black.opacity(0.86) : Color.white.opacity(0.76)
        let bg: Color = selected ? Color.white.opacity(0.90) : Color.clear
        return Button {
            withAnimation(reduced ? nil : .spring(response: 0.24, dampingFraction: 0.84)) {
                share.reviewInterval = Double(seconds)
            }
        } label: {
            Text(title)
                .font(Theme.sans(10.5, weight: selected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(fg)
                .padding(.horizontal, 6.5)
                .frame(height: 20)
                .background(bg, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label("观察间隔") + "，" + title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("clawd.share.interval.\(seconds)")
    }

    private var annotationChip: some View {
        let count = draftPages?.count ?? 0
        let hasPages = draftPages != nil
        let fullTitle = label(hasPages ? "复核圈选" : "圈选标注")
        return Button(action: runAnnotation) {
            HStack(spacing: 4) {
                CDSIcon(symbol: hasPages ? "Scroll" : "Crop", size: 11.5)
                    .foregroundStyle(palette.bloom)
                Text(label(hasPages ? "复核" : "标注"))
                    .font(Theme.sans(11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                if count > 0 {
                    Text("\(count)")
                        .font(Theme.sans(10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.bloom)
                }
            }
            .padding(.horizontal, 8.5)
            .frame(height: 24)
            .background(Color.white.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(!canAnnotate || share.choosing)
        .help(fullTitle)
        .accessibilityLabel(fullTitle)
        .accessibilityValue(count > 0 ? InterfaceLanguage.format("已圈选 %d 处", count) : "")
        .accessibilityIdentifier(hasPages ? "clawd.share.annotation-draft" : "clawd.share.annotate")
    }
}

private struct ClawdPhoneGlassActionTile: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    let highlighted: Bool
    let reduced: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(hovered ? 0.30 : 0.20))
                        .frame(width: 34, height: 34)
                    Circle()
                        .strokeBorder(tint.opacity(hovered ? 0.52 : 0.34), lineWidth: 0.6)
                        .frame(width: 34, height: 34)
                    CDSIcon(symbol: symbol, size: 15)
                        .foregroundStyle(.white.opacity(0.96))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.sans(12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.96))
                    Text(detail)
                        .font(Theme.sans(10.5))
                        .foregroundStyle(.white.opacity(0.64))
                        .contentTransition(.opacity)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.86)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
                shape
                    .fill(Color.white.opacity(hovered ? 0.14 : highlighted ? 0.12 : 0.075))
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    (hovered || highlighted ? tint : Color.white).opacity(hovered ? 0.42 : 0.20),
                                    Color.white.opacity(0.06)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.6
                        )
                    }
            }
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(ClawdPhoneSpringTileStyle(reduced: reduced))
        .opacity(enabled ? 1 : 0.42)
        .onHover { inside in
            withAnimation(reduced ? nil : .easeOut(duration: 0.16)) { hovered = inside }
        }
    }
}

private struct ClawdPhoneSpringTileStyle: ButtonStyle {
    let reduced: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduced && configuration.isPressed ? 0.965 : 1)
            .animation(reduced ? nil : .spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

// MARK: - Frosted Dark-Glass Music Now-Playing Card (with Spinning Character Vinyl Disc!)

@MainActor
private struct ClawdPhoneMusicCard: View {
    @ObservedObject var music: ClawdCallMusic
    let palette: ClawdCallStagePalette
    let reduced: Bool
    @ViewState private var draftVolume = 55.0
    @ViewState private var adjusting = false

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                ClawdPhoneVinylDisc(
                    playing: music.audible,
                    hasTrack: music.hasTrack,
                    palette: palette,
                    reduced: reduced
                )
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(music.hasTrack ? music.title : InterfaceLanguage.text("还没有播放"))
                        .font(Theme.sans(13.5, weight: .semibold))
                        .foregroundStyle(music.hasTrack ? .white : .white.opacity(0.68))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                        .accessibilityIdentifier("clawd.music.title")
                    if !music.artist.isEmpty {
                        Text(music.artist)
                            .font(Theme.sans(11.5))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    } else {
                        Text(InterfaceLanguage.text("一起戴着有线耳机听歌吧"))
                            .font(Theme.sans(11))
                            .foregroundStyle(palette.bloom.opacity(0.86))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 3) {
                    musicControl("ArrowCounterClockwise", label: "重播", id: "replay", size: 13) {
                        music.perform("replay")
                    }
                    musicControl(music.audible ? "Pause" : "Play", label: music.audible ? "暂停" : "播放", id: "toggle", size: 14.5, primary: true) {
                        music.perform(music.playing ? "toggle" : "resume")
                    }
                    musicControl("Fastforward", label: "下一首", id: "next", size: 13) {
                        music.perform("next")
                    }
                }
                .disabled(!music.callActive || music.busy || !music.hasTrack)
            }

            HStack(spacing: 8) {
                CDSIcon(symbol: "Speaker", size: 11.5)
                    .foregroundStyle(.white.opacity(0.64))
                Slider(value: $draftVolume, in: 0...100, onEditingChanged: { editing in
                    adjusting = editing
                    music.adjustVolume(draftVolume, editing: editing)
                })
                .tint(palette.bloom)
                .controlSize(.mini)
                .accessibilityLabel(InterfaceLanguage.text("音乐音量"))
                .accessibilityIdentifier("clawd.music.volume")
                Text("\(Int(draftVolume))")
                    .font(Theme.sans(10.5))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.64))
                    .frame(width: 24, alignment: .trailing)
            }
            .disabled(!music.callActive || (music.busy && !adjusting))

            if let error = music.error {
                Text(error)
                    .font(Theme.sans(11))
                    .foregroundStyle(palette.bloom)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
            ZStack {
                shape.fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                shape.fill(palette.deep.opacity(0.56))
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.22), Color.white.opacity(0.07)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.6
                )
            }
        }
        .shadow(color: palette.deep.opacity(0.36), radius: 18, y: 6)
        .onAppear {
            draftVolume = music.volume
            music.start()
        }
        .onChange(of: music.volume) { _, value in
            if !adjusting { draftVolume = value }
        }
        .onChange(of: draftVolume) { _, value in
            if adjusting || abs(value - music.volume) >= 0.5 {
                music.adjustVolume(value, editing: adjusting)
            }
        }
    }

    private func musicControl(_ symbol: String, label: String, id: String, size: CGFloat, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CDSIcon(symbol: symbol, size: size)
                .frame(width: primary ? 34 : 28, height: primary ? 34 : 28)
        }
        .buttonStyle(ClawdCallGlassButtonStyle(pressedWhite: primary, subtle: !primary))
        .accessibilityLabel(InterfaceLanguage.text(label))
        .accessibilityIdentifier("clawd.music." + id)
    }
}

// MARK: - Smooth User Speech Waveform, Spinning Vinyl Disc & Thinking Micro-Visualizers

/// Delicate hairline triple-strand acoustic voiceprint exclusively for USER voice input
/// (never shown during assistant replies; thin responsive oscilloscope/voiceprint ribbons
/// floating cleanly over the lower scrim without any thick stroke or heavy capsule frame).
private struct ClawdPhoneUserWaveLine: View {
    let level: Float
    let palette: ClawdCallStagePalette
    let reduced: Bool
    let active: Bool
    @ViewState private var smoothEnergy: Double = 0.0
    @ViewState private var currentLevel: Float = 0

    private static func mapLevel(_ level: Float) -> Double {
        guard level.isFinite else { return 0 }
        return min(1.0, sqrt(max(0.0, Double(level) - 0.002) * 16.0))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active || reduced)) { timeline in
            Canvas { context, size in
                let t = reduced ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let w = Double(size.width)
                let h = Double(size.height)
                let midY = h * 0.5
                let energy = reduced ? max(0.32, Self.mapLevel(currentLevel)) : max(0.06, smoothEnergy)
                let maxAmp = min(11.5, h * 0.44) * energy

                // 3 ultra-fine interwoven harmonic voiceprint threads (Siri / acoustic ribbon feel).
                let strands: [(freq: Double, speed: Double, phase: Double, ampScale: Double, width: CGFloat, opacity: Double, color: Color)] = [
                    (freq: 5.5, speed: 5.4, phase: 0.0, ampScale: 1.00, width: 0.95, opacity: 0.92, color: .white),
                    (freq: 4.0, speed: -4.1, phase: 1.7, ampScale: 0.74, width: 0.70, opacity: 0.62, color: palette.bloom),
                    (freq: 7.5, speed: 6.8, phase: 3.1, ampScale: 0.48, width: 0.55, opacity: 0.42, color: palette.accent)
                ]

                let steps = 128
                for s in strands {
                    var path = Path()
                    for step in 0...steps {
                        let x = Double(step) / Double(steps)
                        // Center-peaked bell window so both ends feather crisply into a razor-fine baseline.
                        let window = pow(sin(.pi * x), 2.1)
                        let carrier = sin(x * .pi * s.freq - t * s.speed + s.phase)
                        let mod = 0.68 + 0.32 * sin(x * .pi * (s.freq * 0.55) + t * (s.speed * 0.45))
                        let y = midY + carrier * mod * maxAmp * s.ampScale * window
                        let pt = CGPoint(x: x * w, y: y)
                        if step == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    let shading = GraphicsContext.Shading.linearGradient(
                        Gradient(colors: [
                            s.color.opacity(0.0),
                            s.color.opacity(s.opacity * 0.75),
                            s.color.opacity(s.opacity),
                            s.color.opacity(s.opacity * 0.75),
                            s.color.opacity(0.0)
                        ]),
                        startPoint: CGPoint(x: 0, y: midY),
                        endPoint: CGPoint(x: w, y: midY)
                    )
                    context.stroke(
                        path,
                        with: shading,
                        style: StrokeStyle(lineWidth: s.width, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
        .onAppear {
            currentLevel = level
            smoothEnergy = Self.mapLevel(level)
        }
        .onChange(of: level) { _, value in
            currentLevel = value
            if reduced { smoothEnergy = Self.mapLevel(value) }
        }
        .task(id: "\(active)|\(reduced)") {
            guard active, !reduced else { return }
            while !Task.isCancelled {
                let target = Self.mapLevel(currentLevel)
                // Fast attack, graceful release for crisp acoustic responsiveness.
                let k = target > smoothEnergy ? 0.55 : 0.22
                smoothEnergy += (target - smoothEnergy) * k
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Bespoke translucent anime vinyl / CD glass disc medallion tinted to the active character's palette.
private struct ClawdPhoneVinylDisc: View {
    let playing: Bool
    let hasTrack: Bool
    let palette: ClawdCallStagePalette
    let reduced: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduced || !playing)) { timeline in
            let t = (reduced || !playing) ? 0 : timeline.date.timeIntervalSinceReferenceDate
            let angle = (t * 54).truncatingRemainder(dividingBy: 360)
            let glowPulse = playing && !reduced ? (0.34 + 0.14 * sin(t * 2.4)) : (hasTrack ? 0.22 : 0.14)

            ZStack {
                // Soft character ambient aura behind the spinning vinyl disc.
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [palette.bloom.opacity(glowPulse), .clear],
                            center: .center,
                            startRadius: 8,
                            endRadius: 24
                        )
                    )
                    .scaleEffect(playing ? 1.18 : 1.02)

                // Main spinning translucent vinyl body + iridescent specular highlight + grooves.
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    palette.deep.opacity(0.95),
                                    Color.black.opacity(0.72),
                                    palette.deep.opacity(0.88)
                                ],
                                center: .center,
                                startRadius: 4,
                                endRadius: 21
                            )
                        )

                    // Iridescent optical CD / vinyl sheen arc.
                    Circle()
                        .fill(
                            AngularGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: palette.bloom.opacity(0.32), location: 0.12),
                                    .init(color: Color.white.opacity(0.22), location: 0.18),
                                    .init(color: .clear, location: 0.30),
                                    .init(color: .clear, location: 0.50),
                                    .init(color: palette.accent.opacity(0.26), location: 0.64),
                                    .init(color: Color.white.opacity(0.16), location: 0.70),
                                    .init(color: .clear, location: 0.84),
                                    .init(color: .clear, location: 1.0)
                                ],
                                center: .center
                            )
                        )

                    // Fine concentric vinyl record grooves.
                    Circle().strokeBorder(Color.white.opacity(0.11), lineWidth: 0.5).padding(3.5)
                    Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5).padding(7.0)
                    Circle().strokeBorder(palette.bloom.opacity(0.16), lineWidth: 0.5).padding(10.5)

                    // Character-tinted center record label.
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [palette.bloom, palette.accent],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 15, height: 15)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.5))

                    // Delicate white spindle jewel (or music note glyph when idle).
                    if playing {
                        Circle()
                            .fill(Color.white.opacity(0.95))
                            .frame(width: 4.5, height: 4.5)
                            .shadow(color: palette.deep.opacity(0.5), radius: 1)
                    } else {
                        Image(systemName: "music.note")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.96))
                    }
                }
                .frame(width: 38, height: 38)
                .clipShape(Circle())
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.36), palette.bloom.opacity(0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.7
                    )
                )
                .rotationEffect(.degrees(angle))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct ClawdPhoneThinkingDots: View {
    let color: Color
    let reduced: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduced)) { timeline in
            let t = reduced ? 0 : timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    let phase = sin(t * 4.2 - Double(i) * 0.8)
                    Circle()
                        .fill(color.opacity(reduced ? 0.72 : 0.42 + 0.54 * (phase + 1) / 2))
                        .frame(width: 4.5, height: 4.5)
                        .offset(y: reduced ? 0 : -phase * 2.0)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

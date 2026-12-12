import SwiftUI

/// Compact FaceTime / VisionOS-style floating PiP video-call tile hosted strictly ABOVE
/// the shared persistent Live2D `WKWebView` via `ClawdCallOverlayHost`.
///
/// At rest (unhovered): pure uninterrupted portrait + feather-light presence pill + gossamer
/// captions nestled right along the bottom edge so the character stays unobstructed.
/// On hover: airy translucent controls glide smoothly upward while captions gracefully lift
/// just enough to clear the dock.
@MainActor
struct ClawdCallCameraView: View {
    @ObservedObject var call: ClawdCallController
    @ObservedObject var presentation: ClawdCallIslandPresentation
    @ObservedObject private var music: ClawdCallMusic
    @ObservedObject private var share: ClawdScreenShare
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @ViewState private var hovered = false
    @ViewState private var presencePulse = false
    let close: () -> Void

    init(call: ClawdCallController, presentation: ClawdCallIslandPresentation, close: @escaping () -> Void) {
        self.call = call
        self.presentation = presentation
        self.music = call.music
        self.share = call.screenShare
        self.close = close
    }

    private var reduced: Bool { systemReduced || call.preferences.motion == "reduced" }
    private var enabled: Bool { call.phase == .connected && !call.assistantEnding }
    private var palette: ClawdCallStagePalette {
        ClawdCallStagePalette.forRole(call.character ?? .iroha)
    }
    private var clock: String { String(format: "%02d:%02d", call.elapsed / 60, call.elapsed % 60) }
    private var showControls: Bool {
        hovered || call.microphoneMuted || call.speakerControlMuted || share.error != nil
    }
    private var hasCaption: Bool {
        switch call.displayContent {
        case .recognizing(let text), .recognized(let text), .reply(let text):
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default:
            return false
        }
    }
    private var speakingOrListening: Bool {
        call.phase == .connected && (call.speaking || call.inputActivity != .idle)
    }
    private var chromeSpring: Animation? {
        reduced ? nil : .spring(response: 0.34, dampingFraction: 0.84)
    }

    var body: some View {
        GeometryReader { geometry in
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            ZStack {
                if call.character == nil {
                    Theme.canvas
                }

                // Airy character-tinted atmospheric vignette — barely-there at rest, gently
                // deepens only near the bottom edge when captions or hover controls appear.
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [palette.deep.opacity(showControls ? 0.18 : 0.06), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 38)

                    Spacer(minLength: 0)

                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: palette.deep.opacity(showControls ? 0.18 : (hasCaption ? 0.12 : 0.04)), location: 0.45),
                            .init(color: palette.deep.opacity(showControls ? 0.46 : (hasCaption ? 0.28 : 0.12)), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: showControls ? 90 : (hasCaption ? 64 : 40))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(chromeSpring, value: showControls)
                .animation(chromeSpring, value: hasCaption)

                VStack(spacing: 0) {
                    header
                    Spacer(minLength: 0)
                    ZStack(alignment: .bottom) {
                        caption
                            .padding(.bottom, showControls ? 42 : 0)
                        controls
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .animation(chromeSpring, value: showControls)

                WindowDragArea(excluding: dragExclusions(in: geometry.size), manual: true)
                    .accessibilityHidden(true)
            }
            .clipShape(shape)
            .overlay {
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(share.sharing ? 0.32 : (hovered ? 0.24 : 0.17)),
                                Color.white.opacity(0.03),
                                palette.bloom.opacity(share.sharing ? 0.36 : 0.12)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: share.sharing ? 0.95 : 0.55
                    )
                    .allowsHitTesting(false)
            }
            .onHover { inside in
                withAnimation(chromeSpring) {
                    hovered = inside
                }
            }
            .onAppear { syncPresencePulse() }
            .onChange(of: speakingOrListening) { _, _ in syncPresencePulse() }
            .onChange(of: reduced) { _, _ in syncPresencePulse() }
            .environment(\.plaudeReduceMotion, reduced)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label("摄像头模式"))
        .accessibilityIdentifier("clawd.call.camera-window")
    }

    private func dragExclusions(in size: CGSize) -> [CGRect] {
        var rects: [CGRect] = []
        if showControls || share.sharing {
            rects.append(CGRect(x: size.width - 134, y: 5, width: 128, height: 32))
        }
        if showControls {
            rects.append(CGRect(x: size.width / 2 - 60, y: size.height - 48, width: 120, height: 42))
        }
        return rects
    }

    private func syncPresencePulse() {
        guard !reduced, speakingOrListening else {
            presencePulse = false
            return
        }
        withAnimation(.easeInOut(duration: 1.35).repeatForever(autoreverses: true)) {
            presencePulse = true
        }
    }

    /// Feather-light translucent glass shell with directional specular rim (no heavy double-darkened slab).
    private func lightGlass<S: InsettableShape>(_ shape: S, tintOpacity: Double, rimTop: Double = 0.18, shadowOpacity: Double = 0.10) -> some View {
        shape
            .fill(palette.deep.opacity(tintOpacity))
            .overlay {
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.11), Color.white.opacity(0.02), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(rimTop), Color.white.opacity(rimTop * 0.22)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
            }
            .shadow(color: Color.black.opacity(shadowOpacity), radius: 7, x: 0, y: 2.5)
    }

    private var header: some View {
        HStack(spacing: 6) {
            // Ultra-sheer floating presence badge at rest; smoothly expands timer on hover.
            HStack(spacing: 5) {
                Circle()
                    .fill(share.sharing ? Color(red: 0.24, green: 0.88, blue: 0.52) : palette.bloom)
                    .frame(width: 5, height: 5)
                    .scaleEffect(presencePulse ? 1.24 : 1.0)
                    .shadow(color: (share.sharing ? Color.green : palette.accent).opacity(presencePulse ? 0.90 : 0.55), radius: presencePulse ? 4 : 2.5)
                Text(call.character?.displayName ?? "")
                    .font(Theme.sans(11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .shadow(color: Color.black.opacity(0.28), radius: 2, y: 0.5)
                    .lineLimit(1)
                if music.audible {
                    Image(systemName: "headphones")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.bloom)
                } else if hovered {
                    Text(clock)
                        .font(Theme.sans(10))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.76))
                        .transition(reduced ? .opacity : .opacity.combined(with: .move(edge: .trailing)))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background {
                lightGlass(Capsule(), tintOpacity: hovered ? 0.30 : 0.17, rimTop: hovered ? 0.18 : 0.11, shadowOpacity: 0.08)
            }

            Spacer(minLength: 4)

            // Hover-revealed translucent liquid-glass utility pill.
            HStack(spacing: 2) {
                if hovered, let role = call.character {
                    let current = call.preferences.callOutfit(for: role)
                    let next: ClawdCallOutfit = current == .casual ? .uniform : .casual
                    ClawdCameraOutfitPill(
                        title: current == .casual ? label("私服") : label("校服"),
                        helpText: label("服装") + " · " + next.title,
                        reduced: reduced
                    ) {
                        withAnimation(reduced ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                            call.preferences.setCallOutfit(next, for: role)
                        }
                    }
                    .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.88)))
                }

                ClawdCameraScreenShareControl(share: share, disabled: !enabled)

                Button { presentation.showConversation() } label: {
                    CDSIcon(symbol: "ArrowOutSquare", size: 12.5)
                        .frame(width: 23, height: 23)
                }
                .buttonStyle(ClawdCallGlassButtonStyle(subtle: true))
                .help(label("返回 iPhone 模式"))
                .accessibilityLabel(label("返回 iPhone 模式"))
                .accessibilityIdentifier("clawd.call.camera-return")
            }
            .padding(2)
            .background {
                lightGlass(Capsule(), tintOpacity: 0.30, rimTop: 0.18, shadowOpacity: 0.10)
            }
            .opacity(showControls || share.sharing ? 1 : 0.001)
            .scaleEffect(showControls || share.sharing || reduced ? 1 : 0.94, anchor: .topTrailing)
            .offset(y: showControls || share.sharing || reduced ? 0 : -4)
            .animation(chromeSpring, value: showControls)
            .animation(chromeSpring, value: share.sharing)
        }
    }

    @ViewBuilder private var caption: some View {
        switch call.displayContent {
        case .recognizing(let text), .recognized(let text):
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                captionPill(text, input: true)
            }
        case .reply(let text):
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                captionPill(text, input: false)
            }
        default:
            EmptyView()
        }
    }

    private func captionPill(_ text: String, input: Bool) -> some View {
        ClawdIslandRollingCaption(
            text: text,
            font: Theme.conversation(11.5, family: "serif"),
            nsFont: Theme.nsSerif(11.5),
            color: input ? Color.white.opacity(0.84) : Color.white.opacity(0.98),
            lineSpacing: 2,
            maxLines: 2,
            alignment: .center,
            reduced: reduced
        )
        .shadow(color: Color.black.opacity(0.42), radius: 3, x: 0, y: 1)
        .padding(.horizontal, 11)
        .padding(.vertical, 5.5)
        .frame(maxWidth: .infinity)
        .background {
            lightGlass(
                RoundedRectangle(cornerRadius: 14.5, style: .continuous),
                tintOpacity: showControls ? 0.30 : 0.24,
                rimTop: showControls ? 0.18 : 0.13,
                shadowOpacity: 0.10
            )
        }
        .id(call.displayMessageID)
        .transition(
            reduced
                ? .opacity
                : .opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)).combined(with: .offset(y: 6))
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityIdentifier("clawd.call.camera-caption")
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Button(action: call.toggleMicrophone) {
                CDSIcon(symbol: call.microphoneMuted ? "MicrophoneSlash" : "Microphone", size: 13.5)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(ClawdCallGlassButtonStyle(pressedWhite: call.microphoneMuted, subtle: !call.microphoneMuted))
            .disabled(!enabled)
            .help(label(call.microphoneMuted ? "取消静音" : "静音"))
            .accessibilityLabel(label(call.microphoneMuted ? "取消静音" : "静音"))
            .accessibilityIdentifier("clawd.call.camera-mic")

            Button(action: call.toggleSpeaker) {
                CDSIcon(symbol: call.speakerControlMuted ? "SpeakerSlash" : "Speaker", size: 13.5)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(ClawdCallGlassButtonStyle(pressedWhite: call.speakerControlMuted, subtle: !call.speakerControlMuted))
            .help(label(call.speakerTitle))
            .accessibilityLabel(label(call.speakerTitle))
            .accessibilityIdentifier("clawd.call.camera-speaker")

            Button(action: close) {
                CDSIcon(symbol: "Phone", size: 13.5)
                    .rotationEffect(.degrees(135))
                    .frame(width: 34, height: 28)
            }
            .buttonStyle(ClawdCallGlassButtonStyle(shape: .capsule, accent: Color(red: 0.89, green: 0.21, blue: 0.29)))
            .help(label("挂断"))
            .accessibilityLabel(label("挂断"))
            .accessibilityIdentifier("clawd.call.camera-hangup")
        }
        .padding(.horizontal, 4.5)
        .padding(.vertical, 3.5)
        .background {
            lightGlass(Capsule(), tintOpacity: 0.36, rimTop: 0.22, shadowOpacity: 0.16)
        }
        .opacity(showControls ? 1 : 0.001)
        .scaleEffect(showControls || reduced ? 1 : 0.90, anchor: .bottom)
        .offset(y: showControls || reduced ? 0 : 10)
        .blur(radius: showControls || reduced ? 0 : 2.5)
        .animation(chromeSpring, value: showControls)
    }

    private func label(_ key: String) -> String { InterfaceLanguage.text(key) }
}

/// Tactile translucent outfit switcher pill for Camera PiP mode.
@MainActor
private struct ClawdCameraOutfitPill: View {
    let title: String
    let helpText: String
    let reduced: Bool
    let action: () -> Void
    @ViewState private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.sans(9.5, weight: .medium))
                .foregroundStyle(.white.opacity(hovered ? 1.0 : 0.92))
                .padding(.horizontal, 6.5)
                .frame(height: 21)
                .background(Color.white.opacity(hovered ? 0.22 : 0.13), in: Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduced ? nil : .easeOut(duration: 0.14), value: hovered)
        .help(helpText)
    }
}

/// Borderless translucent screen-share toggle for Camera PiP mode, preserving `clawd.call.screen-share`.
@MainActor
private struct ClawdCameraScreenShareControl: View {
    @ObservedObject var share: ClawdScreenShare
    let disabled: Bool
    @ViewState private var showing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func label(_ key: String) -> String { InterfaceLanguage.text(key) }

    var body: some View {
        Button {
            if share.sharing || share.error != nil { showing.toggle() }
            else { share.choose() }
        } label: {
            CDSIcon(symbol: "Screenshare", size: 13)
                .frame(width: 23, height: 23)
                .overlay(alignment: .bottomTrailing) {
                    if share.sharing {
                        Circle()
                            .fill(Color(red: 0.24, green: 0.88, blue: 0.52))
                            .frame(width: 5, height: 5)
                            .padding(2)
                    }
                }
        }
        .buttonStyle(ClawdCallGlassButtonStyle(pressedWhite: share.sharing, subtle: !share.sharing))
        .disabled(disabled)
        .help(label(share.sharing ? "管理屏幕共享" : "共享屏幕"))
        .accessibilityLabel(label(share.sharing ? "管理屏幕共享" : "共享屏幕"))
        .accessibilityValue(share.source?.title ?? label("未共享"))
        .accessibilityIdentifier("clawd.call.screen-share")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            ClawdScreenSharePanel(
                share: share,
                choose: { showing = false; share.choose() },
                stop: { showing = false; share.stop() }
            )
            .padding(12)
            .frame(width: 296)
            .environment(\.plaudeReduceMotion, reduceMotion)
        }
        .onChange(of: share.error) { _, value in if value != nil { showing = true } }
        .onAppear { if share.error != nil { showing = true } }
        .onChange(of: share.callActive) { _, active in if !active { showing = false } }
    }
}

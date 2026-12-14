import SwiftUI

/// Aibo's Talk action is separate from one-shot microphone dictation.
struct DuetTalkButton: View {
    @EnvironmentObject private var store: AppStore
    var compact: Bool = false
    var dismiss: () -> Void = {}
    var body: some View {
        let title = InterfaceLanguage.text("语音通话", locale: store.interfaceLocale)
        Button {
            guard store.mode == .duet else { return }
            dismiss()
            store.startConversationVoice()
        } label: {
            if compact {
                CallPhoneIcon(.talk, 16.5)
                    .frame(width: 30, height: 30)
            } else {
                HStack(spacing: 4) {
                    CallPhoneIcon(.talk, 17)
                    // AiboVoiceFeature / aibo_pile_talk, independent of the Calls library title.
                    Text(verbatim: ["en-US": "Talk", "ja-JP": "話す"][store.interfaceLocale] ?? "通话")
                        .font(Theme.sans(13, weight: .semibold))
                }.fixedSize().padding(.horizontal, 11).frame(height: 31)
            }
        }
        .buttonStyle(CallPaperButton(primary: true))
        .accessibilityIdentifier("duet.call.start")
        .help(title).accessibilityLabel(title)
        .disabled(!store.canStartConversationVoice)
    }
}

// Reserve both wings even while folded. The session title and the center of
// the mark never move when the user toggles the controls.
@MainActor struct CallHeaderLayout {
    let center: CGFloat
    let tight: Bool
    let stacked: Bool
    let width: CGFloat
    let titleEnd: CGFloat

    init(width: CGFloat, leading: CGFloat, trailing: CGFloat = 54) {
        let room = width - leading - trailing
        stacked = room < PhoneCallStrip.conversationWidth(tight: true)
        tight = (stacked ? width - 16 : room) < PhoneCallStrip.conversationWidth(tight: false)
        let barWidth = PhoneCallStrip.conversationWidth(tight: tight)
        let radius = barWidth / 2
        center = stacked ? width / 2 : min(width - trailing - radius, max(width / 2, leading + radius))
        self.width = min(320, max(barWidth, 2 * min(center, width - center) - 16))
        titleEnd = stacked ? width - trailing : center - radius - 8
    }
}

// The view retains only the outgoing presentation while the controls fold.
// Audio, mic, and action ownership still end immediately in AppStore.
struct ConversationCallHeader<Bar: View>: View {
    let call: ConversationVoiceController?
    let layout: CallHeaderLayout
    let locale: String
    @ViewBuilder let bar: (Bool) -> Bar
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var retained: ConversationVoiceController?
    @ViewState private var presented = false

    private var motion: Animation? {
        reduced ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.3)
    }

    var body: some View {
        let display = call ?? retained
        ZStack(alignment: .topLeading) {
            bar(display != nil)
            if let display {
                DuetCallDock(call: display, voice: display.voice, locale: locale,
                             tight: layout.tight, presented: presented)
                    .frame(width: layout.width)
                    .anchorPreference(key: CallNoticeAnchor.self, value: .bounds) { $0 }
                    .padding(.vertical, 4)
                    .padding(.top, layout.stacked ? (display.mode == .chat ? 48 : 60) : 0)
                    .offset(x: layout.center - layout.width / 2)
                    .allowsHitTesting(call === display)
                    .accessibilityHidden(call !== display)
                    .id(display.lifetime)
                    .transition(.identity)
                    .onAppear {
                        retained = display
                        withAnimation(motion) { presented = true }
                    }
            }
        }
        .onChange(of: call?.lifetime) { _, next in
            guard next == nil, let outgoing = retained else { return }
            withAnimation(motion, completionCriteria: .removed) {
                presented = false
            } completion: {
                if retained === outgoing, !presented { retained = nil }
            }
        }
    }
}

private struct DuetCallDock: View {
    @ObservedObject var call: ConversationVoiceController
    @ObservedObject var voice: VoiceInput
    let locale: String
    let tight: Bool
    @Environment(\.plaudeReduceMotion) private var reduced
    let presented: Bool
    @ViewState private var captionVisible = false
    @ViewState private var lastCaption = ""
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }
    private var error: String? { voice.error ?? call.playbackError }
    private var line: String {
        guard presented, !call.controlsCollapsed else { return "" }
        if let error { return ui(error) }
        if call.decision { return ui("需要你的确认") }
        return call.captions ? call.caption : ""
    }

    var body: some View {
        let expanded = presented && !call.controlsCollapsed
        let title = ui(call.controlsCollapsed ? "展开通话" : "收起通话")
        VStack(spacing: 4) {
            ZStack {
                TimelineView(.periodic(from: call.started ?? .now, by: 1)) { tick in
                    let elapsed = call.started.map { max(0, Int(tick.date.timeIntervalSince($0))) } ?? 0
                    PhoneCallStrip(phase: call.started == nil ? .dialing : .connected,
                                   muted: call.muted, micDisabled: call.decision || call.ending || voice.error != nil,
                                   elapsed: elapsed, diameter: DuetMark.diameter, tight: tight, compact: tight,
                                   reduced: reduced, locale: locale, host: .conversation(call), expansion: expanded ? 1 : 0,
                                   toggleMic: call.toggleMic, minimize: nil, hangup: call.end)
                }
                .allowsHitTesting(expanded)
                .accessibilityHidden(!expanded)
                Button(action: call.toggleControls) {
                    CallDuetInk(activity: call.activity, reduced: reduced)
                        .phoneCallMark(diameter: DuetMark.diameter).contentShape(Circle())
                }.buttonStyle(.plain).help(title).accessibilityLabel(title)
                    .accessibilityIdentifier("duet.call.mark")
                    .opacity(presented || call.mode == .duet ? 1 : 0)
            }.frame(height: DuetMark.diameter)
            if !lastCaption.isEmpty {
                HStack(spacing: 6) {
                    Text(verbatim: lastCaption).font(Theme.sans(12.5))
                        .foregroundStyle(error != nil ? Theme.clay : call.receiving || call.transcribing ? Theme.secondary : Theme.text)
                        .multilineTextAlignment(.center).lineLimit(2).truncationMode(.head).help(lastCaption)
                    if error != nil {
                        Button(ui("重试"), action: call.retry).buttonStyle(.link).fixedSize()
                    }
                }.padding(.horizontal, 12).padding(.vertical, 6)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(captionVisible ? 1 : 0)
                    .allowsHitTesting(captionVisible)
                    .accessibilityHidden(!captionVisible)
                    .accessibilityIdentifier("duet.call.caption")
                    .transition(.identity)
            }
        }
        .animation(reduced ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.26), value: call.controlsCollapsed)
        .onChange(of: line, initial: true) { _, next in
            // WKWebView follows the layout height immediately. Keep the last
            // line at its full height until the text itself is transparent.
            if !next.isEmpty {
                lastCaption = next
                if !captionVisible {
                    withAnimation(reduced ? nil : .easeOut(duration: 0.14)) { captionVisible = true }
                }
            } else if captionVisible {
                withAnimation(reduced ? nil : .easeOut(duration: 0.12), completionCriteria: .removed) {
                    captionVisible = false
                } completion: {
                    if !captionVisible { lastCaption = "" }
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("duet.call.island")
    }
}

struct ConversationCallOptions: View {
    @ObservedObject var call: ConversationVoiceController
    let locale: String
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }
    var body: some View {
        VStack(spacing: 3) {
            control("sound", call.quiet ? "打开通话声音" : "关闭通话声音",
                    selected: !call.quiet, action: call.toggleSpeaker) {
                CDSIcon(symbol: call.quiet ? "SpeakerSlash" : "Speaker", size: 16)
            }
            control("captions", call.captions ? "收起字幕" : "展开字幕",
                    selected: call.captions, action: { call.captions.toggle() }) {
                Image(systemName: "captions.bubble").font(.system(size: 14))
            }
        }.padding(6).frame(minWidth: 172)
    }

    private func control<Glyph: View>(_ id: String, _ title: String, selected: Bool = false,
                                      action: @escaping () -> Void, @ViewBuilder glyph: () -> Glyph) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                glyph().frame(width: 20)
                Text(ui(title)).font(Theme.sans(13))
                Spacer(minLength: 8)
                if selected { CDSIcon(symbol: "Check", size: 13) }
            }.padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
        }
            .buttonStyle(SidebarButtonStyle())
            .accessibilityLabel(ui(title)).help(ui(title)).accessibilityIdentifier("duet.call." + id)
    }
}

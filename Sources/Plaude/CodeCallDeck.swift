import SwiftUI

// A call is session-owned. Its shelf never registers as a workspace tool,
// changes the selected tool, or participates in outside-click dismissal.
struct CodeCallDeck: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    var available: CGFloat = 212
    var body: some View {
        VStack(spacing: 0) {
            if let call = store.codeCallDeck {
                CodeCallCards(call: call, voice: call.voice, available: available)
                    .frame(maxWidth: 294)
                    .padding(.horizontal, 12).padding(.top, 5).padding(.bottom, 10)
                    .anchorPreference(key: CallNoticeAnchor.self, value: .bounds) { $0 }
                    .transition(AppMotion.sidePanel(reduced: reduced))
                    .id(call.lifetime)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .animation(reduced ? nil : AppMotion.layout, value: store.codeCallDeck?.lifetime)
    }
}

private struct CodeCallCards: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ObservedObject var call: ConversationVoiceController
    @ObservedObject var voice: VoiceInput
    let available: CGFloat
    @ViewState private var expanded = false
    @ViewState private var controls = false
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: store.interfaceLocale) }
    private func duration(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds))
        return String(format: "%02d:%02d", t / 60, t % 60)
    }
    private var detail: String {
        if let error = voice.error ?? call.playbackError { return ui(error) }
        if call.decision { return ui("需要你的确认") }
        return call.captions ? call.caption : ""
    }
    var body: some View {
        let history = store.codeCallHistory(call)
        let height: CGFloat = detail.isEmpty ? 58 : 98
        let room = max(0, available - height - 8)
        let open = expanded && room >= 44
        VStack(spacing: 7) {
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Button { controls.toggle() } label: {
                        HStack(spacing: 6) {
                            CallDuetInk(activity: call.activity, reduced: reduced).frame(width: 32, height: 29)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ui("语音通话")).font(Theme.sans(13, weight: .semibold)).lineLimit(1)
                                TimelineView(.periodic(from: call.started ?? .now, by: 1)) { tick in
                                    Text(verbatim: call.started.map { duration(tick.date.timeIntervalSince($0)) } ?? "–:–")
                                        .monospacedDigit().font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(ui("通话控制")).accessibilityIdentifier("code.call.options")
                        .popover(isPresented: $controls, arrowEdge: .bottom) {
                            ConversationCallOptions(call: call, locale: store.interfaceLocale)
                        }
                    if !history.isEmpty && room >= 44 {
                        Button { expanded.toggle() } label: {
                            HStack(spacing: 3) {
                                Text(verbatim: "+\(history.count)").font(Theme.sans(12))
                                CDSIcon(symbol: open ? "CaretUp" : "CaretDown", size: 12)
                            }.padding(.horizontal, 4).frame(height: 28)
                        }.buttonStyle(SidebarButtonStyle()).foregroundStyle(Theme.secondary)
                            .accessibilityIdentifier("code.call.history").help(ui(open ? "收起" : "展开更多"))
                    }
                    Button(action: call.toggleMic) {
                        CDSIcon(symbol: call.muted ? "MicrophoneSlash" : "Microphone", size: 16).frame(width: 28, height: 28)
                    }.buttonStyle(SidebarButtonStyle()).disabled(call.decision || call.ending || voice.error != nil)
                        .accessibilityIdentifier("code.call.mute").help(ui(call.muted ? "取消静音" : "静音"))
                        .accessibilityLabel(ui(call.muted ? "取消静音" : "静音"))
                    Button(action: call.end) {
                        CDSIcon(symbol: "Phone", size: 15).rotationEffect(.degrees(135)).frame(width: 30, height: 30)
                    }.buttonStyle(CallPaperButton(primary: true)).help(ui("挂断")).accessibilityLabel(ui("挂断")).accessibilityIdentifier("code.call.end")
                }.frame(height: 56)
                if !detail.isEmpty {
                    HStack(spacing: 5) {
                        Text(verbatim: detail).font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                            .lineLimit(2).truncationMode(.head).frame(maxWidth: .infinity, alignment: .leading)
                        if voice.error != nil || call.playbackError != nil {
                            Button(ui("重试"), action: call.retry).buttonStyle(.link)
                        }
                    }.padding(.horizontal, 5).padding(.bottom, 9)
                }
            }
            .padding(.horizontal, 12).foregroundStyle(Theme.text)
            .modifier(CodePaneCard(surface: Theme.canvas)).frame(height: height)
            .background(alignment: .bottom) {
                if !history.isEmpty && !open {
                    ForEach(1...min(2, history.count), id: \.self) { depth in
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface)
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border, lineWidth: 0.5))
                            .frame(height: 30).padding(.horizontal, CGFloat(depth * 7))
                            .offset(y: CGFloat(depth * 4)).zIndex(-Double(depth))
                    }
                }
            }
            if open && !history.isEmpty {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(history) { record in
                            HStack(spacing: 9) {
                                CallPhoneIcon(.talk, 15)
                                Text(record.startedAt, style: .date)
                                Text(record.startedAt, style: .time)
                                Spacer()
                                Text(verbatim: duration((record.endedAt ?? record.startedAt).timeIntervalSince(record.startedAt)))
                                    .monospacedDigit()
                            }.font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                                .padding(.horizontal, 15).modifier(CodePaneCard(surface: Theme.canvas)).frame(height: 42)
                        }
                    }.padding(1)
                }.frame(height: min(room, CGFloat(history.count * 48))).scrollBounceBehavior(.basedOnSize)
            }
        }
        .animation(reduced ? nil : AppMotion.layout, value: open)
        .accessibilityElement(children: .contain).accessibilityIdentifier("code.call.deck")
    }
}

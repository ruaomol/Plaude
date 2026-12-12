import AppKit
import SwiftUI

/// Aibo's Talk action is separate from one-shot microphone dictation.
struct DuetTalkButton: View {
    @EnvironmentObject private var store: AppStore
    var dismiss: () -> Void = {}
    var body: some View {
        let title = InterfaceLanguage.text("语音通话", locale: store.interfaceLocale)
        Button {
            dismiss()
            store.startDuetVoice()
        } label: {
            HStack(spacing: 4) {
                CallPhoneIcon(.talk, 17)
                // AiboVoiceFeature / aibo_pile_talk, independent of the Calls library title.
                Text(verbatim: ["en-US": "Talk", "ja-JP": "話す"][store.interfaceLocale] ?? "通话")
                    .font(Theme.sans(13, weight: .semibold))
            }.fixedSize().padding(.horizontal, 11).frame(height: 31)
        }
        .buttonStyle(CallPaperButton(primary: true))
        .accessibilityIdentifier("duet.call.start")
        .help(title).accessibilityLabel(title)
        .disabled(!store.canStartDuetVoice)
    }
}

// Use the same controller for the in-window call bar and the small floating
// call. Minimize and restore never re-request permission or restart audio.
@MainActor final class DuetCallPanel {
    private(set) var panel: NSPanel?
    private weak var host: NSWindow?
    func show(_ call: DuetVoiceController, reduced: Bool, locale: String) {
        guard call.current, panel == nil else { return }
        host = NSApp.keyWindow ?? NSApp.mainWindow
        let screen = (host?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let size = CGSize(width: 322, height: 110)
        let frame = CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height - 4,
                           width: size.width, height: size.height)
        let panel = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.appearance = host?.effectiveAppearance
        let content = DuetCallIsland(call: call, voice: call.voice, locale: locale, small: true)
            .environment(\.plaudeReduceMotion, reduced)
            .padding(.top, 7).frame(width: size.width, height: size.height, alignment: .top)
        let view = NSHostingView(rootView: content)
        view.sizingOptions = []
        panel.contentView = view
        self.panel = panel
        call.floating = true
        panel.orderFrontRegardless()
    }
    func restore(_ call: DuetVoiceController) {
        guard call.current else { return }
        call.floating = false
        hide()
        host?.deminiaturize(nil)
        host?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
    func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel?.close()
        panel = nil
    }
}

struct DuetCallDock: View {
    @ObservedObject var call: DuetVoiceController
    let locale: String
    @Environment(\.plaudeReduceMotion) private var reduced

    var body: some View {
        Group {
            if call.floating {
                Button { call.island.restore(call) } label: {
                    HStack(spacing: 5) {
                        CallPhoneIcon(.talk, 17)
                        Text(InterfaceLanguage.text("返回通话", locale: locale)).font(Theme.sans(13, weight: .medium))
                    }.padding(.horizontal, 12).frame(height: 32)
                }.buttonStyle(CallPaperButton(primary: true)).accessibilityIdentifier("duet.call.restore")
            } else {
                DuetCallIsland(call: call, voice: call.voice, locale: locale, small: false)
            }
        }.animation(reduced ? nil : AppMotion.layout, value: call.floating)
    }
}

struct DuetCallIsland: View {
    @ObservedObject var call: DuetVoiceController
    @ObservedObject var voice: VoiceInput
    let locale: String
    let small: Bool
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var envelope = ClawdCallEnvelope()
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }
    private var error: String? { voice.error ?? call.playbackError }
    private var activity: ClawdCallActivityState {
        if call.decision || error != nil { return .awaitingInput }
        if call.speaking { return .speaking }
        if call.muted { return .muted }
        if call.started == nil { return .dialing }
        if call.receiving { return .receiving }
        if call.transcribing { return .transcribing }
        if call.working { return .working }
        return .listening
    }
    private var line: String {
        if let error { return ui(error) }
        if call.decision { return ui("需要你的确认") }
        if call.muted && !call.speaking { return ui("麦克风已静音") }
        return call.captions ? call.caption : ""
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ZStack {
                    Circle().fill(Theme.activity.opacity(call.speaking || call.receiving ? 0.16 : 0.07))
                    CallDuetInk(activity: activity, reduced: reduced)
                }.frame(width: 37, height: 37)
                liveBars.frame(width: 27, height: 18)
                if let start = call.started {
                    TimelineView(.periodic(from: start, by: 1)) { time in
                        let seconds = max(0, Int(time.date.timeIntervalSince(start)))
                        Text(verbatim: String(format: "%02d:%02d", seconds / 60, seconds % 60))
                            .font(Theme.sans(12, weight: .medium)).monospacedDigit().foregroundStyle(Theme.text)
                    }.frame(width: 43)
                } else if call.muted || error != nil || call.decision {
                    Text(verbatim: "–:–").font(Theme.sans(12)).foregroundStyle(Theme.secondary).frame(width: 43)
                } else { DotProgress().frame(width: 43).accessibilityLabel(ui("正在接通…")) }
                Spacer(minLength: 0)
                control("sound", call.quiet ? "打开通话声音" : "关闭通话声音",
                        selected: call.quiet, action: call.toggleSpeaker) {
                    CDSIcon(symbol: call.quiet ? "SpeakerSlash" : "Speaker", size: 16)
                }
                control("captions", call.captions ? "收起字幕" : "展开字幕",
                        selected: call.captions, action: { call.captions.toggle() }) {
                    Image(systemName: "captions.bubble").font(.system(size: 14))
                }
                control("mute", call.muted ? "打开麦克风" : "静音麦克风",
                        selected: call.muted, action: call.toggleMic) {
                    if call.muted { CDSIcon(symbol: "MicrophoneSlash", size: 17) }
                    else { CallPhoneIcon(.mic, 19) }
                }.disabled(call.decision || voice.error != nil)
                control("size", small ? "展开通话" : "收起通话", action: {
                    if small { call.island.restore(call) }
                    else { call.island.show(call, reduced: reduced, locale: locale) }
                }) {
                    Image(systemName: small ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 13, weight: .medium))
                }
                Button(action: call.end) {
                    CDSIcon(symbol: "Phone", size: 16).rotationEffect(.degrees(135))
                        .foregroundStyle(.white).frame(width: 33, height: 33)
                        .background(Color(red: 0.81, green: 0.22, blue: 0.18), in: Circle())
                }.buttonStyle(.plain).help(ui("挂断")).accessibilityLabel(ui("挂断"))
                    .accessibilityIdentifier("duet.call.end")
            }.frame(height: 38)
            if !line.isEmpty {
                HStack(spacing: 6) {
                    Text(verbatim: line).font(Theme.sans(12.5)).foregroundStyle(error != nil ? Theme.clay : Theme.secondary)
                        .multilineTextAlignment(.center).lineLimit(2).truncationMode(.head).help(line)
                    if error != nil {
                        Button(ui("重试"), action: call.retry).buttonStyle(.link).fixedSize()
                    }
                }.padding(.horizontal, 12).padding(.top, 3).padding(.bottom, 6)
                    .accessibilityIdentifier("duet.call.caption")
                    .transition(.opacity)
            }
        }
        .padding(5).frame(width: 292)
        .background(WindowDragArea(manual: small))
        .callPaper(radius: 24)
        .shadow(color: .black.opacity(small ? 0.1 : 0.02), radius: 5, y: 3)
        .animation(reduced ? nil : AppMotion.layout, value: line.isEmpty)
        .accessibilityElement(children: .contain).accessibilityIdentifier("duet.call.island")
    }

    private var liveBars: some View {
        HStack(spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                let sample = envelope.samples[envelope.samples.count - 1 - (4 - i) * 2]
                Capsule().fill(call.speaking ? Theme.activity : Theme.secondary)
                    .frame(width: 2.5, height: 3 + (reduced || call.muted && !call.speaking ? 0 : sample * 15))
            }
        }
        .onChange(of: call.speaking ? call.outputLevel : voice.level) { _, level in
            if !reduced { envelope.append(level) }
        }
        .onChange(of: activity) { _, _ in envelope = ClawdCallEnvelope() }
        .accessibilityHidden(true)
    }

    private func control<Glyph: View>(_ id: String, _ title: String, selected: Bool = false,
                                      action: @escaping () -> Void, @ViewBuilder glyph: () -> Glyph) -> some View {
        Button(action: action) { glyph().frame(width: 29, height: 30) }
            .buttonStyle(CallPaperButton(selected: selected))
            .accessibilityLabel(ui(title)).help(ui(title)).accessibilityIdentifier("duet.call." + id)
    }
}

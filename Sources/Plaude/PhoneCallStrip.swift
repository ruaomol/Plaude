import SwiftUI

extension CallDuetInk {
    func phoneCallMark(diameter: CGFloat) -> some View {
        frame(width: diameter == DuetMark.diameter ? diameter * 0.88 : diameter * 0.72, height: diameter * 0.6)
            .frame(width: diameter, height: diameter)
            .callPaper(radius: diameter / 2)
    }
}

/// A single continuous backing extends out of the mark. The center is a
/// physical cutout in the hit area, not a thumbnail inside the control bar.
/// No paired action ever moves just because the microphone state changed.
@MainActor struct PhoneCallStrip: View {
    let phase: ClawdCallController.Phase
    let muted: Bool
    let micDisabled: Bool
    let elapsed: Int
    let diameter: CGFloat
    let tight: Bool
    let compact: Bool
    let reduced: Bool
    let locale: String
    enum Host { case companion, conversation(ConversationVoiceController) }
    let host: Host
    var expansion: CGFloat = 1
    private var conversation: ConversationVoiceController? {
        if case let .conversation(call) = host { return call }
        return nil
    }
    private var prefix: String { conversation == nil ? "clawd.call" : "duet.call" }
    static func conversationWidth(tight: Bool) -> CGFloat {
        DuetMark.diameter + 2 * (tight ? 92 : 104)
    }
    var redial = false
    let toggleMic: () -> Void
    let minimize: (() -> Void)?
    let hangup: () -> Void
    var approval: (() -> Void)?
    private var travel: CGFloat { wing + (diameter - size - 8) / 2 }
    private var connected: Bool { phase == .connected }
    private var ended: Bool { phase == .ended }
    private var size: CGFloat { tight ? 30 : compact ? 32 : 35 }
    private var wing: CGFloat {
        if conversation != nil { return (Self.conversationWidth(tight: tight) - diameter) / 2 }
        if ended { return compact ? 44 : 53 }
        if connected { return tight ? 70 : compact ? 76 : 85 }
        return minimize == nil ? 48 : size * 2 + 8
    }
    private func label(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: tight ? 0 : 2) {
                if connected || conversation != nil {
                    Button(action: toggleMic) {
                        Group {
                            if muted { CDSIcon(symbol: "MicrophoneSlash", size: 17) }
                            else { CallPhoneIcon(.mic, 19) }
                        }.foregroundStyle(Theme.text).frame(width: size, height: size)
                    }.buttonStyle(CallPaperButton(selected: muted))
                        .transition(.opacity)
                        .disabled(micDisabled || !connected)
                        .modifier(WingButton(expansion: expansion, travel: travel, room: 44))
                        .help(label(muted ? "取消静音" : "静音"))
                        .accessibilityLabel(label(muted ? "取消静音" : "静音"))
                        .accessibilityAddTraits(muted ? .isSelected : [])
                        .accessibilityIdentifier(conversation == nil ? prefix + (muted ? ".MicrophoneSlash" : ".Microphone") : "duet.call.mute")
                }
                if let approval {
                    Button(action: approval) { CDSIcon(symbol: "Shield", size: 16).frame(width: size, height: size) }
                        .buttonStyle(CallPaperButton(selected: true))
                        .accessibilityIdentifier(prefix + ".approval").accessibilityLabel(label("处理确认"))
                        .help(label("处理确认"))
                } else {
                    clock.modifier(WingButton(expansion: expansion, travel: travel, room: 14))
                }
            }.frame(width: wing)
                .offset(x: travel * (1 - expansion))
            Color.clear.frame(width: diameter, height: 1).accessibilityHidden(true)
            HStack(spacing: conversation == nil ? (compact ? 2 : 4) : 1) {
                if let call = conversation {
                    option("sound", call.quiet ? "打开通话声音" : "关闭通话声音",
                           selected: call.quiet, action: call.toggleSpeaker) {
                        CDSIcon(symbol: call.quiet ? "SpeakerSlash" : "Speaker", size: 16)
                    }.modifier(WingButton(expansion: expansion, travel: travel, room: 11))
                    option("captions", call.captions ? "收起字幕" : "展开字幕",
                           selected: call.captions, action: { call.captions.toggle() }) {
                        Image(systemName: "captions.bubble").font(.system(size: 14))
                    }.modifier(WingButton(expansion: expansion, travel: travel, room: 33))
                } else if !ended, let minimize {
                    Button(action: minimize) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 13, weight: .medium)).frame(width: size, height: size)
                    }.buttonStyle(CallPaperButton()).help(label("收为灵动岛"))
                        .accessibilityLabel(label("收为灵动岛")).accessibilityIdentifier("clawd.call.island")
                        .transition(.opacity)
                }
                Button(action: hangup) {
                    CDSIcon(symbol: "Phone", size: 16).rotationEffect(.degrees(redial ? 0 : 135))
                        .frame(width: size, height: size)
                }.buttonStyle(CallPaperButton(primary: true))
                    .modifier(WingButton(expansion: expansion, travel: travel, room: 52))
                    .help(label(redial ? "再打一次" : "挂断"))
                    .accessibilityIdentifier(conversation == nil ? "clawd.call.hangup" : "duet.call.end").accessibilityLabel(label(redial ? "再打一次" : "挂断"))
            }.frame(width: wing)
                .offset(x: -travel * (1 - expansion))
        }
        .fixedSize()
        .padding(.vertical, 4)
        .background {
            // Resize the actual rounded surface. The folded shape fits fully
            // behind the mark, and no edge ever cuts through a button.
            let height = size + 8
            Color.clear.frame(width: height + (2 * wing + diameter - height) * expansion, height: height)
                .callPaper(radius: height / 2).opacity(expansion)
        }
        .animation(reduced || conversation != nil ? nil : CallPaper.out, value: phase)
        .animation(reduced ? nil : .easeOut(duration: 0.15), value: muted)
        .accessibilityElement(children: .contain).accessibilityIdentifier(prefix + ".control-strip")
    }

    // Fade each glyph before it reaches the circular mark. The outer controls
    // follow the capsule ends and never outpace the paper during a reversal.
    private nonisolated struct WingButton: ViewModifier, Animatable {
        var expansion: CGFloat
        let travel: CGFloat
        let room: CGFloat
        var animatableData: CGFloat {
            get { expansion }
            set { expansion = newValue }
        }
        func body(content: Content) -> some View {
            let remaining = room - (1 - expansion) * travel
            content.opacity(min(1, max(0, remaining / min(24, room))))
        }
    }

    private func option<Glyph: View>(_ id: String, _ title: String, selected: Bool,
                                    action: @escaping () -> Void, @ViewBuilder glyph: () -> Glyph) -> some View {
        let side: CGFloat = tight ? 26 : 29
        return Button(action: action) {
            glyph().frame(width: side, height: side)
        }.buttonStyle(CallPaperButton(selected: selected))
            .help(label(title)).accessibilityLabel(label(title))
            .accessibilityIdentifier("duet.call." + id)
    }

    private var clock: some View {
        Group {
            if phase == .dialing {
                if reduced { Text(verbatim: "–:–").accessibilityLabel(label("正在接通…")) }
                else { DotProgress().accessibilityLabel(label("正在接通…")) }
            } else {
                Text(verbatim: String(format: "%02d:%02d", elapsed / 60, elapsed % 60))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .font(Theme.sans(tight ? 11 : 12, weight: .medium)).foregroundStyle(Theme.secondary)
        .frame(width: tight ? 34 : compact ? 36 : 39, height: size)
        .overlay(WindowDragArea(preservesResizeEdges: true, manual: conversation == nil))
        .accessibilityIdentifier(prefix + ".clock")
    }
}

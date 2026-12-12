import SwiftUI

/// shared-8 qM/ZM/XM → CDS PrimaryAction. The glyph stays fixed while the
/// independent CDS paint presses; stopping is a secondary control, not a clay send.
struct ComposerPrimaryAction: View {
    var running: Bool
    var submitting: Bool
    var stopping: Bool
    var canSend: Bool
    var code = false
    var providerKind: CodeProviderMark.Kind = .pi
    var voiceCall = false
    var returningToCall = false
    var action: () -> Void
    @Environment(\.plaudeReduceMotion) private var reduced
    private var working: Bool { submitting || stopping }
    private var symbol: String { running ? (code ? "StopCircle" : "Stop") : voiceCall ? "Voice" : (code ? "ArrowReturn" : "ArrowUp") }
    private var callLabel: String { returningToCall ? "返回通话" : "语音通话" }
    var body: some View {
        Button(action: action) {
            ZStack {
                if working {
                    ProviderLoadingView(
                        kind: code ? providerKind : .pi,
                        size: 16,
                        tint: code || running ? Theme.text : .white,
                        delay: 0
                    ).frame(width: 18, height: 18)
                } else {
                    CDSIcon(symbol: symbol, size: code ? 20 : running ? 16 : 20)
                        .id(symbol)
                        .transition(reduced ? .opacity : .opacity.combined(with: .scale(scale: 0.6)))
                }
            }.frame(width: 32, height: 32)
                .foregroundStyle(code || running ? Theme.text : .white)
        }
        .buttonStyle(ReferenceButtonStyle(kind: running ? (code ? .ghost : .secondary) : code ? .ghost : .brand, radius: 8))
        .disabled(working || (!canSend && !running))
        .animation(reduced ? nil : .easeOut(duration: 0.12), value: symbol)
        .accessibilityLabel(InterfaceLanguage.text(stopping ? "正在停止" : submitting ? "正在发送" : running ? "停止回复" : voiceCall ? callLabel : "发送消息"))
        .accessibilityIdentifier("composer.primary.\(running ? "stop" : voiceCall ? "call" : "send")")
        .help(InterfaceLanguage.text(running ? "停止回复（Esc）" : voiceCall ? callLabel : "发送（Return）· 换行（Shift-Return）"))
    }
}

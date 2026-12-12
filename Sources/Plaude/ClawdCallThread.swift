import SwiftUI
import PiKit

/// A bounded, non-persistent projection of keyboard turns. Voice is rendered
/// independently by the call accessory beside the composer mascot.
struct ClawdCallLine: Identifiable, Equatable {
    let id: UInt64
    let input: Bool
    let text: String
}

@MainActor struct ClawdCallThread: View {
    @ObservedObject var call: ClawdCallController
    @ObservedObject var tasks: ClawdCallTasks
    @Binding var hiddenCard: String?
    let openTask: (ClawdBackgroundTask) -> Void
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var following = true
    @ViewState private var lastHeight: CGFloat = 0

    private var featured: ClawdBackgroundTask? {
        let rows = call.ownedTasks.reversed()
        return rows.first(where: \.needsAttention) ?? rows.first(where: \.active) ?? rows.first
    }

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 9) {
                        if let started = call.startedAt, !call.recentLines.isEmpty || featured != nil {
                            Text(started, format: .dateTime.hour().minute())
                                .font(Theme.sans(12)).foregroundStyle(CallPaper.quiet)
                                .padding(.vertical, 3)
                        }
                        ForEach(call.recentLines) { line in
                            CallThreadBubble(line: line, live: line.id == call.displayMessageID,
                                             width: viewport.size.width, reduced: reduced)
                        }
                        if call.awaitingPhoneMessage, !call.hasPendingDecision {
                            ClawdCallWaterline(state: .thinking, level: 0, reduced: reduced)
                                .frame(width: 46, height: 18).padding(.horizontal, 10).padding(.vertical, 7)
                                .background(CallPaper.reply, in: Capsule())
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let failure = call.replyFailure {
                            HStack {
                                Text(InterfaceLanguage.text(failure.message)).font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                                Spacer(minLength: 4)
                                if failure.retryable {
                                    Button(action: call.retryReply) {
                                        Text(InterfaceLanguage.text("重试")).font(Theme.sans(13, weight: .medium))
                                            .padding(.horizontal, 14).frame(height: 32)
                                    }.buttonStyle(CallPaperButton(primary: true)).accessibilityIdentifier("clawd.call.retry")
                                }
                            }.padding(12).callPaper(radius: 17, fill: CallPaper.card, lifted: false)
                        } else if let error = call.error {
                            Text(InterfaceLanguage.text(error)).font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                        }
                        if let item = featured, hiddenCard != item.deliveryID + item.status, !call.hasPendingDecision {
                            CallTaskProposal(item: item, dismiss: {
                                withAnimation(reduced ? nil : CallPaper.out) { hiddenCard = item.deliveryID + item.status }
                            }, open: { openTask(item) })
                            .transition(reduced ? .identity : .move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                    .background(GeometryReader { content in
                        Color.clear.preference(key: CallThreadBounds.self, value: content.frame(in: .named("call.thread")))
                    })
                    Color.clear.frame(height: 1).id("tail")
                }
                .coordinateSpace(name: "call.thread")
                .scrollIndicators(.hidden)
                .onPreferenceChange(CallThreadBounds.self) { frame in
                    let changed = lastHeight != frame.height
                    if changed {
                        lastHeight = frame.height
                        if following { scroll.scrollTo("tail", anchor: .bottom) }
                    } else { following = frame.maxY < viewport.size.height + 26 }
                }
                .onChange(of: viewport.size.height) { _, _ in
                    if following { scroll.scrollTo("tail", anchor: .bottom) }
                }
                .overlay(alignment: .bottom) {
                    if !following {
                        Button {
                            following = true
                            withAnimation(reduced ? nil : CallPaper.out) { scroll.scrollTo("tail", anchor: .bottom) }
                        } label: { CDSIcon(symbol: "ArrowDown", size: 16).frame(width: 32, height: 32) }
                            .buttonStyle(CallPaperButton()).callPaper(radius: 16)
                            .accessibilityLabel(InterfaceLanguage.text("滚动到底部")).padding(5)
                    }
                }
            }
        }.accessibilityIdentifier("clawd.call.thread")
    }
}

private struct CallThreadBounds: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}

struct CallThreadBubble: View {
    let line: ClawdCallLine
    let live: Bool
    let width: CGFloat
    let reduced: Bool
    @ViewState private var arrived = false

    var body: some View {
        let input = line.input
        let color = input ? CallPaper.inputInk : Theme.text
        let align: Alignment = input ? .trailing : .leading
        let ready = arrived || reduced || !live
        Group {
            if live {
                ClawdCallLiveText(text: line.text, font: Theme.sans(16), color: color, reduced: reduced)
            } else {
                Text(verbatim: line.text).font(Theme.sans(16)).foregroundStyle(color).textSelection(.enabled)
            }
        }
        .lineSpacing(4)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 13).padding(.vertical, 9)
        .background(input ? CallPaper.input : CallPaper.reply, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .frame(maxWidth: width * 0.89, alignment: align)
        .scaleEffect(ready ? 1 : 0.97, anchor: input ? .bottomTrailing : .bottomLeading)
        .offset(y: ready ? 0 : 8)
        .opacity(ready ? 1 : 0.78)
        .frame(maxWidth: .infinity, alignment: align)
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: line.text))
        .accessibilityIdentifier(live ? (input ? "clawd.call.transcript" : "clawd.call.caption") : "clawd.call.line")
        .onAppear { withAnimation(reduced ? nil : CallPaper.out) { arrived = true } }
    }
}

private struct CallTaskProposal: View {
    let item: ClawdBackgroundTask
    let dismiss: () -> Void
    let open: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                CallPhoneIcon(.bulb, 18).foregroundStyle(Theme.secondary).frame(width: 34, height: 34)
                    .background(CallPaper.reply, in: RoundedRectangle(cornerRadius: 10))
                Text(verbatim: item.title).font(Theme.sans(16, weight: .semibold)).lineLimit(2)
            }
            Text(verbatim: item.result.isEmpty ? InterfaceLanguage.text(item.statusLabel) : item.result)
                .font(Theme.sans(15.5)).foregroundStyle(Theme.secondary).lineSpacing(4).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(action: dismiss) {
                    Text(InterfaceLanguage.text("隐藏")).frame(maxWidth: .infinity, minHeight: 42)
                        .overlay(Capsule(style: .circular).stroke(CallPaper.outline, lineWidth: 1))
                }.buttonStyle(CallPaperButton()).accessibilityIdentifier("clawd.call.task.hide")
                Button(action: open) {
                    Text(InterfaceLanguage.text(item.needsAttention ? "处理确认" : "查看任务"))
                        .frame(maxWidth: .infinity, minHeight: 42)
                }.buttonStyle(CallPaperButton(primary: true)).accessibilityIdentifier("clawd.call.task.show")
            }.font(Theme.sans(14, weight: .semibold))
        }.padding(15).callPaper(radius: 18, fill: CallPaper.card, lifted: false)
    }
}

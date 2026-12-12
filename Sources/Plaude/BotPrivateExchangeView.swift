import SwiftUI
import AppKit
import PiKit

/// One read-only transcript for the two identities recorded by Pi.
/// Minimal Claude Desktop aesthetic: one quiet participant pill, grouped
/// speaker turns, crisp warm-paper bubbles, and whisper-quiet hover copy.
struct BotPrivateExchangeView: View {
    let selection: BotPrivateExchangeSelection
    let viewerID: String?
    let dismiss: () -> Void
    let retry: () -> Void

    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var initialPositioned = false
    @ViewState private var atEnd = true
    @FocusState private var closeFocused: Bool

    private var viewer: BotCoworker { viewerID == selection.peer.id ? selection.peer : selection.source }
    private var other: BotCoworker { viewer.id == selection.source.id ? selection.peer : selection.source }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.border.opacity(0.55)).frame(height: 0.5)
            content
            HStack {
                Spacer()
                Button(action: dismiss) {
                    Text("关闭聊天")
                        .font(Theme.sans(12.5, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 30)
                }
                .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 8))
                .focused($closeFocused)
                .focusEffectDisabled()
                .accessibilityIdentifier("bot.exchange.close")
                Spacer()
            }
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .defaultFocus($closeFocused, true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("同事私信")
        .accessibilityIdentifier("bot.exchange.view")
    }

    private var header: some View {
        VStack(spacing: 6) {
            ZStack {
                HStack(spacing: 0) {
                    Spacer(minLength: 12)
                    IconButton(icon: "X", label: "关闭聊天", action: dismiss)
                }

                HStack(spacing: 10) {
                    participant(viewer)
                    Text("·")
                        .font(Theme.sans(13, weight: .medium))
                        .foregroundStyle(Theme.quiet)
                        .accessibilityHidden(true)
                    participant(other)
                }
                .frame(minHeight: 32)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("bot.exchange.participants")
            }

            if selection.state == .unavailable, !selection.entries.isEmpty {
                HStack(spacing: 8) {
                    Text("暂时无法读取私信")
                        .font(Theme.sans(11.5))
                        .foregroundStyle(Theme.secondary)
                    Button(action: retry) {
                        Text("重试")
                            .font(Theme.sans(11, weight: .medium))
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                    }
                    .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 7))
                }
            } else if let phase = selection.phase, phase != .replied {
                HStack(spacing: 5) {
                    if phase.active {
                        SparkLoadingView(size: 10, variant: .inline).frame(width: 11, height: 11)
                    }
                    Text(InterfaceLanguage.text(phase.label, locale: locale.identifier))
                        .font(Theme.sans(11.5))
                        .foregroundStyle(phase == .failed || phase == .needsReview ? Theme.clay : Theme.secondary)
                }
                .accessibilityIdentifier("bot.exchange.status")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    @ViewBuilder private var content: some View {
        if !selection.entries.isEmpty {
            transcript
        } else {
            VStack(spacing: 12) {
                switch selection.state {
                case .loading:
                    SparkLoadingView(size: 28, variant: .region)
                        .frame(width: 32, height: 32)
                        .accessibilityLabel("正在加载")
                case .loaded:
                    Text("暂无私信记录")
                        .font(Theme.sans(13))
                        .foregroundStyle(Theme.secondary)
                case .unavailable:
                    Text("暂时无法读取私信")
                        .font(Theme.sans(13))
                        .foregroundStyle(Theme.secondary)
                    Button(action: retry) {
                        Text("重试")
                            .font(Theme.sans(12.5, weight: .medium))
                            .padding(.horizontal, 16)
                            .frame(height: 31)
                    }
                    .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 9))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        }
    }

    private var transcript: some View {
        GeometryReader { viewport in
            let laneWidth = min(680, max(0, viewport.size.width - 44))
            let entries = selection.entries
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            let prev = index > 0 ? entries[index - 1] : nil
                            let next = index + 1 < entries.count ? entries[index + 1] : nil
                            let showTimeDivider = prev == nil || entry.at.timeIntervalSince(prev!.at) > 300
                            let startsGroup = showTimeDivider || prev?.speakerID != entry.speakerID
                            let endsGroup = next == nil || next!.speakerID != entry.speakerID || next!.at.timeIntervalSince(entry.at) > 300

                            if showTimeDivider {
                                Text(verbatim: fullTime(entry.at))
                                    .font(Theme.sans(10.5))
                                    .foregroundStyle(Theme.quiet)
                                    .padding(.top, index == 0 ? 10 : 20)
                                    .padding(.bottom, 10)
                                    .frame(maxWidth: .infinity)
                                    .accessibilityHidden(true)
                            }

                            BotExchangeMessageRow(
                                entry: entry,
                                viewer: viewer,
                                other: other,
                                sourceID: selection.source.id,
                                bubbleWidth: laneWidth * 0.74,
                                startsGroup: startsGroup,
                                endsGroup: endsGroup,
                                timeText: shortTime(entry.at),
                                dark: colorScheme == .dark,
                                reduced: reduced
                            )
                            .padding(.top, showTimeDivider ? 0 : (startsGroup ? 16 : 5))
                            .id(entry.id)
                        }

                        Color.clear.frame(height: 1).id("bot.exchange.end").accessibilityHidden(true)
                            .onGeometryChange(for: Bool.self) { proxy in
                                proxy.frame(in: .named("bot-exchange-scroll")).maxY <= viewport.size.height + 4
                            } action: { atEnd = $0 }
                            .onDisappear { atEnd = false }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 18)
                    .frame(width: laneWidth)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
                .coordinateSpace(name: "bot-exchange-scroll")
                .accessibilityIdentifier("bot.exchange.messages")
                .onChange(of: selection.entries.last?.id, initial: true) { before, after in
                    guard let after else { return }
                    if !initialPositioned {
                        initialPositioned = true
                        scroll.scrollTo("bot.exchange.end", anchor: .bottom)
                    } else if before != after, atEnd {
                        withAnimation(reduced ? nil : AppMotion.panel) {
                            scroll.scrollTo("bot.exchange.end", anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    private func figure(_ bot: BotCoworker, size: CGFloat) -> some View {
        BotFigure(bot: bot, size: size, attention: .zero)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func participant(_ bot: BotCoworker) -> some View {
        HStack(spacing: 5) {
            figure(bot, size: 24)
            Text(verbatim: bot.name)
                .font(Theme.sans(12.5, weight: .semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
        }
    }

    private func fullTime(_ date: Date) -> String {
        let hours = Date.FormatStyle.dateTime.hour().minute().locale(locale)
        return date.formatted(Calendar.current.isDateInToday(date) ? hours : hours.month(.abbreviated).day())
    }

    private func shortTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle.dateTime.hour().minute().locale(locale))
    }
}

private struct BotExchangeMessageRow: View {
    let entry: BotPrivateExchangeEntry
    let viewer: BotCoworker
    let other: BotCoworker
    let sourceID: String
    let bubbleWidth: CGFloat
    let startsGroup: Bool
    let endsGroup: Bool
    let timeText: String
    let dark: Bool
    let reduced: Bool

    @ViewState private var hovered = false
    @ViewState private var copied = false
    @ViewState private var copyResetTask: Task<Void, Never>?

    private var outgoing: Bool { entry.speakerID == viewer.id }
    private var speaker: BotCoworker { outgoing ? viewer : other }

    private var bubbleShape: UnevenRoundedRectangle {
        let r: CGFloat = 15
        let tail: CGFloat = endsGroup ? 5 : 15
        return UnevenRoundedRectangle(
            topLeadingRadius: r,
            bottomLeadingRadius: outgoing ? r : tail,
            bottomTrailingRadius: outgoing ? tail : r,
            topTrailingRadius: r,
            style: .continuous
        )
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if !outgoing {
                if endsGroup {
                    BotFigure(bot: other, size: 30, attention: .zero)
                        .frame(width: 30, height: 30)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else {
                    Color.clear.frame(width: 30, height: 1).accessibilityHidden(true)
                }
            }

            VStack(alignment: outgoing ? .trailing : .leading, spacing: 4) {
                if startsGroup {
                    Text(verbatim: speaker.name)
                        .font(Theme.sans(11.5, weight: .medium))
                        .foregroundStyle(Theme.quiet)
                        .padding(.horizontal, 4)
                }

                HStack(alignment: .bottom, spacing: 6) {
                    if outgoing { hoverAccessory }

                    Text(verbatim: entry.text)
                        .font(Theme.sans(14))
                        .lineSpacing(4)
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9.5)
                        .background {
                            bubbleShape.fill(
                                outgoing
                                    ? Theme.softClay.opacity(dark ? 0.28 : 0.40)
                                    : Theme.surface
                            )
                        }
                        .overlay {
                            bubbleShape.strokeBorder(
                                outgoing
                                    ? Theme.clay.opacity(dark ? 0.25 : 0.16)
                                    : Theme.border.opacity(dark ? 0.88 : 0.82),
                                lineWidth: 0.55
                            ).allowsHitTesting(false)
                        }
                        .frame(maxWidth: bubbleWidth, alignment: outgoing ? .trailing : .leading)

                    if !outgoing { hoverAccessory }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: outgoing ? .trailing : .leading)
        .onHover { hovered = $0 }
        .onDisappear { copyResetTask?.cancel() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: speaker.name))
        .accessibilityIdentifier("bot.exchange.message." + (entry.speakerID == sourceID ? "source" : "peer"))
    }

    private var hoverAccessory: some View {
        HStack(spacing: 4) {
            if outgoing { copyButton }
            Text(verbatim: timeText)
                .font(Theme.sans(10))
                .monospacedDigit()
                .foregroundStyle(Theme.quiet)
                .fixedSize()
            if !outgoing { copyButton }
        }
        .padding(.bottom, 4)
        .opacity(hovered || copied ? 1 : 0)
        .animation(reduced ? nil : AppMotion.hover, value: hovered || copied)
    }

    private var copyButton: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.text, forType: .string)
            ClaudeUIAudio.shared.play(.softTap)
            copied = true
            copyResetTask?.cancel()
            copyResetTask = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
                guard !Task.isCancelled else { return }
                copied = false
            }
        } label: {
            CDSIcon(symbol: copied ? "Check" : "Copy", size: 12)
                .foregroundStyle(copied ? Theme.clay : Theme.quiet)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(ReferenceButtonStyle(radius: 6))
        .help(InterfaceLanguage.text(copied ? "已复制" : "复制消息"))
        .accessibilityLabel(InterfaceLanguage.text(copied ? "已复制" : "复制消息"))
    }
}

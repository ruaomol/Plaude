import AppKit
import QuartzCore
import SwiftUI

/// Conversation content shared by the floating Piri workspace and the inline selection card.
struct PiriConversationView: View {
    struct InlineActions {
        let isListening: Bool
        let toggleVoice: () -> Void
        let sendToPiri: () -> Void
        let close: () -> Void
    }

    @ObservedObject var controller: PiriController
    let payload: PiriWorkspacePayload
    let width: CGFloat
    let heightLimit: CGFloat
    var openSettings: () -> Void
    var openInWorkspace: (() -> Void)? = nil
    var inlineActions: InlineActions? = nil

    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var transcriptReveal = PiriSpeechReveal()
    @StateObject private var replyTail = CuetReplyTail()
    @ViewState private var replyHovered = false
    @ViewState private var sourcesHovered = false

    var body: some View {
        let question: String
        let reply: PiriWorkspacePayload.Reply?
        let error: String?
        switch payload {
        case .transcript(let text): (question, reply, error) = (text, nil, nil)
        case .reply(let answer): (question, reply, error) = (answer.question, answer, nil)
        case .failure(_, let text, let message): (question, reply, error) = (text, nil, message)
        case .composer: (question, reply, error) = ("", nil, nil)
        }
        return conversationCard(question: question, reply: reply, errorMessage: error, width: width)
            .onChange(of: transcriptInput, initial: true) { _, input in
                transcriptReveal.update(input, at: CACurrentMediaTime())
            }
    }

    private var isCurrentlyLiveSpeech: Bool {
        switch payload {
        case .transcript:
            return controller.phase == .listening
        case .reply(let reply):
            return reply.isUpdatingFollowUp && reply.isFollowUpLiveSpeech
        case .failure, .composer:
            return false
        }
    }

    private var transcriptInput: PiriSpeechReveal.Input {
        let live = isCurrentlyLiveSpeech
        let text: String
        switch payload {
        case .transcript(let question):
            text = question
        case .reply(let reply):
            text = reply.question
        case .failure(_, let question, _):
            text = question
        case .composer:
            text = ""
        }
        let confirmed = controller.followUpPreview?.confirmedPrefix ?? controller.transcriptConfirmedPrefix
        return .init(text: text, confirmedPrefix: confirmed, animates: live && !reduceMotion)
    }

    private func questionBubble(_ question: String, width: CGFloat) -> some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let live = isCurrentlyLiveSpeech
        let radius: CGFloat = 16
        return Button {
            if let inlineActions { inlineActions.toggleVoice() }
            else { controller.editCurrentQuery() }
        } label: {
            PiriSpeechRevealText(reveal: transcriptReveal.presenting(transcriptInput, at: CACurrentMediaTime()))
                .font(CuetFont.sans(PiriWorkspaceMotion.transcriptFontSize))
                .lineSpacing(3.5)
                .multilineTextAlignment(.leading)
                .foregroundStyle(live ? palette.inkSecondary : palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(palette.userBubble, in: RoundedRectangle(cornerRadius: radius))
                .contentShape(Rectangle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.98))
        .frame(maxWidth: max(44, (width - 24) * 0.93), alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .help(inlineActions == nil ? "点按修改提问" : "语音追问")
        .accessibilityLabel(question)
    }

    // A follow-up moves the previous reply above the same input. Keep the
    // SwiftUI identities of the text renderer and interactive cards intact.
    private enum Part: Hashable { case question, reply(Int) }

    /// One column scrolls as a conversation. Only controls stay pinned. The
    /// previous answer remains above the next spoken question until Pi replies.
    private func conversationCard(question: String, reply: PiriWorkspacePayload.Reply? = nil,
                                  errorMessage: String? = nil, width: CGFloat) -> some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let waiting = controller.phase == .thinking && errorMessage == nil && !isCurrentlyLiveSpeech
        let followUp = reply?.isUpdatingFollowUp == true
        let cards = reply.map { displayedCards(for: $0) } ?? []
        let steps = reply.map { value in
            PiriActivity.curated(value.activities.isEmpty ? [value.activity].compactMap { $0 } : value.activities)
        } ?? []
        let showSteps = steps.count > 1 || steps.contains { $0.state != .done || $0.evidence != nil }
        let hasReply = reply.map { !$0.links.markup.blocks.isEmpty || $0.showsMusicControls
            || $0.file != nil || !cards.isEmpty } ?? false
        let showWaiting = waiting && (followUp || reply == nil || (!hasReply && !showSteps))
        let footer = !followUp && reply.map {
            !$0.links.entries.isEmpty || !$0.answer.isEmpty || openInWorkspace != nil
        } == true
        var parts: [Part] = question.isEmpty ? [] : [.question]
        if let reply {
            parts.insert(.reply(reply.turn), at: followUp ? 0 : parts.endIndex)
        }
        let horizontal: CGFloat = 12
        let vertical: CGFloat = 12
        let maxBody = max(32, heightLimit - vertical * 2 - (footer ? 32 : 0))
        return VStack(alignment: .leading, spacing: 6) {
            CuetReplyScroll(turn: payload.identity, followUp: followUp, footerTail: footer ? replyTail : nil) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(parts, id: \.self) { part in
                        switch part {
                        case .question:
                            questionBubble(question, width: width)
                                .transition(.cuetBubbleArrival(anchor: .bottomTrailing, reduceMotion: reduceMotion))
                            if inlineActions == nil, reply != nil, controller.phase == .idle,
                               let reference = controller.regionReference {
                                PiriRegionReferenceChip(thumbnail: reference.thumbnail,
                                    followUp: { controller.followUpOnRegion(reference.id) },
                                    detach: { controller.detachRegion(reference.id) })
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        case .reply:
                            if let reply {
                                if showSteps && !followUp {
                                    CuetActivitySteps(steps: steps, conversationMark: controller.conversationActivityMark,
                                                      hasReply: hasReply)
                                        .transition(reduceMotion ? .identity : .opacity)
                                }
                                replyDetails(reply, cards: cards)
                                    .allowsHitTesting(!followUp)
                                    .transition(reduceMotion ? .identity : .opacity)
                                if inlineActions == nil, !followUp, let shortcut = controller.shortcutConfirmation {
                                    Button { controller.confirmOfferedShortcut(shortcut.id) } label: {
                                        Label("运行「\(shortcut.name)」", systemImage: "square.stack.3d.up")
                                            .font(CuetFont.sans(11.5, weight: .medium))
                                            .padding(.horizontal, 10).frame(height: 24)
                                    }
                                    .buttonStyle(CuetPillButtonStyle(primary: false, isDark: colorScheme == .dark))
                                    .help("运行系统中此名称的快捷指令")
                                }
                                if !followUp { turnButtons }
                            }
                        }
                    }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.circle")
                            .font(CuetFont.sans(14)).foregroundStyle(palette.inkSecondary)
                            .lineSpacing(3).plaudeSelectableText().fixedSize(horizontal: false, vertical: true)
                            .padding(12).background(palette.card, in: RoundedRectangle(cornerRadius: 16))
                    }
                    if showWaiting {
                        CuetTypingDots().transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: maxBody)
            .fixedSize(horizontal: false, vertical: true)
            if let reply, footer {
                footerRow(for: reply)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .padding(.horizontal, horizontal)
        .padding(.vertical, vertical)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { hovering in
            guard reply != nil else { return }
            replyHovered = hovering
            controller.setReplyHovering(hovering || sourcesHovered)
        }
        .contextMenu {
            if let reply, !reply.answer.isEmpty {
                Button("拷贝回答") { copyReply(reply.answer) }
            }
            if let openInWorkspace {
                Button("在对话窗口中展开") { openInWorkspace() }
            }
            if let inlineActions {
                Button(inlineActions.isListening ? "暂停语音聆听" : "继续语音提问") {
                    inlineActions.toggleVoice()
                }
                Button("发送给 Cuet…") {
                    inlineActions.sendToPiri()
                }
                Divider()
                Button("设置…") { openSettings() }
                Button("收起") { inlineActions.close() }
            } else {
                Button("键入…") { controller.switchToTyping() }
                Button("重新聆听") { controller.listenAgain() }
                if !question.isEmpty {
                    Button("修改提问…") { controller.editCurrentQuery() }
                }
                Divider()
                Button("设置…") { openSettings() }
                Button("收起") { controller.dismiss(audible: true) }
            }
        }
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.5), value: reply?.turn)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.32), value: followUp)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.34), value: waiting)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.26), value: reply?.activity)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.26), value: showSteps)
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.26), value: showWaiting)
    }

    @ViewBuilder private var turnButtons: some View {
        if controller.phase == .idle {
            VStack(alignment: .leading, spacing: 6) {
                if let saved = controller.phraseReceipt {
                    Text("已记住「" + saved.phrase + "」 · " + saved.title).lineLimit(2)
                    Button { controller.forgetPhrase(saved.phrase) } label: { Text("忘记短语").padding(.horizontal, 9).frame(height: 24) }
                }
                if let id = controller.replacementID {
                    Button { controller.replace(id) } label: { Label("替换原文", systemImage: "return").padding(.horizontal, 9).frame(height: 24) }
                }
                if let id = controller.undoID {
                    Button { controller.undoReplacement(id) } label: { Label("撤销改写", systemImage: "arrow.uturn.backward").padding(.horizontal, 9).frame(height: 24) }
                }
                if let id = controller.activeWatch {
                    Button { controller.cancelBackgroundTask(id: id) } label: { Text("停止观察").padding(.horizontal, 9).frame(height: 24) }
                }
            }.font(CuetFont.sans(11.5, weight: .medium))
                .buttonStyle(CuetPillButtonStyle(primary: false, isDark: colorScheme == .dark))
        }
    }

    private func displayedCards(for reply: PiriWorkspacePayload.Reply) -> [PiriReplyCard] {
        PiriReplyCardDisplay.filtered(reply.cards, toolNames: reply.activities.map(\.name))
    }

    private func footerRow(for reply: PiriWorkspacePayload.Reply) -> some View {
        HStack(spacing: 6) {
            PiriReplySourceStrip(
                entries: reply.links.entries,
                onOpen: { controller.playInterfaceCue(.messageTap, scale: 0.88) },
                onCopy: { controller.playInterfaceCue(.copy, scale: 0.90) },
                onPopoverHover: { hovering in
                    sourcesHovered = hovering
                    controller.setReplyHovering(replyHovered || hovering)
                }
            )

            Spacer(minLength: 4)

            HStack(spacing: inlineActions != nil ? 5 : 2) {
                if replyTail.paused { CuetJumpToLatest(tail: replyTail) }
                if !reply.answer.isEmpty {
                    PiriReplyCopyButton(
                        text: reply.answer,
                        label: "拷贝回答",
                        showsTitle: false,
                        onCopy: controller.playReplyCopyFeedback
                    )
                }

                if let openInWorkspace {
                    PiriReplyExpandButton(action: openInWorkspace)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.28), value: openInWorkspace != nil)
        }
        .frame(height: 26)
    }

    private func replyDetails(_ reply: PiriWorkspacePayload.Reply, cards: [PiriReplyCard]) -> some View {
        let cardTransition = AnyTransition.piriCardReveal(reduceMotion: reduceMotion)
        let cardAnimation: Animation = reduceMotion ? .easeOut(duration: 0.10) : CuetMotion.out(duration: 0.50)
        let isWorking = controller.phase.isWorking && !reply.isUpdatingFollowUp
        return VStack(alignment: .leading, spacing: 8) {
            if !controller.rewriteChanges.isEmpty {
                CuetRewritePreview(runs: controller.rewriteChanges, palette: .resolve(isDark: colorScheme == .dark))
            } else if !reply.links.markup.blocks.isEmpty {
                PiriMarkdownReply(
                    markup: reply.links.markup,
                    revealsTail: isWorking,
                    onCopy: { succeeded in
                        controller.playInterfaceCue(succeeded ? .copy : .failure, scale: 0.85)
                    }
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(CuetPalette.resolve(isDark: colorScheme == .dark).replyBubble,
                            in: RoundedRectangle(cornerRadius: 16))
                .padding(.trailing, 16)
                .transition(.cuetBubbleArrival(reduceMotion: reduceMotion))
            }
            if reply.showsMusicControls {
                PiriMusicControls(music: controller.music) {
                    controller.playInterfaceCue(.messageTap, scale: 0.82)
                }
                .transition(cardTransition)
            }
            if let file = reply.file {
                PiriReplyFileCard(file: file) { succeeded in
                    controller.playInterfaceCue(succeeded ? .messageTap : .failure, scale: succeeded ? 0.88 : 0.75)
                }
                .transition(cardTransition)
            }
            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                PiriReplyCardView(card: card)
                    .transition(cardTransition)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(cardAnimation, value: reply.links.markup.blocks.isEmpty)
        .animation(cardAnimation, value: cards.count)
        .animation(cardAnimation, value: reply.links.entries.count)
        .animation(cardAnimation, value: reply.showsMusicControls)
        .animation(cardAnimation, value: reply.file != nil)
        .onChange(of: reply.cards.count) { oldCount, newCount in
            if newCount > oldCount {
                controller.playInterfaceCue(.messageAppear, scale: 0.72)
            }
        }
        .onChange(of: reply.links.entries.count) { oldCount, newCount in
            if newCount > oldCount {
                controller.playInterfaceCue(.messageAppear, scale: 0.72)
            }
        }
    }

    private func copyReply(_ answer: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        controller.playReplyCopyFeedback(pasteboard.setString(answer, forType: .string))
    }
}

extension PiriController {
    func playReplyCopyFeedback(_ succeeded: Bool) {
        guard succeeded else {
            playInterfaceCue(.failure)
            return
        }
        playInterfaceCue(.copy)
        triggerOrbRipple(strength: 0.55)
    }
}

/// Harmonized inline expand control inside the Reply Card footer, styled in Claude Duet paper language.
private struct PiriReplyExpandButton: View {
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovered = false

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        Button(action: action) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(hovered ? palette.ink : palette.inkMuted)
                .frame(width: 26, height: 26)
                .background(hovered ? palette.selected : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.96))
        .onHover { hovered = $0 }
        .help("在 Duet 中展开")
        .accessibilityLabel("在 Duet 中展开")
    }
}

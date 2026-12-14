import AppKit
import QuartzCore
import SwiftUI

struct PiriMarkdownReply: View {
    let markup: PiriReplyMarkdown
    var revealsTail = false
    var onCopy: (Bool) -> Void = { _ in }
    var clipboard: NSPasteboard = .general
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(markup.blocks.enumerated()), id: \.offset) { index, block in
                switch block {
                case .prose(let source):
                    let prose = Self.readableProse(source)
                    Group {
                        if !reduceMotion && index == markup.blocks.count - 1 {
                            PiriStreamingProse(prose: prose, animates: revealsTail)
                        } else {
                            Text(prose)
                        }
                    }
                    .font(CuetFont.sans(14.5, weight: .regular))
                    .lineSpacing(4.5)
                    .foregroundStyle(palette.ink)
                    .plaudeSelectableText()
                case .code(let code):
                    PiriCodeBlockCard(code: code, onCopy: onCopy, clipboard: clipboard)
                }
            }
        }
    }

    private static func readableProse(_ source: String) -> AttributedString {
        var text = PiriReplyMarkdown.inlineProse(source.trimmingCharacters(in: .newlines))
        let runs = text.runs.map { ($0.range, $0.link, $0.inlinePresentationIntent?.contains(.code) == true) }
        for (range, link, isCode) in runs {
            if let link {
                let safe = ["http", "https"].contains(link.scheme?.lowercased() ?? "")
                    && link.host(percentEncoded: true)?.isEmpty == false && link.user == nil && link.password == nil
                if !safe { text[range].link = nil }
            }
            if isCode { text[range].font = .system(size: 13.5, design: .monospaced) }
        }
        return text
    }
}

private struct PiriStreamingProse: View {
    let prose: AttributedString
    let animates: Bool
    @ViewState private var reveal = PiriSpeechReveal()
    @ViewState private var finishedDeadline: TimeInterval?

    var body: some View {
        let input = PiriSpeechReveal.Input(text: String(prose.characters), confirmedPrefix: "", animates: animates, role: .reply)
        let now = CACurrentMediaTime()
        let current = reveal.presenting(input, at: now)
        let deadline = current.deadline
        let playing = deadline.map { $0 != finishedDeadline && $0 > now } ?? false
        let text = playing ? markedText(using: current.marks) : Text(prose)

        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !playing)) { _ in
            if #available(macOS 15, *), playing { text.textRenderer(SpeechTailRenderer(now: CACurrentMediaTime())) } else { text }
        }
        .onChange(of: input, initial: true) { _, input in
            reveal.update(input, at: CACurrentMediaTime())
        }
        .task(id: deadline) {
            guard let deadline, playing else { return }
            do { try await Task.sleep(for: .seconds(max(0, deadline - CACurrentMediaTime()))) }
            catch { return }
            finishedDeadline = deadline
        }
    }

    private func markedText(using marks: [PiriSpeechReveal.Mark]) -> Text {
        var text = Text(verbatim: "")
        var cursor = prose.startIndex
        var offset = 0
        let characters = prose.characters
        for mark in marks {
            let marked = characters.index(cursor, offsetBy: mark.offset - offset)
            let next = characters.index(after: marked)
            // Attributed slices keep inline links, code fonts, and Markdown emphasis intact.
            let prefix = Text(AttributedString(prose[cursor..<marked]))
            let tail = Text(AttributedString(prose[marked..<next])).customAttribute(mark)
            text = Text("\(text)\(prefix)\(tail)")
            cursor = next
            offset = mark.offset + 1
        }
        return Text("\(text)\(Text(AttributedString(prose[cursor...])))")
    }
}

private struct PiriCodeBlockCard: View {
    private struct Feedback: Identifiable {
        let id = UUID()
        let source: String
        let succeeded: Bool
    }

    let code: PiriReplyMarkdown.Code
    let onCopy: (Bool) -> Void
    let clipboard: NSPasteboard
    @ViewState private var feedback: Feedback?
    @ViewState private var copyHovered = false
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var status: Feedback? { feedback.flatMap { $0.source == code.source ? $0 : nil } }

    private var displayedSource: String {
        // A closing fence normally follows a newline. Keep that newline on the pasteboard.
        code.source.last?.isNewline == true ? String(code.source.dropLast()) : code.source
    }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Label(code.language ?? "代码", systemImage: "chevron.left.forwardslash.chevron.right")
                    .font(CuetFont.sans(11.5, weight: .semibold))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button(action: copyCode) {
                    HStack(spacing: 4) {
                        Image(systemName: copySymbol)
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                            .frame(width: 14)
                        Text("复制失败")
                            .hidden()
                            .overlay(alignment: .leading) {
                                Text(copyTitle).contentTransition(.identity)
                            }
                    }
                    .font(CuetFont.sans(11, weight: .medium))
                    .foregroundStyle(status?.succeeded == true ? palette.positive : (copyHovered ? palette.ink : palette.inkSecondary))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 24)
                    .background(copyBackground(palette: palette), in: Capsule(style: .continuous))
                    .overlay {
                        if status?.succeeded == true {
                            CuetConfirmationRipple(trigger: true, color: palette.positive)
                                .frame(width: 22, height: 22)
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                    .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.22), value: copySymbol)
                    .animation(reduceMotion ? nil : CuetMotion.hover, value: copyHovered)
                }
                .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.96))
                .onHover { copyHovered = $0 }
                .disabled(code.source.isEmpty)
                .help("复制此代码块")
                .accessibilityLabel("复制代码")
                .accessibilityValue(status == nil ? "" : copyTitle)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(palette.card)

            Rectangle().fill(palette.divider).frame(height: 0.5)
            ScrollView(.horizontal) {
                Text(verbatim: displayedSource)
                    .font(CuetFont.mono(12.2))
                    .foregroundStyle(palette.ink)
                    .lineSpacing(3)
                    .plaudeSelectableText()
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
            }
            .background(palette.cardWell)
            .frame(minHeight: 36, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .piriReplyInset(cornerRadius: 16)
        .accessibilityElement(children: .contain)
        .task(id: feedback?.id) {
            guard let id = feedback?.id else { return }
            do { try await Task.sleep(for: .seconds(1.3)) }
            catch { return }
            if feedback?.id == id { feedback = nil }
        }
    }

    private var copyTitle: String {
        guard let status else { return "复制" }
        return status.succeeded ? "已复制" : "复制失败"
    }

    private var copySymbol: String {
        guard let status else { return "doc.on.doc" }
        return status.succeeded ? "checkmark" : "exclamationmark.circle"
    }

    private func copyBackground(palette: CuetPalette) -> Color {
        if status?.succeeded == true { return palette.positiveSoft }
        return copyHovered ? palette.selected : palette.subtleFill
    }

    private func copyCode() {
        clipboard.clearContents()
        let succeeded = clipboard.setString(code.source, forType: .string)
        feedback = Feedback(source: code.source, succeeded: succeeded)
        onCopy(succeeded)
    }
}

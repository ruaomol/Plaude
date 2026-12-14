import SwiftUI

/// Chat task lists are editable while code and prose use the shared reply renderer.
struct PiriChatComponents: View {
    let reply: PiriReplyLinks
    var checkedTasks: [Int: Bool] = [:]
    var revealsTail = false
    var onToggleTask: ((Int, Bool) -> Void)? = nil
    var onCopy: (Bool) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let sections = PiriChatChecklist.sections(in: reply)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                switch section {
                case .markdown(let markup):
                    PiriMarkdownReply(markup: markup, revealsTail: revealsTail && index == sections.count - 1, onCopy: onCopy)
                case .tasks(let tasks):
                    checklist(tasks)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func checklist(_ tasks: [PiriChatChecklist.Item]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(tasks) { task in
                let checked = checkedTasks[task.id] ?? task.defaultChecked
                let title = String(PiriReplyMarkdown.inlineProse(task.title).characters)
                HStack(alignment: .top, spacing: 8) {
                    if let onToggleTask {
                        Button {
                            onToggleTask(task.id, task.defaultChecked)
                        } label: {
                            marker(checked)
                        }
                        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.86))
                        .accessibilityLabel(Text(verbatim: title))
                        .accessibilityValue(checked ? "已完成" : "未完成")
                        .help(checked ? "标为未完成" : "标为已完成")
                    } else {
                        marker(checked)
                            .accessibilityLabel(checked ? "已完成" : "未完成")
                    }
                    Text(verbatim: title)
                        .font(CuetFont.sans(13.5))
                        .lineSpacing(3)
                        .foregroundStyle(checked ? CuetPalette.resolve(isDark: colorScheme == .dark).inkMuted : CuetPalette.resolve(isDark: colorScheme == .dark).ink)
                        .strikethrough(checked, color: CuetPalette.resolve(isDark: colorScheme == .dark).inkMuted.opacity(0.65))
                        .plaudeSelectableText()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
                .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.22), value: checked)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .piriReplyInset(cornerRadius: 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("任务清单")
    }

    private func marker(_ checked: Bool) -> some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        return ZStack {
            CuetConfirmationRipple(trigger: checked, color: palette.positive)
                .frame(width: 20, height: 20)
            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15.5, weight: .medium))
                .foregroundStyle(checked ? palette.positive : palette.inkMuted)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .frame(width: 26, height: 26)
        .contentShape(Circle())
    }
}

enum PiriChatChecklist {
    struct Item: Equatable, Identifiable {
        let id: Int
        let title: String
        let defaultChecked: Bool
    }

    enum Section: Equatable {
        case markdown(PiriReplyMarkdown)
        case tasks([Item])
    }

    private static let pattern = try? NSRegularExpression(pattern: #"^ {0,3}(?:[-+*]|[0-9]{1,9}[.)])[ \t]+\[([xX ])\][ \t]+(\S.*)$"#)

    static func sections(in reply: PiriReplyLinks) -> [Section] {
        let text = reply.displayText
        guard text.contains("[ ]") || text.contains("[x]") || text.contains("[X]") else {
            return reply.markup.blocks.isEmpty ? [] : [.markdown(reply.markup)]
        }

        var sections: [Section] = []
        var tasks: [Item] = []
        var nextID = 0
        var lineStart = text.startIndex
        var proseStart = lineStart
        let fences = reply.markup.fencedSourceRanges
        var fenceIndex = fences.startIndex

        func appendMarkdown(through end: String.Index) {
            let source = text[proseStart..<end]
            if source.contains(where: { !$0.isWhitespace }) {
                sections.append(.markdown(PiriReplyMarkdown(text: String(source))))
            }
        }

        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(where: \.isNewline) ?? text.endIndex
            let next = lineEnd == text.endIndex ? lineEnd : text.index(after: lineEnd)
            while fenceIndex < fences.endIndex, fences[fenceIndex].upperBound <= lineStart { fenceIndex += 1 }
            let isFenced = fenceIndex < fences.endIndex && fences[fenceIndex].overlaps(lineStart..<next)
            if !isFenced, let item = item(in: text[lineStart..<lineEnd], id: nextID) {
                if tasks.isEmpty { appendMarkdown(through: lineStart) }
                tasks.append(item)
                nextID += 1
            } else if !tasks.isEmpty {
                sections.append(.tasks(tasks))
                tasks.removeAll(keepingCapacity: true)
                proseStart = lineStart
            }
            lineStart = next
        }

        if tasks.isEmpty { appendMarkdown(through: text.endIndex) }
        else { sections.append(.tasks(tasks)) }
        return sections
    }

    private static func item(in line: Substring, id: Int) -> Item? {
        let text = String(line)
        guard let match = pattern?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let state = Range(match.range(at: 1), in: text), let title = Range(match.range(at: 2), in: text) else { return nil }
        return Item(id: id, title: String(text[title]), defaultChecked: text[state] != " ")
    }
}

import SwiftUI
import PiKit

/// Layout and transitions follow the installed renderer's Qc/Jc/qc/Yc question components.
struct UserQuestionCard: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    let item: TranscriptItem
    private var pending: AppStore.PendingQuestion? { store.questions.first { $0.itemID == item.id } }
    private var responses: [(question: String, answer: String)] {
        let recorded = item.questionAnswers
        if !recorded.isEmpty { return recorded }
        let answers = store.questionAnswers[item.id] ?? [:]
        let prompts = item.input["questions"].array.map { $0["question"].string }
        let ordered = prompts.isEmpty ? answers.keys.sorted() : prompts
        return ordered.compactMap { question in answers[question].map { (question, $0) } }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let pending {
                UserQuestionForm(pending: pending, count: max(1, item.input["questions"].array.count), index: responses.count)
                    .id(pending.id).transition(.opacity.combined(with: .offset(x: 20)))
            } else if !responses.isEmpty {
                ForEach(Array(responses.enumerated()), id: \.offset) { _, response in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(response.question).foregroundStyle(Theme.secondary)
                        Text(response.answer).foregroundStyle(Theme.text)
                    }.font(Theme.sans(14)).textSelection(.enabled)
                }
            } else {
                Text(item.input["questions"].array.first?["question"].string ?? item.title)
                    .font(Theme.sans(14)).foregroundStyle(Theme.secondary)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 0.75))
            .padding(.vertical, 8)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: pending?.id)
    }
}

private struct UserQuestionForm: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    let pending: AppStore.PendingQuestion
    let count: Int
    let index: Int
    @ViewState private var selected = Set<Int>()
    @ViewState private var other = ""
    @FocusState private var typing: Bool
    private var question: UserQuestionRequest { pending.request }
    private var valid: Bool { !selected.isEmpty && (!selected.contains(-1) || !other.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Text(question.message).font(Theme.sans(14)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if count > 1 { Text("\(min(count, index + 1))/\(count)").font(Theme.sans(12)).foregroundStyle(Theme.secondary) }
            }
            VStack(spacing: 0) {
                ForEach(Array(question.choices.enumerated()), id: \.offset) { number, choice in
                    if number > 0 { Divider().opacity(0.5) }
                    QuestionOption(number: number + 1, selected: selected.contains(number), multiple: question.multiple) {
                        Text(choice).font(Theme.sans(14)).frame(maxWidth: .infinity, alignment: .leading)
                    } action: { select(number) }
                }
                if !question.choices.isEmpty { Divider().opacity(0.5) }
                QuestionOption(number: question.choices.count + 1, selected: selected.contains(-1), multiple: question.multiple) {
                    if selected.contains(-1) || question.choices.isEmpty {
                        TextField("输入其他回答…", text: $other, axis: .vertical).textFieldStyle(.plain).font(Theme.sans(14)).focused($typing)
                            .onChange(of: other) { _, _ in selected.insert(-1) }
                    } else { Text("输入其他回答…").font(Theme.sans(14)).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                } action: { select(-1); typing = true }
            }.clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.75))
            HStack(spacing: 12) {
                Button("跳过") { store.answerQuestion(pending, answer: nil) }.buttonStyle(.bordered).controlSize(.large)
                if valid {
                    Button(index + 1 < count ? "下一步" : "提交") { submit() }
                        .buttonStyle(.borderedProminent).tint(Theme.text).controlSize(.large)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
        }.animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: valid)
            .focusable().focusEffectDisabled()
            .onKeyPress { press in
                guard !typing, let number = Int(press.characters), number > 0, number <= question.choices.count + 1 else { return .ignored }
                select(number == question.choices.count + 1 ? -1 : number - 1)
                return .handled
            }
    }
    private func select(_ value: Int) {
        if question.multiple { if !selected.insert(value).inserted { selected.remove(value) } }
        else { selected = [value] }
    }
    private func submit() {
        guard valid else { return }
        let values = selected.sorted().map { $0 == -1 ? other.trimmingCharacters(in: .whitespacesAndNewlines) : question.choices[$0] }
        store.answerQuestion(pending, answer: question.multiple ? .array(values.map(JSON.string)) : .string(values[0]))
    }
}
private struct QuestionOption<Label: View>: View {
    let number: Int
    let selected: Bool
    let multiple: Bool
    @ViewBuilder let label: () -> Label
    let action: () -> Void
    @ViewState private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if multiple { CDSIcon(symbol: selected ? "CheckSquare" : "Square", size: 16) }
                label()
                Text("\(number)").font(Theme.sans(12)).frame(width: 24, height: 24)
                    .background(selected ? Theme.adaptive(0xc5d8ef, 0x345371) : Theme.hover, in: RoundedRectangle(cornerRadius: 4)).padding(.leading, 4)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? Theme.adaptive(0xe6eef8, 0x243440) : hovered ? Theme.hover.opacity(0.55) : Theme.surface)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
    }
}
